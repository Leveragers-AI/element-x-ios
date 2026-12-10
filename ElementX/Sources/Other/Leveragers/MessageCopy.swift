//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftSoup
import SwiftUI
import UniformTypeIdentifiers

/// Leveragers: what Copy in a message's menu puts on the clipboard, the message as the user reads it, as on Element Web
/// (`messageCopy.ts`, PR web #24).
///
/// Two versions, and each app takes the one it reads:
/// - plain text (WhatsApp, Messages, text fields): paragraphs apart, list markers written out, the lines of a block,
///   links followed by their address, never any Markdown;
/// - clean HTML (Mail, Notes, Word): bold, italics, links, lists, paragraphs and tables, with no font or colour of
///   the app; a draft written in a block becomes ordinary paragraphs, a real code block stays a bare `<pre>`.
struct MessageCopy: Equatable {
    let text: String
    let html: String
    
    /// The copy of a message: its HTML when it has some, otherwise its text as it is.
    init(body: String, html: String?) {
        guard let html, let fragment = try? SwiftSoup.parseBodyFragment(html), let root = fragment.body() else {
            text = body
            self.html = Self.linesParagraph(Self.escaped(body).replacingOccurrences(of: "\n", with: "<br>"))
            return
        }
        
        // The quote of the replied-to message, which older clients put in replies.
        _ = try? root.select("mx-reply").remove()
        
        let writer = PlainTextWriter()
        Self.writeText(root, to: writer, keepsLines: false, depth: 0)
        text = writer.text
        self.html = Self.writeHTML(root, mode: .normal)
    }
    
    /// Puts the copy of the message on the clipboard; a message with nothing to format (a file's name) as plain text.
    static func copy(_ item: EventBasedMessageTimelineItemProtocol, pasteboard: LeveragersPasteboard = UIPasteboard.general) {
        let copy: MessageCopy? = switch item.contentType {
        case .text(let content): MessageCopy(body: content.body, html: content.formattedBodyHTMLString)
        case .notice(let content): MessageCopy(body: content.body, html: content.formattedBodyHTMLString)
        case .emote(let content): MessageCopy(body: content.body, html: content.formattedBodyHTMLString)
        default: nil
        }
        
        guard let copy else {
            pasteboard.setItems([[UTType.utf8PlainText.identifier: item.body]], options: [:])
            return
        }
        
        pasteboard.setItems([[UTType.html.identifier: copy.clipboardHTML, UTType.utf8PlainText.identifier: copy.text]], options: [:])
    }
    
    /// The HTML as Mail and Notes read it from the clipboard.
    ///
    /// Without a charset WebKit reads it as Latin-1 (« Ã  » for « à »), and without a font it gives Times rather than
    /// the font of the email: a neutral system font, not the app's.
    var clipboardHTML: String {
        "<meta charset=\"utf-8\"><div style=\"font-family: -apple-system, Helvetica, Arial, sans-serif\">\(html)</div>"
    }
    
    // MARK: - Plain text
    
    private static let paragraphTags: Set = ["p", "blockquote", "table", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "details"]
    private static let skippedTags: Set = ["mx-reply", "style", "script"]
    
