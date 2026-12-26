//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import MatrixRustSDK
import Testing

@MainActor
struct TimelineItemFactoryTests {
    private let factory: RoomTimelineItemFactory
    
    init() {
        let ownUserID = "@alice:matrix.org"
        factory = RoomTimelineItemFactory(userID: ownUserID,
                                          attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder(),
                                                                                           permalinkBuilder: .mock),
                                          stateEventStringBuilder: RoomStateEventStringBuilder(userID: ownUserID))
    }
    
    @Test("A call invite is shown as an item that can't be interacted with")
    func callInvite() throws {
        let senderUserID = "@bob:matrix.org"
        
        let eventTimelineItem = EventTimelineItem.mockCallInvite(sender: senderUserID)
        
        let eventTimelineItemProxy = EventTimelineItemProxy(item: eventTimelineItem, uniqueID: .init("0"))
        
        let item = try #require(factory.buildTimelineItem(for: eventTimelineItemProxy, isDM: false) as? CallInviteRoomTimelineItem,
                                "Incorrect item type")
        
        #expect(item.isReactable == false)
        #expect(item.canBeRepliedTo == false)
        #expect(item.isEditable == false)
        #expect(item.sender == TimelineItemSender(id: senderUserID))
        #expect(item.properties.isEdited == false)
        #expect(item.properties.reactions == [])
        #expect(item.properties.deliveryStatus == nil)
    }
    
    @Test("Leveragers: turning encryption on isn't shown, in a room or a DM", arguments: [true, false])
    func encryptionTurnedOn(isDM: Bool) {
        let json = #"{"type":"m.room.encryption","content":{"algorithm":"m.megolm.v1.aes-sha2"},"unsigned":{"age":12}}"#
        #expect(factory.buildTimelineItem(for: encryptionEvent(json: json), isDM: isDM) == nil)
    }
    
    @Test("Leveragers: encryption changed, refused, not supported or unreadable is still shown",
          arguments: [#"{"content":{"algorithm":"m.megolm.v1.aes-sha2","rotation_period_msgs":1},"unsigned":{"prev_content":{"algorithm":"m.megolm.v1.aes-sha2"}}}"#,
                      #"{"content":{},"unsigned":{"prev_content":{"algorithm":"m.megolm.v1.aes-sha2"}}}"#,
                      #"{"content":{"algorithm":"unknown"}}"#,
                      "not JSON",
                      nil])
    func otherEncryptionEvents(json: String?) throws {
        let item = try #require(factory.buildTimelineItem(for: encryptionEvent(json: json), isDM: false) as? StateRoomTimelineItem)
        #expect(item.body == L10n.commonEncryptionEnabled)
    }
    
    // MARK: - Helpers
    
    private func encryptionEvent(json: String?) -> EventTimelineItemProxy {
        let item = EventTimelineItem(configuration: .init(sender: "@bob:matrix.org",
                                                          content: .state(stateKey: "", content: .roomEncryption),
                                                          originalJSON: json))
        return EventTimelineItemProxy(item: item, uniqueID: .init("0"))
    }
}
