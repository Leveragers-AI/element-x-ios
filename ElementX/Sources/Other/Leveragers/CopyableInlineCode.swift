//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

extension NSMutableAttributedString {
    /// Leveragers: the tag of inline code that a tap copies, as on Element Web.
    static let copyableInlineCodeTag = "leveragers.copyableInlineCode"
    
    /// Leveragers: tags the inline code outside of links and code blocks, so that a tap copies it.
    func tagCopyableInlineCode() {
        var ranges: [NSRange] = []
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            if attributes[.InlineCode] != nil, attributes[.link] == nil, attributes[.CodeBlock] == nil {
                ranges.append(range)
            }
        }
        for range in ranges {
            addAttribute(.textItemTag, value: Self.copyableInlineCodeTag, range: range)
        }
    }
}

/// Leveragers: copies the inline code of a message that was tapped.
enum InlineCodeCopier {
    /// Puts the code on the clipboard and says so in a toast.
    static func copy(_ code: String, userIndicatorController: UserIndicatorControllerProtocol) {
        UIPasteboard.general.string = code
        userIndicatorController.submitIndicator(UserIndicator(id: "\(Self.self)-Copied",
                                                              type: .toast,
                                                              title: L10n.commonCopiedToClipboard,
                                                              icon: \.check))
    }
}
