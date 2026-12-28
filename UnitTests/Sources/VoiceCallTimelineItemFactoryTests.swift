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

struct VoiceCallTimelineItemFactoryTests {
    private let ownUserID = "@jane:leveragers.com"
    private let agentUserID = "@atlas:leveragers.com"
    private let recapJSON = #"{"type":"m.room.message","sender":"@atlas:leveragers.com","content":{"msgtype":"m.notice","body":"We moved the demo to Thursday.","com.leveragers.voice_call":{"duration_s":184,"call_id":"5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77"}}}"#
    private let plainNoticeJSON = #"{"type":"m.room.message","sender":"@atlas:leveragers.com","content":{"msgtype":"m.notice","body":"We moved the demo to Thursday."}}"#
    
    @Test("A notice marked as a call is a call card")
    func markedNotice() throws {
        let item = try #require(factory().buildTimelineItem(for: notice(json: recapJSON), isDM: true) as? VoiceCallRoomTimelineItem,
                                "Incorrect item type")
        
        #expect(item.recap == VoiceCallRecap(durationSeconds: 184, callID: "5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77"))
        #expect(item.body == "We moved the demo to Thursday.")
        #expect(item.sender.id == agentUserID)
        #expect(item.isOutgoing == false)
        #expect(item.contentType == .notice(item.content))
        #expect(RoomTimelineItemType(item: item) == .voiceCall(item))
    }
    
    @Test("The card keeps its notice for when calls are off")
    func noticeOfTheCard() throws {
        let card = try #require(factory().buildTimelineItem(for: notice(json: recapJSON), isDM: true) as? VoiceCallRoomTimelineItem)
        let plain = try #require(factory().buildTimelineItem(for: notice(json: plainNoticeJSON), isDM: true) as? NoticeRoomTimelineItem)
        #expect(card.notice == plain)
    }
    
    @Test("A notice without the marker stays a notice")
    func unmarkedNotice() {
        #expect(factory().buildTimelineItem(for: notice(json: plainNoticeJSON), isDM: true) is NoticeRoomTimelineItem)
        #expect(factory().buildTimelineItem(for: notice(json: nil), isDM: true) is NoticeRoomTimelineItem)
    }
    
    // MARK: - Helpers
    
    private func factory() -> RoomTimelineItemFactory {
        RoomTimelineItemFactory(userID: ownUserID,
                                attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder(), permalinkBuilder: .mock),
                                stateEventStringBuilder: RoomStateEventStringBuilder(userID: ownUserID))
    }
    
    private func notice(json: String?) -> EventTimelineItemProxy {
        let body = "We moved the demo to Thursday."
        let content = TimelineItemContent.msgLike(content: .init(kind: .message(content: .init(msgType: .notice(content: .init(body: body, formatted: nil)),
                                                                                               body: body,
                                                                                               isEdited: false,
                                                                                               mentions: nil)),
                                                                 inReplyTo: nil,
                                                                 threadRoot: nil,
                                                                 threadSummary: nil))
        
        let lazyProvider = LazyTimelineItemProviderSDKMock()
        lazyProvider.containsOnlyEmojisReturnValue = false
        lazyProvider.getShieldsStrictReturnValue = ShieldState.none
        lazyProvider.latestJsonReturnValue = json
        
        let item = EventTimelineItem(isRemote: true,
                                     eventOrTransactionId: .eventId(eventId: "$recap"),
                                     sender: agentUserID,
                                     senderProfile: .pending,
                                     forwarder: nil,
                                     forwarderProfile: nil,
                                     isOwn: false,
                                     isEditable: false,
                                     content: content,
                                     reactions: [],
                                     eventTypeRaw: nil,
                                     timestamp: UInt64(Date.mock.timeIntervalSince1970 * 1000),
                                     localSendState: nil,
                                     editSendState: nil,
                                     redactionSendState: nil,
                                     redactionReason: nil,
                                     localCreatedAt: nil,
                                     readReceipts: [:],
                                     origin: nil,
                                     canBeRepliedTo: true,
                                     lazyProvider: lazyProvider)
        return EventTimelineItemProxy(item: item, uniqueID: .init("recap"))
    }
}
