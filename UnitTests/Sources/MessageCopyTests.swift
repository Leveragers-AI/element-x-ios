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

/// Leveragers: the cases of `messageCopy.test.ts` on Element Web that make sense on iOS.
struct MessageCopyTests {
    // MARK: - Plain text
    
    @Test("Paragraphs stay apart and the line breaks inside a paragraph are kept")
    func paragraphs() {
        let copy = MessageCopy(body: "", html: "<p>Bonjour Marc,</p>\n<p>Merci pour ton retour.<br />\nJe te propose jeudi 10h.</p>\n<p>Olivier</p>")
        #expect(copy.text == "Bonjour Marc,\n\nMerci pour ton retour.\nJe te propose jeudi 10h.\n\nOlivier")
        #expect(copy.html == "<p>Bonjour Marc,</p>\n<p>Merci pour ton retour.<br>\nJe te propose jeudi 10h.</p>\n<p>Olivier</p>")
    }
    
    @Test("List numbers and bullets are written out, from the list's start, nested lists indented")
    func lists() {
        let copy = MessageCopy(body: "", html: "<p>À faire</p><ol start=\"3\"><li>Relancer Marc</li><li>Devis<ul><li>prix</li><li>délais</li></ul></li></ol>")
        #expect(copy.text == "À faire\n\n3. Relancer Marc\n4. Devis\n   - prix\n   - délais")
    }
    
    @Test("An item's first paragraph stays on its number's line, in a list with blank lines between its items")
    func looseList() {
        let copy = MessageCopy(body: "", html: "<ol>\n<li><p>Relancer Marc</p>\n</li>\n<li><p>Envoyer le devis</p>\n<p>avant jeudi</p>\n</li>\n</ol>")
        #expect(copy.text == "1. Relancer Marc\n\n2. Envoyer le devis\n\navant jeudi")
    }
    
    @Test("An absurd list start is kept within bounds instead of overflowing")
    func hugeListStart() {
        let copy = MessageCopy(body: "", html: "<ol start=\"9223372036854775807\"><li>a</li><li>b</li></ol>")
        #expect(copy.text == "1000000000. a\n1000000001. b")
        #expect(copy.html == "<ol start=\"1000000000\"><li>a</li><li>b</li></ol>")
    }
    
    @Test("A block keeps its lines and its indentation")
    func blockLines() {
        let copy = MessageCopy(body: "", html: "<p>Brouillon :</p><pre><code>Bonjour Marc,\n\n  Merci.\n</code></pre>")
        #expect(copy.text == "Brouillon :\n\nBonjour Marc,\n\n  Merci.")
    }
    
    @Test("A paragraph without a line break is one line, as the app shows it")
    func collapsedWhiteSpace() {
        #expect(MessageCopy(body: "", html: "<p>une\nseule   ligne</p>").text == "une seule ligne")
    }
    
