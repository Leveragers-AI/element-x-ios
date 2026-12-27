//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct TimelineItemMenuActionProviderTests {
    @Test("A live location can't be forwarded")
    func forwardLiveLocation() throws {
        let item = makeLiveLocationItem(isLive: true)
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A live location that ended can't be forwarded")
    func forwardEndedLiveLocation() throws {
        let item = makeLiveLocationItem(isLive: false)
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A poll can't be forwarded")
    func forwardPoll() throws {
        let item = PollRoomTimelineItem.mock(poll: .emptyDisclosed)
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A text message can be forwarded")
    func forwardTextMessage() throws {
        let item = TextRoomTimelineItem(id: .randomEvent,
                                        timestamp: .mock,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: true,
                                        sender: .init(id: "@alice:matrix.org"),
                                        content: .init(body: "Hello"))
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(hasForward)
    }
    
    @Test("A removed message can't be forwarded")
    func forwardRedactedMessage() throws {
        let item = RedactedRoomTimelineItem(id: .randomEvent,
                                            body: "Message removed",
                                            timestamp: .mock,
                                            isOutgoing: false,
                                            isEditable: false,
                                            canBeRepliedTo: false,
                                            sender: .init(id: "@alice:matrix.org"))
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A message that can't be decrypted can't be forwarded")
    func forwardEncryptedMessage() throws {
        let item = EncryptedRoomTimelineItem(id: .randomEvent,
                                             body: "",
                                             encryptionType: .unknown,
                                             timestamp: .mock,
                                             isOutgoing: false,
                                             isEditable: false,
                                             canBeRepliedTo: false,
                                             sender: .init(id: "@alice:matrix.org"))
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A message that isn't sent yet can't be forwarded")
    func forwardLocalEcho() throws {
        let item = makeTextItem(id: .event(uniqueID: .init("local"), eventOrTransactionID: .transactionID("txn")))
        let actions = try #require(makeActions(for: item))
        
        let hasForward = actions.actions.contains(where: \.isForward)
        #expect(!hasForward)
    }
    
    @Test("A message can be marked as unread from the main timeline only",
          arguments: [(TimelineKind.live, true), (.detached, true), (.pinned, false),
                      (.thread(rootEventID: "$root"), false), (.media(.mediaFilesScreen), false)])
    func markAsUnreadFromHere(timelineKind: TimelineKind, isShown: Bool) throws {
        let actions = try #require(makeActions(for: makeTextItem(), timelineKind: timelineKind))
        #expect(actions.actions.contains(.markAsUnreadFromHere) == isShown)
    }
    
    @Test("A message that isn't sent yet can't be marked as unread")
    func markLocalEchoAsUnread() throws {
        let item = makeTextItem(id: .event(uniqueID: .init("local"), eventOrTransactionID: .transactionID("txn")))
        let actions = try #require(makeActions(for: item))
        #expect(!actions.actions.contains(.markAsUnreadFromHere))
    }
    
    @Test("A message can't be pinned, only unpinned by those who may",
          arguments: [(isPinned: false, canPin: true, showsUnpin: false),
                      (isPinned: true, canPin: true, showsUnpin: true),
                      (isPinned: true, canPin: false, showsUnpin: false)])
    func pinning(isPinned: Bool, canPin: Bool, showsUnpin: Bool) throws {
        let item = makeTextItem(id: .event(uniqueID: .init("pinnable"), eventOrTransactionID: .eventID("$pinnable")))
        
        for timelineKind in [TimelineKind.live, .detached, .pinned] {
            let actions = try #require(makeActions(for: item,
                                                   timelineKind: timelineKind,
                                                   canCurrentUserPin: canPin,
                                                   pinnedEventIDs: isPinned ? ["$pinnable"] : []))
            #expect(!actions.actions.contains(.pin))
            #expect(actions.actions.contains(.unpin) == showsUnpin)
        }
    }
    
    // MARK: - Helpers
    
    private func makeTextItem(id: TimelineItemIdentifier = .randomEvent) -> TextRoomTimelineItem {
        .init(id: id,
              timestamp: .mock,
              isOutgoing: false,
              isEditable: false,
              canBeRepliedTo: true,
              sender: .init(id: "@alice:matrix.org"),
              content: .init(body: "Hello"))
    }
    
    private func makeLiveLocationItem(isLive: Bool) -> LiveLocationRoomTimelineItem {
        .init(id: .randomEvent,
              timestamp: .mock,
              isOutgoing: false,
              isEditable: false,
              canBeRepliedTo: true,
              sender: .init(id: "@alice:matrix.org"),
              content: .init(isLive: isLive, timeoutDate: .mock, lastGeoURI: nil))
    }
    
    private func makeActions(for item: RoomTimelineItemProtocol, timelineKind: TimelineKind = .live,
                             canCurrentUserPin: Bool = true,
                             pinnedEventIDs: Set<String> = []) -> TimelineItemMenuActions? {
        TimelineItemMenuActionProvider(timelineItem: item,
                                       canCurrentUserSendMessage: true,
                                       canCurrentUserRedactSelf: true,
                                       canCurrentUserRedactOthers: false,
                                       canCurrentUserPin: canCurrentUserPin,
                                       pinnedEventIDs: pinnedEventIDs,
                                       isViewSourceEnabled: true,
                                       areThreadsEnabled: true,
                                       timelineKind: timelineKind,
                                       emojiProvider: EmojiProvider(userSettings: .mock()))
            .makeActions()
    }
}

private extension TimelineItemMenuAction {
    var isForward: Bool {
        if case .forward = self {
            return true
        }
        return false
    }
}
