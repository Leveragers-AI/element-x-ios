//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: a message of the platform shown as a card. It stays the text or notice it is for everything else
/// (copy, reply, forward…).
nonisolated struct PlatformNoticeRoomTimelineItem: EventBasedMessageTimelineItemProtocol, Equatable {
    let id: TimelineItemIdentifier
    let timestamp: Date
    let isOutgoing: Bool
    let isEditable: Bool
    let canBeRepliedTo: Bool
    
    let sender: TimelineItemSender
    
    let body: String
    let contentType: EventBasedMessageTimelineItemContentType
    let notice: PlatformNotice
    
    var properties = RoomTimelineItemProperties()
    
    init(message: EventBasedMessageTimelineItemProtocol, notice: PlatformNotice) {
        id = message.id
        timestamp = message.timestamp
        isOutgoing = message.isOutgoing
        isEditable = message.isEditable
        canBeRepliedTo = message.canBeRepliedTo
        sender = message.sender
        body = message.body
        contentType = message.contentType
        properties = message.properties
        self.notice = notice
    }
}