    // swiftlint:disable:next cyclomatic_complexity
    private static func writeText(_ node: Node, to writer: PlainTextWriter, keepsLines: Bool, depth: Int) {
        if let textNode = node as? TextNode {
            writer.write(textNode.getWholeText(), raw: keepsLines)
            return
        }
        guard let element = node as? Element else { return }
        
        let tag = element.tagName().lowercased()
        guard !skippedTags.contains(tag) else { return }
        
        func writeChildren(keepsLines: Bool = keepsLines, depth: Int = depth) {
            for child in element.getChildNodes() {
                writeText(child, to: writer, keepsLines: keepsLines, depth: depth)
            }
        }
        
        if keepsLines, tag != "br", tag != "img" {
            // Inside a block, the lines are already in the text.
            writeChildren()
        } else if tag == "br" {
            writer.write("\n", raw: true)
        } else if tag == "img" {
            writer.write((try? element.attr("alt")) ?? "", raw: false)
        } else if tag == "pre" {
            writer.breakLines(2)
            writeChildren(keepsLines: true)
            writer.breakLines(2)
        } else if tag == "ol" || tag == "ul" {
            writer.breakLines(depth == 0 ? 2 : 1)
            // The items are numbered as they come: looking each one up in its list made a long list take seconds.
            var number = listStart(element)
            for child in element.getChildNodes() {
                if let item = child as? Element, item.tagName().lowercased() == "li" {
                    writeListItem(item, marker: tag == "ol" ? "\(number). " : "- ", to: writer, depth: depth + 1)
                    number += 1
                } else {
                    writeText(child, to: writer, keepsLines: keepsLines, depth: depth + 1)
                }
            }
            writer.breakLines(depth == 0 ? 2 : 1)
        } else if tag == "li" {
            // An item outside of a list.
            writeListItem(element, marker: "- ", to: writer, depth: depth)
        } else if tag == "tr" {
            writer.breakLines(1)
            var isFirstCell = true
            for cell in element.getChildNodes() {
                if let cellElement = cell as? Element, ["td", "th"].contains(cellElement.tagName().lowercased()) {
                    if !isFirstCell {
                        writer.write(" | ", raw: true)
                    }
                    isFirstCell = false
                }
                writeText(cell, to: writer, keepsLines: keepsLines, depth: depth)
            }
            writer.breakLines(1)
        } else if tag == "a" {
            writeChildren()
            writer.write(linkSuffix(element), raw: true)
        } else if paragraphTags.contains(tag) {
            writer.startBlock(2)
            writeChildren()
            writer.breakLines(2)
        } else if tag == "div" || tag == "summary" {
            writer.startBlock(1)
            writeChildren()
            writer.breakLines(1)
        } else {
            writeChildren()
        }
    }
    
    /// A list item: its marker (« 1. », « - »), indented under its parent item, then its content.
    private static func writeListItem(_ item: Element, marker: String, to writer: PlainTextWriter, depth: Int) {
        writer.breakLines(1)
        writer.writeListMarker(String(repeating: "   ", count: max(depth - 1, 0)) + marker)
        for child in item.getChildNodes() {
            writeText(child, to: writer, keepsLines: false, depth: depth)
        }
        writer.breakLines(1)
    }
    
    /// The number of the list's first item, kept within bounds: counting the items from `start="9223372036854775807"`
    /// would overflow and crash the app.
    private static func listStart(_ list: Element) -> Int {
        let start = Int(((try? list.attr("start")) ?? "").trimmingCharacters(in: .whitespaces)) ?? 1
        return min(max(start, -1_000_000_000), 1_000_000_000)
    }
    
    /// The address after a link whose text isn't already that address.
    private static func linkSuffix(_ link: Element) -> String {
        guard let href = safeLink(link) else { return "" }
        let text = ((try? link.text()) ?? "").trimmingCharacters(in: .whitespaces)
        let address = href.replacing(/^(?i:mailto:)/, with: "")
        guard !text.isEmpty, text != address, !address.contains(text), !text.contains(address) else { return "" }
        return " (\(address))"
    }
    
    /// The address of a web or email link, `nil` for a mention or any other kind of link.
    private static func safeLink(_ link: Element) -> String? {
        guard let href = try? link.attr("href"),
              href.wholeMatch(of: /(?i:https?:|mailto:).*/) != nil,
              !isMention(href) else {
            return nil
        }
        return href
    }
    
    /// A link to a user, a room or a message (`https://matrix.to/#/@alice:example.org`), shown as a pill in the app.
    private static func isMention(_ href: String) -> Bool {
        guard let url = URL(string: href), let fragment = url.fragment else { return false }
        return url.host() == "matrix.to" || ["/@", "/#", "/!"].contains { fragment.hasPrefix($0) }
    }
    
    // MARK: - HTML
    
    private enum HTMLMode {
        case normal
        /// The line breaks of the text are kept (a draft block).
        case lines
        /// Inside a `<pre>`.
        case code
    }
    
    private static let formattingTags = ["strong": "strong", "b": "strong", "em": "em", "i": "em", "u": "u",
                                         "s": "s", "del": "s", "strike": "s", "sub": "sub", "sup": "sup"]
    private static let structureTags: Set = ["p", "blockquote", "ul", "li", "thead", "tbody", "tr", "th", "td"]
    
