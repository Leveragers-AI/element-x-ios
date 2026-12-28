//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import MatrixRustSDK

/// Leveragers: the agents of the person that are working, by room, for the room list. From the typing signal only, that the app
/// receives for every room: nothing more is asked to the server.
final class AgentsAtWork {
    private struct Work {
        let agentID: String
        /// `nil` until it has lasted long enough to be shown, and for a moment after a message.
        var shownName: String?
        var showing: Task<Void, Never>?
        var ending: Task<Void, Never>?
    }
    
    private let mainAgent: () async -> AgentAccount?
    private let listInterval: Duration
    private let backInterval: Duration
    
    private var person: AgentAccount?
    private var summaries: [String: RoomSummary] = [:]
    private var typingObservations: [String: TaskHandle] = [:]
    private var works: [String: Work] = [:]
    private var reading: Task<Void, Never>?
    
    private let namesSubject = CurrentValueSubject<[String: String], Never>([:])
    /// The name of the agent to show in each room.
    var namesPublisher: CurrentValuePublisher<[String: String], Never> {
        namesSubject.asCurrentValuePublisher()
    }
    
    init(listInterval: Duration = StepLineContract.listInterval,
         backInterval: Duration = StepLineContract.backInterval,
         mainAgent: @escaping () async -> AgentAccount?) {
        self.listInterval = listInterval
        self.backInterval = backInterval
        self.mainAgent = mainAgent
    }
    
    /// Follows these rooms, and those only, once the steps of the agents are on for the person.
    func update(with newSummaries: [RoomSummary]) {
        let previous = summaries
        summaries = Dictionary(newSummaries.filter(\.isJoined).map { ($0.id, $0) }) { first, _ in first }
        for (roomID, work) in works where hasNewMessage(from: work.agentID, in: roomID, since: previous[roomID]) {
            show(roomID, after: backInterval)
        }
        guard reading == nil else { return }
        reading = Task { [weak self, mainAgent] in
            let person = await mainAgent()
            self?.reading = nil
            self?.follow(person)
        }
    }
    
    // MARK: - Private
    
    private func hasNewMessage(from agentID: String, in roomID: String, since previous: RoomSummary?) -> Bool {
        guard let summary = summaries[roomID], summary.lastMessageSenderID == agentID, let date = summary.lastMessageDate else { return false }
        return previous?.lastMessageDate.map { date > $0 } ?? true
    }
    
    private func follow(_ person: AgentAccount?) {
        self.person = person
        for roomID in typingObservations.keys where person == nil || summaries[roomID] == nil {
            typingObservations.removeValue(forKey: roomID)?.cancel()
            stop(roomID)
        }
        guard person != nil else { return }
        for (roomID, summary) in summaries where typingObservations[roomID] == nil {
            typingObservations[roomID] = summary.room.subscribeToTypingNotifications(listener: SDKListener.onMainActor { [weak self] userIDs in
                self?.receive(userIDs, in: roomID)
            })
        }
    }
    
    private func receive(_ userIDs: [String], in roomID: String) {
        guard let agentID = userIDs.first(where: isAgentOfPerson), summaries[roomID]?.room.encryptionState() == .encrypted else {
            stop(roomID)
            return
        }
        guard works[roomID]?.agentID != agentID else { return }
        stop(roomID)
        works[roomID] = Work(agentID: agentID)
        works[roomID]?.ending = Task { [weak self] in
            try? await Task.sleep(for: StepLineContract.typingInterval)
            guard !Task.isCancelled else { return }
            self?.stop(roomID)
        }
        show(roomID, after: listInterval)
    }
    
    private func isAgentOfPerson(_ userID: String) -> Bool {
        guard let person, let account = AgentAccount(userID: userID) else { return false }
        return account.hasSamePerson(as: person) && !account.holdsOldMessages
    }
    
    private func show(_ roomID: String, after interval: Duration) {
        guard let agentID = works[roomID]?.agentID, let room = summaries[roomID]?.room else { return }
        works[roomID]?.showing?.cancel()
        works[roomID]?.shownName = nil
        publish()
        works[roomID]?.showing = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            let name = await (try? room.memberDisplayName(userId: agentID)) ?? agentID
            guard !Task.isCancelled else { return }
            self?.works[roomID]?.shownName = name
            self?.publish()
        }
    }
    
    private func stop(_ roomID: String) {
        guard let work = works.removeValue(forKey: roomID) else { return }
        work.showing?.cancel()
        work.ending?.cancel()
        publish()
    }
    
    private func publish() {
        let names = works.compactMapValues(\.shownName)
        if names != namesSubject.value {
            namesSubject.send(names)
        }
    }
}
