//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import UIKit

nonisolated struct NoticeRoomTimelineItemContent: Hashable {
    let body: String
    var formattedBody: AttributedString?
    /// Leveragers: the HTML of the event, for Copy (`MessageCopy`).
    var formattedBodyHTMLString: String?
}

extension NoticeRoomTimelineItemContent {
    /// Leveragers: whether the notice has bold text or several lines (paragraphs, lists, headings), shown on a card
    /// like on Element Web rather than as a short grey line.
    var isFormatted: Bool {
        let text = formattedBody ?? AttributedString(body)
        return text.characters.contains("\n") || text.runs.contains { $0.uiKit.font?.fontDescriptor.symbolicTraits.contains(.traitBold) == true }
    }
}