    // swiftlint:disable:next cyclomatic_complexity
    private static func writeHTML(_ node: Node, mode: HTMLMode) -> String {
        if let textNode = node as? TextNode {
            let text = escaped(textNode.getWholeText())
            return mode == .lines ? text.replacingOccurrences(of: "\n", with: "<br>") : text
        }
        guard let element = node as? Element else { return "" }
        
        let tag = element.tagName().lowercased()
        guard !skippedTags.contains(tag) else { return "" }
        
        func children(_ childMode: HTMLMode = mode) -> String {
            element.getChildNodes().map { writeHTML($0, mode: childMode) }.joined()
        }
        
        if tag == "br" {
            return "<br>"
        } else if tag == "img" {
            return escaped((try? element.attr("alt")) ?? "")
        } else if mode != .normal {
            return children()
        } else if tag == "pre" {
            return isDraft(element) ? linesParagraph(children(.lines)) : "<pre>\(children(.code).replacing(/\n$/, with: ""))</pre>"
        } else if let formattingTag = formattingTags[tag] {
            return "<\(formattingTag)>\(children())</\(formattingTag)>"
        } else if tag.wholeMatch(of: /h[1-6]/) != nil {
            return "<p><strong>\(children())</strong></p>"
        } else if tag == "a" {
            guard let href = safeLink(element) else { return children() }
            return "<a href=\"\(escaped(href))\">\(children())</a>"
        } else if tag == "ol" {
            let start = listStart(element)
            return "<ol\(start > 1 ? " start=\"\(start)\"" : "")>\(children())</ol>"
        } else if tag == "table" {
            return "<table border=\"1\" cellpadding=\"6\" cellspacing=\"0\">\(children())</table>"
        } else if tag == "hr" {
            return "<hr>"
        } else if structureTags.contains(tag) {
            return "<\(tag)>\(children())</\(tag)>"
        } else {
            return children()
        }
    }
    
    /// A block the agent used for a draft (an email, a message to send) rather than for code, as the timeline shows it.
    private static func isDraft(_ pre: Element) -> Bool {
        let classNames = (try? pre.select("code").first()?.className()) ?? ""
        let text = (try? pre.text(trimAndNormaliseWhitespace: false)) ?? ""
        return LeveragersMessageFormatting.isDraft(classNames: classNames, text: text)
    }
    
    /// Text whose line breaks are `<br>`, as a paragraph, without the breaks at its ends.
    private static func linesParagraph(_ html: String) -> String {
        "<p>\(html.replacing(/^(<br>)+|(<br>)+$/, with: ""))</p>"
    }
    
    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Plain text written piece by piece, with the white space collapsed as the app shows it.
private final class PlainTextWriter {
    private var output = ""
    /// Whether nothing was written since a list item's marker: the item's first paragraph goes on the marker's line
    /// (`<li><p>…</p></li>`, a list with blank lines between its items in Markdown), not below a lone « 1. ».
    private var isAfterListMarker = false
    
    var text: String {
        output.replacing(/[ \t]+\n/, with: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// Writes `string`, as it is when `raw`, otherwise with its white space collapsed into single spaces.
    func write(_ string: String, raw: Bool) {
        var string = string
        if !raw {
            string = string.replacing(/\s+/, with: " ")
            if output.isEmpty || output.hasSuffix("\n") {
                string = string.replacing(/^\x20/, with: "")
            }
            if string.isEmpty || (string == " " && output.hasSuffix(" ")) {
                return
            }
        }
        guard !string.isEmpty else { return }
        output += string
        isAfterListMarker = false
    }
    
    /// Writes a list item's marker (« 1. », « - »), indentation included.
    func writeListMarker(_ marker: String) {
        output += marker
        isAfterListMarker = true
    }
    
    /// Starts a block (a paragraph, a title, a quote) as `breakLines` does, except right after a list item's marker.
    func startBlock(_ count: Int) {
        guard !isAfterListMarker else { return }
        breakLines(count)
    }
    
    /// Ends the current line, leaving `count` line breaks (1: the next line, 2: a blank line), never at the start.
    func breakLines(_ count: Int) {
        isAfterListMarker = false
        // By hand rather than with a regular expression over the whole text, which made a long message take seconds.
        while output.last == " " || output.last == "\t" {
            output.removeLast()
        }
        guard !output.isEmpty else { return }
        let current = output.reversed().prefix { $0 == "\n" }.count
        if current < count {
            output += String(repeating: "\n", count: count - current)
        }
    }
}
