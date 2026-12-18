//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import Testing
import UniformTypeIdentifiers

/// Leveragers: a tap on inline code copies it, as on Element Web.
@MainActor
struct CopyableInlineCodeTests {
    @Test("Only inline code outside of links and code blocks can be copied with a tap")
    func taggedRanges() throws {
        let html = "<p>Mot de passe : <code>Zq7!mP2#vL9x</code>, page <a href=\"https://example.com\"><code>lien</code></a></p><pre><code>bloc</code></pre>"
        let attributedString = try #require(AttributedStringBuilder(mentionBuilder: MentionBuilder(), permalinkBuilder: .mock).fromHTML(html))
        let text = try NSMutableAttributedString(attributedString: NSAttributedString(attributedString, including: \.elementX))
        
        text.tagCopyableInlineCode()
        
        var taggedTexts: [String] = []
        text.enumerateAttribute(.textItemTag, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value as? String == NSMutableAttributedString.copyableInlineCodeTag {
                taggedTexts.append(text.attributedSubstring(from: range).string)
            }
        }
        #expect(taggedTexts == ["Zq7!mP2#vL9x"])
    }
    
    @Test("The code is copied to this device only, for two minutes")
    func copy() throws {
        let pasteboard = PasteboardSpy()
        let userIndicatorController = UserIndicatorControllerMock()
        
        InlineCodeCopier.copy("Zq7!mP2#vL9x", userIndicatorController: userIndicatorController, pasteboard: pasteboard)
        
        #expect(pasteboard.items.count == 1)
        #expect(pasteboard.items.first?[UTType.plainText.identifier] as? String == "Zq7!mP2#vL9x")
        #expect(pasteboard.options[.localOnly] as? Bool == true)
        let expirationDate = try #require(pasteboard.options[.expirationDate] as? Date)
        #expect(abs(expirationDate.timeIntervalSinceNow - 120) < 5)
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 1)
    }
    
    @Test("The copied code can be pasted")
    func pasteAfterCopy() {
        InlineCodeCopier.copy("Zq7!mP2#vL9x", userIndicatorController: UserIndicatorControllerMock())
        
        #expect(UIPasteboard.general.string == "Zq7!mP2#vL9x")
    }
}

private final class PasteboardSpy: LeveragersPasteboard {
    private(set) var items: [[String: Any]] = []
    private(set) var options: [UIPasteboard.OptionsKey: Any] = [:]
    
    func setItems(_ items: [[String: Any]], options: [UIPasteboard.OptionsKey: Any]) {
        self.items = items
        self.options = options
    }
}
