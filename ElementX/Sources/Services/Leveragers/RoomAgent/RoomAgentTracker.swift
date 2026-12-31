//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// Leveragers: the requests known for the rooms of an account, so that opening a room doesn't ask the server again.
final class RoomAgentStore {
    enum Record: Equatable {
        case request(RoomAgentRequest, AgentOffer)
        /// The room was created without a choice.
        case noRequest
    }
    
    private var records = [String: Record]()
    
    subscript(roomID: String) -> Record? {
        get { records[roomID] }
        set { records[roomID] = newValue }
    }
}

extension ClientProxyProtocol {
    /// Leveragers: the agents that can be chosen in this Space, `nil` when there is no list or it can't be read.
    func agentOffer(inSpace spaceID: String) async -> AgentOffer? {
        guard case .success(.some(let event)) = await leveragersStateEvent(roomID: spaceID, eventType: AgentOffer.eventType, stateKey: "") else { return nil }
        return AgentOffer(eventJSON: event, userID: userID)
    }
}

/// Leveragers: follows the agent chosen for a room until it has joined.
final class RoomAgentTracker {
    private let roomProxy: JoinedRoomProxyProtocol
    private let clientProxy: ClientProxyProtocol
    private let now: () -> Date
    
    private let arrivalSubject = CurrentValueSubject<RoomAgentArrival?, Never>(nil)
    var arrivalPublisher: CurrentValuePublisher<RoomAgentArrival?, Never> {
        arrivalSubject.asCurrentValuePublisher()
    }
    
    private var hasLookedUp = false
    private var reloadedMembersCount: Int?
    private var unknownMemberIDs = Set<String>()
    private var cancellable: AnyCancellable?
    @CancellableTask private var timerTask: Task<Void, Never>?
    @CancellableTask private var lookUpTask: Task<Void, Never>?
    @CancellableTask private var offerTask: Task<Void, Never>?
    
