//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// The message a reply is read from: a reply taller than the screen stops there instead of scrolling to its end.
/// The rules are the same as on Element Web (`replyStart.ts`).
nonisolated struct ReplyStart: Equatable {
    /// Messages one sender posts this close together are one reply (a long answer cut in parts, a file after a text).
    private static let sameReplyInterval: TimeInterval = 15
    /// On opening a room, unread messages closer than this to each other are read from the first one.
    private static let sameExchangeInterval: TimeInterval = 10 * 60
    
    /// A message somebody wrote, as opposed to a reaction, a removed message or a room change.
    struct Message: Equatable {
        let id: TimelineItemIdentifier.UniqueID
        let eventID: String?
        let senderID: String
        let isOwn: Bool
        let date: Date
    }
    
    /// The latest message the user has read, on any of their devices.
    struct ReadReceipt: Equatable {
        /// `nil` when nothing was ever read in the room.
        let eventID: String?
        let date: Date
    }
    
    let id: TimelineItemIdentifier.UniqueID
    let senderID: String
    private(set) var lastPartDate: Date
    
    init(_ message: Message) {
        id = message.id
        senderID = message.senderID
        lastPartDate = message.date
    }
    
    /// The start to keep once a message arrives at the bottom of the timeline.
    static func next(after held: ReplyStart?, message: Message) -> ReplyStart? {
        guard !message.isOwn else { return nil }
        guard var held,
              held.senderID == message.senderID,
              message.date.timeIntervalSince(held.lastPartDate) <= sameReplyInterval else {
            return ReplyStart(message)
        }
        held.lastPartDate = message.date
        return held
    }
    
    /// The start of what's left to read, going up from the newest message.
    ///
    /// - Parameters:
    ///   - messages: The messages of the timeline, oldest first.
    ///   - receipt: What was read already, if known.
    ///   - departure: When the user left the app with the room on screen. They missed everything since,
    ///     otherwise only the latest exchange is considered.
    static func unread(in messages: [Message], receipt: ReadReceipt?, since departure: Date? = nil) -> ReplyStart? {
        let isReceiptLoaded = messages.contains { $0.eventID != nil && $0.eventID == receipt?.eventID }
        var start: Message?
        var newest: Message?
        
        for message in messages.reversed() {
            if message.isOwn {
                break
            }
            if let receipt, isReceiptLoaded ? message.eventID == receipt.eventID : message.date <= receipt.date {
                break
            }
            if let departure {
                if message.date < departure {
                    break
                }
            } else if let start, start.date.timeIntervalSince(message.date) > sameExchangeInterval {
                break
            }
            start = message
            newest = newest ?? message
        }
        
        guard let start, let newest else { return nil }
        var replyStart = ReplyStart(start)
        replyStart.lastPartDate = newest.date
        return replyStart
    }
}

extension ReplyStart.Message {
    init?(_ viewState: RoomTimelineItemViewState) {
        let item: EventBasedTimelineItemProtocol
        switch viewState.type {
        case .text(let message as EventBasedTimelineItemProtocol),
             .image(let message as EventBasedTimelineItemProtocol),
             .video(let message as EventBasedTimelineItemProtocol),
             .audio(let message as EventBasedTimelineItemProtocol),
             .file(let message as EventBasedTimelineItemProtocol),
             .gallery(let message as EventBasedTimelineItemProtocol),
             .emote(let message as EventBasedTimelineItemProtocol),
             .notice(let message as EventBasedTimelineItemProtocol),
             .encrypted(let message as EventBasedTimelineItemProtocol),
             .sticker(let message as EventBasedTimelineItemProtocol),
             .location(let message as EventBasedTimelineItemProtocol),
             .poll(let message as EventBasedTimelineItemProtocol),
             .voice(let message as EventBasedTimelineItemProtocol),
             .liveLocation(let message as EventBasedTimelineItemProtocol),
             .platformNotice(let message as EventBasedTimelineItemProtocol):
            item = message
        case .separator, .redacted, .readMarker, .paginationIndicator, .unsupported, .timelineStart, .state, .group,
             .callInvite, .callNotification, .voiceCall:
            return nil
        }
        self.init(id: item.id.uniqueID, eventID: item.id.eventID, senderID: item.sender.id, isOwn: item.isOutgoing, date: item.timestamp)
    }
}
