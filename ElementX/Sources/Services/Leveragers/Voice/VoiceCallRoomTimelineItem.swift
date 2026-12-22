//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct VoiceCallRoomTimelineItem: TextBasedRoomTimelineItem, Equatable {
    let id: TimelineItemIdentifier
    let timestamp: Date
    let isOutgoing: Bool
    let isEditable: Bool
    let canBeRepliedTo: Bool
    
    let sender: TimelineItemSender
    
    let content: NoticeRoomTimelineItemContent
    let recap: VoiceCallRecap
    
    var properties = RoomTimelineItemProperties()
    
    let notice: NoticeRoomTimelineItem
    
    init(notice: NoticeRoomTimelineItem, recap: VoiceCallRecap) {
        self.notice = notice
        id = notice.id
        timestamp = notice.timestamp
        isOutgoing = notice.isOutgoing
        isEditable = notice.isEditable
        canBeRepliedTo = notice.canBeRepliedTo
        sender = notice.sender
        content = notice.content
        properties = notice.properties
        self.recap = recap
    }
    
    var body: String {
        content.body
    }
    
    var contentType: EventBasedMessageTimelineItemContentType {
        .notice(content)
    }
}
