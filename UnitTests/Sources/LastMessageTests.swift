//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@MainActor
struct LastMessageTests {
    private let agentID = "@camille.coach:example.com"
    private let date = Date(timeIntervalSince1970: 1000)
    
    @Test
    func theBubbleOfTheAgentJoinsItsRecentMessageOnly() throws {
        let last = try #require(LastMessage(message()))
        #expect(last.isJoined(by: agentID, at: date.addingTimeInterval(299)))
        #expect(!last.isJoined(by: agentID, at: date.addingTimeInterval(300)))
        #expect(!last.isJoined(by: "@camille:example.com", at: date))
    }
    
    @Test
    func itJoinsNothingElse() throws {
        #expect(LastMessage(nil) == nil)
        #expect(LastMessage(SeparatorRoomTimelineItem(id: .virtual(uniqueID: .init("day")), timestamp: date)) == nil)
        let reaction = AggregatedReaction(accountOwnerID: "@camille:example.com", key: "👍", senders: [])
        let last = try #require(LastMessage(message(reactions: [reaction])))
        #expect(!last.isJoined(by: agentID, at: date))
    }
    
    private func message(reactions: [AggregatedReaction] = []) -> TextRoomTimelineItem {
        TextRoomTimelineItem(id: .randomEvent,
                             timestamp: date,
                             isOutgoing: false,
                             isEditable: false,
                             canBeRepliedTo: true,
                             sender: .init(id: agentID),
                             content: .init(body: "Voilà"),
                             properties: .init(reactions: reactions))
    }
}
