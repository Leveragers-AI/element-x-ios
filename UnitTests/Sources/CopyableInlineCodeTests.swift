//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import Testing

/// Leveragers: a tap on inline code copies it, as on Element Web.
@MainActor
struct CopyableInlineCodeTests {
    @Test("Only inline code outside of links and code blocks can be copied with a tap")
    func taggedRanges() throws {
        let html = "<p>Mot de passe : <code>Zq7!mP2#vL9x</code>, page <a href=\"https://example.com\"><code>lien</code></a></p><pre><code>bloc</code></pre>"
        let attributedString = try #require(AttributedStringBuilder(mentionBuilder: MentionBuilder()).fromHTML(html))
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
    
    @Test("The copier puts the code on the clipboard")
    func copy() {
        let userIndicatorController = UserIndicatorControllerMock()
        
        InlineCodeCopier.copy("Zq7!mP2#vL9x", userIndicatorController: userIndicatorController)
        
        #expect(UIPasteboard.general.string == "Zq7!mP2#vL9x")
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 1)
    }
}
