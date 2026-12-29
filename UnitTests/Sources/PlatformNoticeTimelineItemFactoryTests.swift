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
import UIKit
import UniformTypeIdentifiers

struct PlatformNoticeTimelineItemFactoryTests {
    private static let body = "The whole text"
    private let textType = MessageType.text(content: .init(body: body, formatted: nil))
    private let noticeType = MessageType.notice(content: .init(body: body, formatted: nil))
    private let noticeJSON = #"{"content":{"body":"The whole text","com.leveragers.notice":{"v":1,"kind":"usage_restored"}}}"#
    private let plainJSON = #"{"content":{"body":"The whole text"}}"#
    
    @Test("A text and a notice with the platform's facts give the same card, which keeps the message's text")
    func messageWithFacts() throws {
        let text = try #require(item(textType, json: noticeJSON) as? PlatformNoticeRoomTimelineItem)
        let notice = try #require(item(noticeType, json: noticeJSON) as? PlatformNoticeRoomTimelineItem)
        
        for card in [text, notice] {
            #expect(card.notice == PlatformNotice(kind: .usageRestored))
            #expect(card.body == Self.body)
            #expect(card.isCopyable)
            #expect(card.isForwardable)
            #expect(card.canBeRepliedTo)
            #expect(RoomTimelineItemType(item: card) == .platformNotice(card))
        }
        #expect(text.contentType == (item(textType, json: plainJSON) as? TextRoomTimelineItem)?.contentType)
        #expect(notice.contentType == (item(noticeType, json: plainJSON) as? NoticeRoomTimelineItem)?.contentType)
    }
    
    @Test("A message without the platform's facts stays as it was")
    func messageWithoutFacts() {
        for json in [plainJSON, nil] {
            #expect(item(textType, json: json) is TextRoomTimelineItem)
            #expect(item(noticeType, json: json) is NoticeRoomTimelineItem)
        }
    }
    
    @Test("The value of a secret stays in its card: copying, quoting or printing the message only has its text")
    func secret() throws {
        let json = #"{"content":{"body":"The whole text","com.leveragers.notice":{"kind":"secret","title":"Key","value":"never-seen","expires_at":1798550640000}}}"#
        let card = try #require(item(textType, json: json) as? PlatformNoticeRoomTimelineItem)
        let pasteboard = PasteboardSpy()
        MessageCopy.copy(card, pasteboard: pasteboard)
        
        #expect(card.body == Self.body)
        #expect(card.contentType == (item(textType, json: plainJSON) as? TextRoomTimelineItem)?.contentType)
        #expect(pasteboard.text == Self.body)
        #expect(!"\(pasteboard.items)".contains("never-seen"))
        #expect(!String(reflecting: RoomTimelineItemType(item: card)).contains("never-seen"))
    }
    
    // MARK: - Helpers
    
    private func item(_ type: MessageType, json: String?) -> RoomTimelineItemProtocol? {
        let lazyProvider = LazyTimelineItemProviderSDKMock()
        lazyProvider.containsOnlyEmojisReturnValue = false
        lazyProvider.getShieldsStrictReturnValue = ShieldState.none
        lazyProvider.debugInfoReturnValue = .init(model: "", originalJson: json, latestEditJson: nil)
        lazyProvider.latestJsonReturnValue = json
        
        let content = TimelineItemContent.msgLike(content: .init(kind: .message(content: .init(msgType: type, body: Self.body, isEdited: false, mentions: nil)),
                                                                 inReplyTo: nil,
                                                                 threadRoot: nil,
                                                                 threadSummary: nil))
        let event = EventTimelineItem(isRemote: true,
                                      eventOrTransactionId: .eventId(eventId: "$notice"),
                                      sender: "@kimi:leveragers.com",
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
        let factory = RoomTimelineItemFactory(userID: "@jane:leveragers.com",
                                              attributedStringBuilder: AttributedStringBuilder(mentionBuilder: MentionBuilder(), permalinkBuilder: .mock),
                                              stateEventStringBuilder: RoomStateEventStringBuilder(userID: "@jane:leveragers.com"))
        return factory.buildTimelineItem(for: EventTimelineItemProxy(item: event, uniqueID: .init("notice")), isDM: true)
    }
}

private final class PasteboardSpy: LeveragersPasteboard {
    private(set) var items: [[String: Any]] = []
    
    var text: String? {
        items.first?[UTType.utf8PlainText.identifier] as? String
    }
    
    func setItems(_ items: [[String: Any]], options: [UIPasteboard.OptionsKey: Any]) {
        self.items = items
    }
}
