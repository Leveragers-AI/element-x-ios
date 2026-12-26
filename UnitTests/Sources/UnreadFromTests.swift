//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct UnreadFromTests {
    @Test("The chosen message is read only from a room marked as unread, when it looks like an event ID",
          arguments: [(#"{"unread":true,"com.leveragers.from":"$chosen"}"#, "$chosen"),
                      (#"{"unread":true,"com.leveragers.from":"$chosen","other":1}"#, "$chosen"),
                      (#"{"unread":false,"com.leveragers.from":"$chosen"}"#, nil),
                      (#"{"com.leveragers.from":"$chosen"}"#, nil),
                      (#"{"unread":true}"#, nil),
                      (#"{"unread":true,"com.leveragers.from":"chosen"}"#, nil),
                      (#"{"unread":true,"com.leveragers.from":42}"#, nil),
                      ("not JSON", nil)] as [(String, String?)])
    func readContent(json: String, expectedEventID: String?) {
        #expect(UnreadFrom.eventID(fromJSON: Data(json.utf8)) == expectedEventID)
    }
    
    @Test("The content written is the one Element Web reads")
    func writeContent() throws {
        let content = try #require(JSONSerialization.jsonObject(with: UnreadFrom.json(eventID: "$chosen")) as? [String: Any])
        
        #expect(content.count == 2)
        #expect(content["unread"] as? Bool == true)
        #expect(content["com.leveragers.from"] as? String == "$chosen")
    }
    
    @Test("The line replaces Element's, right above the chosen message")
    func moveLine() {
        let items: [RoomTimelineItemProtocol] = [makeItem("$1"), makeItem("$2"), ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("element"))), makeItem("$3")]
        
        let movedItems = UnreadFrom.movingLine(above: "$2", in: items)
        
        #expect(movedItems.map(\.id.uniqueID.value) == ["$1", UnreadFrom.lineID.value, "$2", "$3"])
    }
    
    @Test("Element's line stays without a chosen message, or while that message isn't loaded", arguments: [nil, "$old"])
    func keepLine(eventID: String?) {
        let items: [RoomTimelineItemProtocol] = [makeItem("$1"), ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: .init("element"))), makeItem("$2")]
        
        #expect(UnreadFrom.movingLine(above: eventID, in: items).map(\.id) == items.map(\.id))
    }
    
    // MARK: - Helpers
    
    private func makeItem(_ eventID: String) -> RoomTimelineItemProtocol {
        TextRoomTimelineItem(id: .event(uniqueID: .init(eventID), eventOrTransactionID: .eventID(eventID)),
                             timestamp: .mock,
                             isOutgoing: false,
                             isEditable: false,
                             canBeRepliedTo: true,
                             sender: .init(id: "@alice:matrix.org"),
                             content: .init(body: "Hello"))
    }
}