    @Test("A link is followed by its address unless its text is the address, a mention is plain text")
    func linksAndMentions() {
        let copy = MessageCopy(body: "",
                               html: "<p><a href=\"https://exemple.fr/devis\">le devis</a>, <a href=\"https://exemple.fr\">https://exemple.fr</a>, "
                                   + "<a href=\"mailto:marc@exemple.fr\">Marc</a>, <a href=\"https://matrix.to/#/@kimi:localhost\">Kimi</a></p>")
        #expect(copy.text == "le devis (https://exemple.fr/devis), https://exemple.fr, Marc (marc@exemple.fr), Kimi")
        #expect(copy.html == "<p><a href=\"https://exemple.fr/devis\">le devis</a>, <a href=\"https://exemple.fr\">https://exemple.fr</a>, "
            + "<a href=\"mailto:marc@exemple.fr\">Marc</a>, Kimi</p>")
    }
    
    @Test("A table gives one line per row")
    func tableText() {
        let copy = MessageCopy(body: "", html: "<table><thead><tr><th>Nom</th><th>Prix</th></tr></thead><tbody><tr><td>A</td><td>10 €</td></tr></tbody></table>")
        #expect(copy.text == "Nom | Prix\nA | 10 €")
    }
    
    @Test("A message sent as plain text is copied as it is, its line breaks kept in the HTML, which is escaped")
    func plainMessage() {
        let copy = MessageCopy(body: "Bonjour <b>&\n\nMerci.\n  Olivier", html: nil)
        #expect(copy.text == "Bonjour <b>&\n\nMerci.\n  Olivier")
        #expect(copy.html == "<p>Bonjour &lt;b&gt;&amp;<br><br>Merci.<br>  Olivier</p>")
    }
    
    @Test("The quote of the replied-to message is left out")
    func replyQuote() {
        let copy = MessageCopy(body: "", html: "<mx-reply><blockquote><a href=\"https://matrix.to/#/!r:l/$e\">En réponse à</a> message cité</blockquote></mx-reply>la réponse")
        #expect(copy.text == "la réponse")
        #expect(copy.html == "la réponse")
    }
    
    // MARK: - HTML
    
    @Test("Bold, italics, underline, strikethrough and links are kept, with no class or style of the app")
    func formatting() {
        let copy = MessageCopy(body: "",
                               html: "<p class=\"x\" style=\"color:red\"><strong>Gras</strong>, <em>italique</em>, <u>souligné</u>, "
                                   + "<del>barré</del>, <a href=\"https://exemple.fr\" class=\"y\">lien</a>, <code>npm run</code></p>")
        #expect(copy.html == "<p><strong>Gras</strong>, <em>italique</em>, <u>souligné</u>, <s>barré</s>, "
            + "<a href=\"https://exemple.fr\">lien</a>, npm run</p>")
        #expect(copy.text == "Gras, italique, souligné, barré, lien (https://exemple.fr), npm run")
    }
    
    @Test("Titles become bold paragraphs, lists keep their start and their nesting")
    func titlesAndLists() {
        let copy = MessageCopy(body: "", html: "<h2>Titre</h2><ol start=\"3\"><li>un<ul><li>a</li></ul></li><li>deux</li></ol>")
        #expect(copy.html == "<p><strong>Titre</strong></p><ol start=\"3\"><li>un<ul><li>a</li></ul></li><li>deux</li></ol>")
        #expect(copy.text == "Titre\n\n3. un\n   - a\n4. deux")
    }
    
    @Test("A draft block becomes an ordinary paragraph")
    func draftBlock() {
        let copy = MessageCopy(body: "", html: "<pre><code>Bonjour,\n\nMerci.\n</code></pre>")
        #expect(copy.html == "<p>Bonjour,<br><br>Merci.</p>")
        #expect(copy.text == "Bonjour,\n\nMerci.")
    }
    
    @Test("A code block stays a bare block, without the language or the highlighting")
    func codeBlock() {
        let copy = MessageCopy(body: "", html: "<pre><code class=\"language-python\"><span class=\"hljs\">print</span>(1 &lt; 2)\n</code></pre>")
        #expect(copy.html == "<pre>print(1 &lt; 2)</pre>")
        #expect(copy.text == "print(1 < 2)")
    }
    
    @Test("Links that are not web or email addresses are dropped")
    func unsafeLinks() {
        #expect(MessageCopy(body: "", html: "<p><a href=\"javascript:alert(1)\">piège</a></p>").html == "<p>piège</p>")
    }
    
    @Test("Tables have a simple border and no style")
    func tableHTML() {
        let copy = MessageCopy(body: "", html: "<table class=\"t\"><tbody><tr><td data-label=\"Nom\">A</td></tr></tbody></table>")
        #expect(copy.html == "<table border=\"1\" cellpadding=\"6\" cellspacing=\"0\"><tbody><tr><td>A</td></tr></tbody></table>")
    }
    
    // MARK: - Clipboard
    
    @Test("Copy puts the plain text and the HTML of a message on the clipboard, as one item")
    func copyMessage() {
        let pasteboard = PasteboardSpy()
        let item = TextRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                        sender: .init(id: "@kimi:localhost"),
                                        content: .init(body: "**Gras**", formattedBodyHTMLString: "<p><strong>Gras</strong></p>"))
        
        MessageCopy.copy(item, pasteboard: pasteboard)
        
        #expect(pasteboard.items.count == 1)
        #expect(pasteboard.items.first?[UTType.utf8PlainText.identifier] as? String == "Gras")
        #expect(pasteboard.items.first?[UTType.html.identifier] as? String
            == "<meta charset=\"utf-8\"><div style=\"font-family: -apple-system, Helvetica, Arial, sans-serif\"><p><strong>Gras</strong></p></div>")
    }
    
    @Test("Copy of an agent's notice uses its HTML too")
    func copyNotice() {
        let pasteboard = PasteboardSpy()
        let item = NoticeRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                          sender: .init(id: "@kimi:localhost"),
                                          content: .init(body: "- un", formattedBodyHTMLString: "<ul><li>un</li></ul>"))
        
        MessageCopy.copy(item, pasteboard: pasteboard)
        
        #expect(pasteboard.items.first?[UTType.utf8PlainText.identifier] as? String == "- un")
        #expect((pasteboard.items.first?[UTType.html.identifier] as? String)?.contains("<ul><li>un</li></ul>") == true)
    }
    
    @Test("Copy of a message with nothing to format puts only its text on the clipboard")
    func copyFile() {
        let pasteboard = PasteboardSpy()
        let item = FileRoomTimelineItem(id: .randomEvent, timestamp: .mock, isOutgoing: false, isEditable: false, canBeRepliedTo: true,
                                        sender: .init(id: "@kimi:localhost"),
                                        content: .init(filename: "devis.pdf", source: nil, fileSize: nil, thumbnailSource: nil, contentType: .pdf))
        
        MessageCopy.copy(item, pasteboard: pasteboard)
        
        #expect(pasteboard.items.first?.keys.sorted() == [UTType.utf8PlainText.identifier])
        #expect(pasteboard.items.first?[UTType.utf8PlainText.identifier] as? String == item.body)
    }
}

private final class PasteboardSpy: LeveragersPasteboard {
    private(set) var items: [[String: Any]] = []
    
    func setItems(_ items: [[String: Any]], options: [UIPasteboard.OptionsKey: Any]) {
        self.items = items
    }
}