    init(roomProxy: JoinedRoomProxyProtocol, clientProxy: ClientProxyProtocol, now: @escaping () -> Date = Date.init) {
        self.roomProxy = roomProxy
        self.clientProxy = clientProxy
        self.now = now
        update()
        
        cancellable = roomProxy.membersPublisher.map { _ in () }
            .merge(with: roomProxy.infoPublisher.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
    }
    
    /// The start of the room shows who answers: worth asking the server, if it isn't known yet.
    func startOfRoomAppeared() {
        lookUpRequestIfNeeded()
    }
    
    /// Asks for the same agent again.
    func askAgain() async -> Bool {
        guard case .request(let request, _) = clientProxy.roomAgentStore[roomProxy.id] else { return false }
        return await ask(for: request.choice)
    }
    
    func continueWithMainAgent() async -> Bool {
        guard case .request(_, let offer) = clientProxy.roomAgentStore[roomProxy.id] else { return false }
        return await ask(for: .agent(name: offer.main.name))
    }
    
    /// Returns once the server has said whether the room asked for an agent, at once when that is known.
    func waitForLookUp() async {
        await lookUpTask?.value
    }
    
    // MARK: - Private
    
    private func ask(for choice: AgentChoice) async -> Bool {
        guard case .request(let request, let offer) = clientProxy.roomAgentStore[roomProxy.id],
              case .success(.some(let event)) = await clientProxy.leveragersStateEvent(roomID: request.spaceID,
                                                                                       eventType: RoomAgentRequest.spaceChildEventType,
                                                                                       stateKey: roomProxy.id),
              let content = RoomAgentRequest.childContent(askingAgain: choice, eventJSON: event, now: now()),
              case .success = await clientProxy.leveragersSendStateEvent(roomID: request.spaceID,
                                                                         eventType: RoomAgentRequest.spaceChildEventType,
                                                                         stateKey: roomProxy.id,
                                                                         contentJSON: content) else {
            MXLog.error("Failed to ask for the agent again in room: \(roomProxy.id)")
            return false
        }
        clientProxy.roomAgentStore[roomProxy.id] = .request(.init(spaceID: request.spaceID, choice: choice, knownSince: now()), offer)
        update()
        return true
    }
    
    private func update(isTimer: Bool = false) {
        let members = roomProxy.membersPublisher.value
        let joinedCount = roomProxy.infoPublisher.value.joinedMembersCount
        
        guard case .request(let request, let offer) = clientProxy.roomAgentStore[roomProxy.id] else {
            arrivalSubject.send(nil)
            if joinedCount == 1 {
                lookUpRequestIfNeeded()
            }
            return
        }
        
        // Somebody has joined and isn't in the list yet: it may well be the agent.
        guard joinedCount <= 1 || members.count(where: { $0.membership == .join }) >= joinedCount else {
            if isTimer {
                arrivalSubject.send(nil)
            }
            reloadMembersIfNeeded(joinedCount: joinedCount)
            return
        }
        
        let arrival = RoomAgentArrival(request: request, offer: offer, members: members, ownUserID: roomProxy.ownUserID, now: now())
        if arrival != arrivalSubject.value {
            arrivalSubject.send(arrival)
        }
        
        timerTask = arrival?.nextChange.map { delay in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay + 0.05))
                guard !Task.isCancelled else { return }
                self?.update(isTimer: true)
            }
        }
        
        refreshOfferIfNeeded(request: request, offer: offer, members: members)
    }
    
    private func reloadMembersIfNeeded(joinedCount: Int) {
        guard reloadedMembersCount != joinedCount else { return }
        reloadedMembersCount = joinedCount
        Task { [roomProxy] in await roomProxy.updateMembers() }
    }
    
    /// An agent that was just created isn't in the list read before.
    private func refreshOfferIfNeeded(request: RoomAgentRequest, offer: AgentOffer, members: [RoomMemberProxyProtocol]) {
        let knownIDs = Set(offer.agents.map(\.mxid) + [roomProxy.ownUserID])
        let unknownIDs = Set(members.filter { $0.membership == .join }.map(\.userID)).subtracting(knownIDs)
        guard request.choice == .new, !unknownIDs.isSubset(of: unknownMemberIDs) else { return }
        unknownMemberIDs.formUnion(unknownIDs)
        
        offerTask = Task { [weak self, clientProxy, roomID = roomProxy.id] in
            // The agent may join shortly before our server lists it.
            for delay in [0, 5, 15] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                guard let offer = await clientProxy.agentOffer(inSpace: request.spaceID),
                      offer.agents.contains(where: { unknownIDs.contains($0.mxid) }) else { continue }
                guard !Task.isCancelled else { return }
                clientProxy.roomAgentStore[roomID] = .request(request, offer)
                self?.update()
                return
            }
        }
    }
    
    private func lookUpRequestIfNeeded() {
        guard !hasLookedUp, clientProxy.roomAgentStore[roomProxy.id] == nil else { return }
        hasLookedUp = true
        lookUpTask = Task { [weak self, clientProxy, now, roomID = roomProxy.id] in
            guard let record = await Self.lookUpRequest(roomID: roomID, clientProxy: clientProxy, now: now),
                  !Task.isCancelled else { return }
            clientProxy.roomAgentStore[roomID] = record
            self?.update()
        }
    }
    
    /// `nil` when it can't be told: the room stays an ordinary one.
    private static func lookUpRequest(roomID: String, clientProxy: ClientProxyProtocol, now: () -> Date) async -> RoomAgentStore.Record? {
        guard case .success(let spaces) = await clientProxy.spaceService.joinedParents(childID: roomID), !spaces.isEmpty else { return nil }
        for space in spaces {
            guard case .success(let event) = await clientProxy.leveragersStateEvent(roomID: space.id,
                                                                                    eventType: RoomAgentRequest.spaceChildEventType,
                                                                                    stateKey: roomID) else { return nil }
            guard let event,
                  let request = RoomAgentRequest(eventJSON: event, spaceID: space.id, userID: clientProxy.userID, now: now()) else { continue }
            guard let offer = await clientProxy.agentOffer(inSpace: space.id) else { return nil }
            return await .request(request, offer.withAvatars(clientProxy.leveragersMemberAvatars(roomID: space.id)))
        }
        return .noRequest
    }
}
