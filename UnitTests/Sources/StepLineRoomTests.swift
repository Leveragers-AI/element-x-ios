//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import CryptoKit
@testable import ElementX
import Foundation
import SwiftUI
import Testing

@MainActor
struct StepLineRoomTests {
    private let roomID = "!room:example.com"
    private let personID = "@camille:example.com"
    private let agentID = "@camille.coach:example.com"
    private let link = StepLineLinkMock()
    private let members = CurrentValueSubject<Set<String>, Never>([])
    private let notificationCenter = NotificationCenter()
    private let screen = UUID()
    
    @Test
    func theAgentIsToldAndItsSentenceShows() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { link.requests.count == 1 }
        let request = try #require(link.requests.first)
        #expect(request.isOn)
        #expect(request.roomID == roomID)
        #expect(request.agentID == agentID)
        
        try say(1, "Je relis le devis")
        await wait { room.line == "Je relis le devis" }
        #expect(room.agentID == agentID)
        // The agent is done, or has just written.
        try say(2, nil)
        await wait { room.line == nil }
    }
    
    @Test
    func theMessageOfTheAgentTakesThePlaceOfItsSentence() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        
        room.agentHasWritten()
        #expect(room.line == nil)
        // The sentence of before, said again to a device that looks: it stays away until a later step.
        try say(1, "Je relis le devis")
        await settle()
        #expect(room.line == nil)
        try say(2, "Je compare les prix")
        await wait { room.line == "Je compare les prix" }
    }
    
    @Test("An old message of the agent, loaded again, leaves its sentence; a new one takes its place")
    func reloadOldMessage() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        
        // The room opened again: its messages take the place of the loading indicator.
        let controller = TimelineControllerMock(.init(timelineItems: [PaginationIndicatorRoomTimelineItem(position: .start)]))
        let viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(name: "")),
                                          timelineController: controller,
                                          userSession: UserSessionMock(.init()),
                                          mediaPlayerProvider: MediaPlayerProviderMock(),
                                          userIndicatorController: UserIndicatorControllerMock(),
                                          appMediator: AppMediatorMock(.init()),
                                          analyticsService: AnalyticsServiceMock(.init()),
                                          emojiProvider: EmojiProvider(userSettings: .mock()),
                                          linkMetadataProvider: LinkMetadataProvider(userSession: UserSessionMock(.init())),
                                          timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        viewModel.state.stepLines = room
        let (older, recent, new) = (message(sentAgo: 7200), message(sentAgo: 3600), message(sentAgo: 0))
        controller.callbacks.send(.updatedTimelineItems(timelineItems: [older, recent], isSwitchingTimelines: false))
        await wait { viewModel.state.lastMessage?.date == recent.timestamp }
        #expect(room.line == "Je relis le devis")
        
        // An old message opened from a link, then the way back to the last ones.
        controller.callbacks.send(.isLive(false))
        controller.callbacks.send(.updatedTimelineItems(timelineItems: [older], isSwitchingTimelines: true))
        await wait { viewModel.state.lastMessage?.date == older.timestamp }
        controller.callbacks.send(.isLive(true))
        controller.callbacks.send(.updatedTimelineItems(timelineItems: [older, recent], isSwitchingTimelines: true))
        await wait { viewModel.state.lastMessage?.date == recent.timestamp }
        #expect(room.line == "Je relis le devis")
        
        controller.callbacks.send(.updatedTimelineItems(timelineItems: [older, recent, new], isSwitchingTimelines: false))
        await wait { room.line == nil }
    }
    
    @Test
    func thePersonIsAloneWithTheAgentOrNot() async {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { room.agentID != nil }
        #expect(!room.isWithAgentOnly)
        members.send([personID, agentID])
        #expect(room.isWithAgentOnly)
    }
    
    @Test
    func theAccountThatHoldsOldMessagesIsNobody() async {
        let room = makeRoom()
        members.send([personID, agentID, "@camille.tg-1234567890:example.com"])
        room.setOnScreen(true, screen: screen)
        await wait { link.requests.map(\.agentID) == [agentID] }
        #expect(room.isWithAgentOnly)
    }
    
    @Test
    func whatIsNotForThisRoomIsIgnored() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "D'un autre agent", from: "@camille.main:example.com")
        try say(2, "D'un autre salon", roomID: "!other:example.com")
        try say(3, "D'une autre clé", key: SymmetricKey(size: .bits256))
        try say(5, "Je relis le devis")
        try say(4, "En retard")
        await wait { room.line != nil }
        await settle()
        #expect(room.line == "Je relis le devis")
    }
    
    @Test
    func theRoomLeftIsFollowedAMomentMore() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        
        room.setOnScreen(false, screen: screen)
        #expect(room.line == "Je relis le devis")
        try say(2, nil)
        await wait { room.line == nil }
        try say(3, "Je compare les prix")
        await wait { room.line != nil }
        #expect(link.requests.map(\.isOn) == [true])
        
        // The timeline of the room opened again reads its members again.
        members.send([])
        room.observeMembers(members.eraseToAnyPublisher())
        room.setOnScreen(true, screen: UUID())
        #expect(room.line == "Je compare les prix")
        members.send([personID, agentID])
        await wait { link.requests.count == 2 }
        await settle()
        #expect(room.line == "Je compare les prix")
        #expect(link.requests.map(\.isOn) == [true, true])
    }
    
    @Test
    func whetherTheAgentWorksIsKeptForWhoComesBack() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        // The typing signal, before the agent of the room is known; then the room is left before the first sentence.
        room.setAgentWorking(true)
        await wait { !link.requests.isEmpty }
        #expect(room.isAgentWorking)
        room.setOnScreen(false, screen: screen)
        #expect(room.isAgentWorking)
        
        // Opened again, the server says how it is now. A sentence alone changes nothing.
        room.setOnScreen(true, screen: UUID())
        await wait { link.requests.count == 2 }
        try say(1, nil, working: false)
        await wait { !room.isAgentWorking }
        try say(1, nil, working: true)
        await wait { room.isAgentWorking }
        try say(2, "Je relis le devis")
        await wait { room.line != nil }
        #expect(room.isAgentWorking)
    }
    
    @Test
    func theRoomLeftForLongIsForgotten() async throws {
        let room = makeRoom(awayInterval: .milliseconds(20))
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        room.setAgentWorking(true)
        
        room.setOnScreen(false, screen: screen)
        await wait { link.requests.count == 2 }
        #expect(link.requests.map(\.isOn) == [true, false])
        #expect(room.line == nil)
        #expect(!room.isAgentWorking)
        #expect(room.agentID == nil)
    }
    
    @Test
    func aSecondScreenKeepsTheRoom() async {
        let room = makeRoom(awayInterval: .milliseconds(20))
        room.setOnScreen(true, screen: screen)
        room.setOnScreen(true, screen: UUID())
        room.setOnScreen(false, screen: screen)
        await wait { !link.requests.isEmpty }
        await settle()
        #expect(!link.requests.map(\.isOn).contains(false))
    }
    
    @Test
    func theSentenceStaysWhileTheAppIsAway() async throws {
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        
        notificationCenter.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await wait { link.requests.count == 2 }
        #expect(room.line == "Je relis le devis")
        
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await wait { link.requests.count == 3 }
        #expect(link.requests.map(\.isOn) == [true, false, true])
        #expect(room.line == "Je relis le devis")
        // The answer came in the meantime: the server says there is nothing to show.
        try say(2, nil)
        await wait { room.line == nil }
    }
    
    @Test
    func nobodyIsToldWhenItIsOff() async {
        let room = makeRoom(mainAgent: nil)
        room.setOnScreen(true, screen: screen)
        await settle()
        #expect(link.requests.isEmpty)
        #expect(room.agentID == nil)
    }
    
    @Test
    func aSentenceStaysTheTimeToBeRead() async throws {
        #expect(StepLineRoom.readingTime(of: "Je relis") == .milliseconds(2200))
        #expect(StepLineRoom.readingTime(of: String(repeating: "a", count: 60)) == .milliseconds(3600))
        
        let room = makeRoom()
        room.setOnScreen(true, screen: screen)
        await wait { !link.requests.isEmpty }
        try say(1, "Je relis le devis")
        await wait { room.line != nil }
        try say(2, "Je compare les prix")
        await settle()
        #expect(room.line == "Je relis le devis")
        try say(3, nil)
        await wait { room.line == nil }
    }
    
    @Test("The dots of an agent that has written come back only later, or at once for a new job")
    func agentGoesOnAfterItsMessage() async {
        let room = makeRoom(backInterval: .milliseconds(20))
        room.setAgentWorking(true)
        #expect(!room.mayBeDone)
        room.agentHasWritten()
        #expect(room.mayBeDone)
        // The typing signal goes on: it isn't a new job.
        room.setAgentWorking(true)
        #expect(room.mayBeDone)
        await wait { !room.mayBeDone }
        #expect(room.isAgentWorking)
        
        room.agentHasWritten()
        room.setAgentWorking(false)
        #expect(room.mayBeDone)
        room.setAgentWorking(true)
        #expect(!room.mayBeDone)
    }
    
    // MARK: - Helpers
    
    private func makeRoom(awayInterval: Duration = .seconds(300),
                          backInterval: Duration = .seconds(5),
                          mainAgent: String? = "@camille.main:example.com") -> StepLineRoom {
        let room = StepLineRoom(roomID: roomID, userID: personID, link: link, awayInterval: awayInterval, backInterval: backInterval, notificationCenter: notificationCenter) {
            mainAgent.flatMap(AgentAccount.init(userID:))
        }
        members.send([personID, agentID, "@morgane:example.com"])
        room.observeMembers(members.eraseToAnyPublisher())
        return room
    }
    
    private func message(sentAgo age: TimeInterval) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: .event(uniqueID: .init("\(age)"), eventOrTransactionID: .eventID("$\(age)")),
                             timestamp: .now.addingTimeInterval(-age),
                             isOutgoing: false,
                             isEditable: false,
                             canBeRepliedTo: true,
                             sender: .init(id: agentID),
                             content: .init(body: "Voici"))
    }
    
    /// What the server sends to this device.
    private func say(_ number: Int, _ text: String?, working: Bool? = nil, from senderID: String? = nil, roomID: String? = nil, key: SymmetricKey? = nil) throws {
        let roomID = roomID ?? self.roomID
        let lastKey = try #require(link.requests.last).key
        var update: [String: Any] = ["n": number]
        update["text"] = text
        update["working"] = working
        let sealed = try AES.GCM.seal(JSONSerialization.data(withJSONObject: update),
                                      using: key ?? lastKey,
                                      authenticating: Data(roomID.utf8))
        let content: [String: Any] = ["v": 1,
                                      "room_id": roomID,
                                      "iv": sealed.nonce.withUnsafeBytes { Data($0) }.base64EncodedString(),
                                      "data": (sealed.ciphertext + sealed.tag).base64EncodedString()]
        let contentJSON = try #require(String(bytes: JSONSerialization.data(withJSONObject: content), encoding: .utf8))
        link.stream.continuation.yield(StepLineMessage(senderID: senderID ?? agentID, contentJSON: contentJSON))
    }
    
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(50))
    }
    
    private func wait(for condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
