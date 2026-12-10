//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UniformTypeIdentifiers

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
    /// How long the code stays on the clipboard: it is often a password.
    static let clipboardLifetime: TimeInterval = 2 * 60
    
    /// Puts the code on this device's clipboard for a short while and says so in a toast.
    static func copy(_ code: String,
                     userIndicatorController: UserIndicatorControllerProtocol,
                     pasteboard: LeveragersPasteboard = UIPasteboard.general) {
        // Kept off Universal Clipboard (the Mac, the iPad) and cleared after a while, as for a password.
        pasteboard.setItems([[UTType.plainText.identifier: code]],
                            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(clipboardLifetime)])
        userIndicatorController.submitIndicator(UserIndicator(id: "\(Self.self)-Copied",
                                                              type: .toast,
                                                              title: L10n.commonCopiedToClipboard,
                                                              icon: \.check))
    }
}

/// Leveragers: the clipboard our copies go to (inline code, messages), replaced in the tests.
protocol LeveragersPasteboard {
    func setItems(_ items: [[String: Any]], options: [UIPasteboard.OptionsKey: Any])
}

extension UIPasteboard: LeveragersPasteboard { }
