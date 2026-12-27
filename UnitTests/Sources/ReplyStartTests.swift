//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct ReplyStartTests {
    // MARK: - A reply arrives
    
    @Test("A reply is read from its first message, as long as its parts are 15 seconds apart at most",
          arguments: [([0], "0"),
                      ([0, 10, 20], "0"),
                      ([0, 14, 28], "0"),
                      ([0, 15], "0"),
                      ([0, 16], "16"),
                      ([0, 14, 30], "30")] as [([TimeInterval], String)])
    func replyInParts(dates: [TimeInterval], expectedID: String) {
        #expect(start(after: dates.map { message("\(Int($0))", at: $0) }) == expectedID)
    }
    
    @Test("A message from somebody else is a reply of its own")
    func twoSenders() {
        #expect(start(after: [message("a", at: 0), message("b", from: "@bob:matrix.org", at: 5)]) == "b")
    }
    
    @Test("The user's own message ends the reply")
    func ownMessage() {
        #expect(start(after: [message("a", at: 0), message("mine", isOwn: true, at: 5)]) == nil)
        #expect(start(after: [message("a", at: 0), message("mine", isOwn: true, at: 5), message("b", at: 6)]) == "b")
    }
    
    // MARK: - A room opens
    
    @Test("A room opens at the first unread message", arguments: [("3", nil), ("2", "3"), ("1", "2")] as [(String, String?)])
    func unreadMessages(readID: String, expectedID: String?) {
        let messages = [message("1", at: 0), message("2", at: 60), message("3", at: 120)]
        
        #expect(ReplyStart.unread(in: messages, receipt: receipt(readID))?.id.value == expectedID)
    }
    
    @Test("Unread messages more than 10 minutes apart aren't read together")
    func unreadGap() {
        let messages = [message("read", at: 0), message("old", at: 60), message("1", at: 661), message("2", at: 1261)]
        
        #expect(ReplyStart.unread(in: messages, receipt: receipt("read"))?.id.value == "1")
    }
    
    @Test("The user's last message was followed, whatever the receipt says")
    func unreadAfterOwnMessage() {
        let messages = [message("1", at: 0), message("mine", isOwn: true, at: 10), message("2", at: 20)]
        
        #expect(ReplyStart.unread(in: messages, receipt: receipt(nil))?.id.value == "2")
        #expect(ReplyStart.unread(in: messages.dropLast(), receipt: receipt(nil)) == nil)
    }
    
    @Test("A receipt on something that isn't a loaded message counts by its date")
    func receiptOnAnotherEvent() {
        let messages = [message("1", at: 0), message("2", at: 60)]
        
        #expect(ReplyStart.unread(in: messages, receipt: receipt("reaction", at: 30))?.id.value == "2")
    }
    
    @Test("A part that comes after the unread ones belongs to the same reply")
    func partAfterUnreadMessages() throws {
        let unread = try #require(ReplyStart.unread(in: [message("1", at: 0), message("2", at: 60)], receipt: receipt(nil)))
        
        #expect(ReplyStart.next(after: unread, message: message("3", at: 70))?.id.value == "1")
    }
    
    // MARK: - The app comes back
    
    @Test("Back in the app, the start is the first message missed, whatever the time between them")
    func missedMessages() {
        let messages = [message("seen", at: 0), message("1", at: 60), message("2", at: 3600)]
        
        #expect(ReplyStart.unread(in: messages, receipt: nil, since: date(30))?.id.value == "1")
        #expect(ReplyStart.unread(in: messages, receipt: receipt("2"), since: date(30)) == nil, "They were read on another device.")
    }
    
    // MARK: - What counts as a message
    
    @Test("Only what somebody wrote counts as a message, encrypted or not")
    func messageKinds() {
        let id = TimelineItemIdentifier.randomEvent
        let sender = TimelineItemSender(id: "@agent:matrix.org")
        let encrypted = EncryptedRoomTimelineItem(id: id, body: "", encryptionType: .unknown, timestamp: .mock, isOutgoing: false,
                                                  isEditable: false, canBeRepliedTo: false, sender: sender)
        let redacted = RedactedRoomTimelineItem(id: id, body: "", timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: false, sender: sender)
        let state = StateRoomTimelineItem(id: id, body: "", timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: false, sender: sender)
        
        #expect(ReplyStart.Message(.init(item: encrypted, groupStyle: .single))?.id == id.uniqueID)
        #expect(ReplyStart.Message(.init(item: redacted, groupStyle: .single)) == nil)
        #expect(ReplyStart.Message(.init(item: state, groupStyle: .single)) == nil)
    }
    
    // MARK: - Helpers
    
    private func start(after messages: [ReplyStart.Message]) -> String? {
        messages.reduce(nil) { ReplyStart.next(after: $0, message: $1) }?.id.value
    }
    
    private func message(_ id: String, from senderID: String = "@agent:matrix.org", isOwn: Bool = false, at seconds: TimeInterval) -> ReplyStart.Message {
        .init(id: .init(id), eventID: id, senderID: senderID, isOwn: isOwn, date: date(seconds))
    }
    
    private func receipt(_ eventID: String?, at seconds: TimeInterval = -1) -> ReplyStart.ReadReceipt {
        .init(eventID: eventID, date: date(seconds))
    }
    
    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_000_000 + seconds)
    }
}
