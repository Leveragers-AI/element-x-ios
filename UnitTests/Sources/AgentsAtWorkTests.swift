//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import MatrixRustSDKMocks
import Testing

struct AgentsAtWorkTests {
    private let agentID = "@camille.coach:example.com"
    private let room: RoomSDKMock
    
    init() {
        room = RoomSDKMock(.init())
        room.subscribeToTypingNotificationsListenerReturnValue = TaskHandleSDKMock()
        room.encryptionStateReturnValue = .encrypted
        room.memberDisplayNameUserIdReturnValue = "Kimi"
    }
    
    @Test("An agent shows once it has worked for a moment, until it stops")
    func agentWorks() async throws {
        let agents = await makeAgentsAtWork()
        #expect(agents.namesPublisher.value.isEmpty)
        let shown = deferFulfillment(agents.namesPublisher) { $0 == ["!room": "Kimi"] }
        type([agentID])
        try await shown.fulfill()
        
        let hidden = deferFulfillment(agents.namesPublisher) { $0.isEmpty }
        type([])
        try await hidden.fulfill()
    }
    
    @Test("A short job shows nothing")
    func shortJob() async throws {
        let agents = await makeAgentsAtWork(listInterval: .milliseconds(200))
        let shown = deferFailure(agents.namesPublisher, timeout: .milliseconds(500)) { !$0.isEmpty }
        type([agentID])
        type([])
        try await shown.fulfill()
    }
    
    @Test("A new message of the agent hides it, until it turns out that it goes on")
    func agentWritesHalfway() async throws {
        let agents = await makeAgentsAtWork()
        let shown = deferFulfillment(agents.namesPublisher) { !$0.isEmpty }
        type([agentID])
        try await shown.fulfill()
        
        // Someone else's message, then the same one again.
        agents.update(with: [summary(from: "@camille:example.com", at: 2)])
        agents.update(with: [summary(from: agentID, at: 2)])
        #expect(!agents.namesPublisher.value.isEmpty)
        agents.update(with: [summary(from: agentID, at: 3)])
        #expect(agents.namesPublisher.value.isEmpty)
        let back = deferFulfillment(agents.namesPublisher) { !$0.isEmpty }
        try await back.fulfill()
    }
    
    @Test("Only an agent of the person shows, in an encrypted room", arguments: [("@camille:example.com", EncryptionState.encrypted),
                                                                                 ("@morgane.coach:example.com", .encrypted),
                                                                                 ("@camille.tg-1234567890:example.com", .encrypted),
                                                                                 ("@camille.coach:example.com", .notEncrypted)])
    func otherTyping(userID: String, encryptionState: EncryptionState) async throws {
        room.encryptionStateReturnValue = encryptionState
        let agents = await makeAgentsAtWork()
        let shown = deferFailure(agents.namesPublisher, timeout: .milliseconds(200)) { !$0.isEmpty }
        type([userID])
        try await shown.fulfill()
    }
    
    @Test("No room is followed while the steps are off")
    func switchedOff() async {
        let agents = AgentsAtWork { nil }
        await waitForConfirmation("Read the switch", expectedCount: 0, timeout: .milliseconds(200)) { confirmation in
            room.subscribeToTypingNotificationsListenerClosure = { _ in
                confirmation()
                return TaskHandleSDKMock()
            }
            agents.update(with: [summary(from: agentID, at: 1)])
        }
    }
    
    // MARK: - Helpers
    
    private func makeAgentsAtWork(listInterval: Duration = .milliseconds(20)) async -> AgentsAtWork {
        let agents = AgentsAtWork(listInterval: listInterval, backInterval: .milliseconds(50)) { AgentAccount(userID: "@camille.main:example.com") }
        await waitForConfirmation("Followed the room", timeout: .seconds(5)) { confirmation in
            room.subscribeToTypingNotificationsListenerClosure = { _ in
                confirmation()
                return TaskHandleSDKMock()
            }
            agents.update(with: [summary(from: "@camille:example.com", at: 1)])
        }
        return agents
    }
    
    private func type(_ userIDs: [String]) {
        room.subscribeToTypingNotificationsListenerReceivedListener?.call(typingUserIds: userIDs)
    }
    
    private func summary(from senderID: String, at time: TimeInterval) -> RoomSummary {
        RoomSummary(room: room, id: "!room", joinRequestType: nil, isJoined: true, name: "Devis", isDirect: false, isSpace: false, avatarURL: nil,
                    heroes: [], activeMembersCount: 2, lastMessage: nil, lastMessageDate: Date(timeIntervalSince1970: time), lastMessageState: nil,
                    unreadMessagesCount: 0, unreadMentionsCount: 0, unreadNotificationsCount: 0, notificationMode: nil, canonicalAlias: nil,
                    alternativeAliases: [], hasOngoingCall: false, activeCallIntent: nil, isMarkedUnread: false, isFavourite: false, isTombstoned: false,
                    lastMessageSenderID: senderID)
    }
}
