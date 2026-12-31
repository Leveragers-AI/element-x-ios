//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// Leveragers: the rooms of a list whose chosen agent hasn't joined yet, by the rule that closes their composer
/// (RoomAgentTracker.swift). Nothing is to be shared or forwarded to them.
final class AwaitedAgents {
    private let clientProxy: ClientProxyProtocol
    private var trackers = [String: RoomAgentTracker]()
    private var followedRoomIDs = Set<String>()
    private var cancellables = Set<AnyCancellable>()
    
    private let arrivalsSubject = CurrentValueSubject<[String: RoomAgentArrival], Never>([:])
    /// By room ID, only the rooms that can't be written to.
    var arrivalsPublisher: CurrentValuePublisher<[String: RoomAgentArrival], Never> {
        arrivalsSubject.asCurrentValuePublisher()
    }
    
    init(clientProxy: ClientProxyProtocol) {
        self.clientProxy = clientProxy
    }
    
    /// Follows the rooms that may be waiting for an agent: those known to have asked for one, and those where the user is alone.
    func follow(_ rooms: [RoomSummary]) {
        for room in rooms where room.isJoined && !room.isSpace && !followedRoomIDs.contains(room.id) {
            switch clientProxy.roomAgentStore[room.id] {
            case .request: break
            case .none where room.activeMembersCount == 1: break
            case .none, .noRequest: continue
            }
            followedRoomIDs.insert(room.id)
            Task { await follow(roomID: room.id) }
        }
    }
    
    // MARK: - Private
    
    private func follow(roomID: String) async {
        guard case .joined(let roomProxy) = await clientProxy.roomForIdentifier(roomID) else { return }
        roomProxy.subscribeToRoomInfoUpdates()
        
        let tracker = RoomAgentTracker(roomProxy: roomProxy, clientProxy: clientProxy)
        trackers[roomID] = tracker
        tracker.arrivalPublisher
            .sink { [weak self] arrival in
                self?.arrivalsSubject.value[roomID] = arrival?.isComposerClosed == true ? arrival : nil
            }
            .store(in: &cancellables)
    }
}

extension RoomAgentArrival {
    /// Why the room can't be picked, in place of its description.
    var unavailableDescription: String {
        status == .missing ? LeveragersL10n.roomAgentMissingTitle(agent.label) : LeveragersL10n.roomAgentArrivingBar(agent.label)
    }
}

extension ClientProxyProtocol {
    /// Leveragers: the agent this room is still waiting for, `nil` when the room can be written to or when it can't be told in time.
    func awaitedAgent(in roomProxy: JoinedRoomProxyProtocol) async -> SpaceAgent? {
        let tracker = RoomAgentTracker(roomProxy: roomProxy, clientProxy: self)
        let runner = ExpiringTaskRunner { @MainActor in await tracker.waitForLookUp() }
        try? await runner.run(timeout: .seconds(5))
        guard let arrival = tracker.arrivalPublisher.value, arrival.isComposerClosed else { return nil }
        return arrival.agent
    }
}
