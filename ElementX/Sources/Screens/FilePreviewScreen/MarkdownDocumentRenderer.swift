//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// Leveragers: turns a Markdown file into an HTML page, so QuickLook shows it formatted rather than as raw text.
///
/// The page loads nothing: images become links and its content security policy blocks scripts and requests.
nonisolated enum MarkdownDocumentRenderer {
    /// Larger files stay raw text, as a parse that long would keep the preview waiting.
    static let maximumFileSize = 2_000_000
    
    private static let fileExtensions: Set = ["md", "markdown", "mdown", "mkd", "mkdn"]
    
    /// Whether the file at the given URL is Markdown, going by its extension.
    static func isMarkdownFile(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }
    
    /// Writes the formatted page of the given Markdown file into the temporary directory,
    /// returning its URL or `nil` when the file isn't Markdown or can't be read as text.
    @concurrent
    static func renderedFile(for fileURL: URL) async -> URL? {
        guard isMarkdownFile(fileURL),
              let size = try? FileManager.default.sizeForItem(at: fileURL), size <= maximumFileSize,
              let data = try? Data(contentsOf: fileURL),
              let markdown = String(data: data, encoding: .utf8),
              let html = html(fromMarkdown: markdown, title: fileURL.lastPathComponent) else {
            return nil
        }
        
        let directory = URL.temporaryDirectory.appending(path: "FormattedDocuments/\(UUID().uuidString)", directoryHint: .isDirectory)
        let pageURL = directory.appending(path: fileURL.deletingPathExtension().lastPathComponent).appendingPathExtension("html")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(html.utf8).write(to: pageURL)
            return pageURL
        } catch {
            MXLog.error("Failed writing the formatted Markdown document: \(error)")
            return nil
        }
    }
    
    /// A standalone HTML page showing the given Markdown, `nil` when it can't be parsed.
    static func html(fromMarkdown markdown: String, title: String) -> String? {
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false,
                                                              interpretedSyntax: .full,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let document = try? AttributedString(markdown: markdown, options: options) else { return nil }
        
        var writer = HTMLWriter()
        for run in document.runs {
            writer.write(String(document[run.range].characters),
                         blocks: run.presentationIntent?.components.reversed() ?? [],
                         inline: run.inlinePresentationIntent ?? [],
                         link: run.link,
                         imageURL: run.imageURL)
        }
        writer.closeBlocks(downTo: 0)
        
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escaped(title))</title>
        <style>\(stylesheet)</style>
        </head>
        <body><article>\(writer.html)</article></body>
        </html>
        """
    }
    
    // MARK: - Private
    
    /// Writes the runs of a parsed document as HTML, opening and closing their blocks as they change.
    private struct HTMLWriter {
        private(set) var html = ""
        
        /// The blocks around the last run, outermost first, with the tag that closes each of them.
        private var openBlocks: [(block: PresentationIntent.IntentType, closingTag: String)] = []
        /// The columns of the table being written, for the alignment of its cells.
        private var tableColumns: [PresentationIntent.TableColumn] = []
        
        mutating func write(_ text: String,
                            blocks: [PresentationIntent.IntentType],
                            inline: InlinePresentationIntent,
                            link: URL?,
                            imageURL: URL?) {
            let sharedCount = zip(openBlocks, blocks).prefix { $0.block.identity == $1.identity }.count
            closeBlocks(downTo: sharedCount)
            for index in sharedCount..<blocks.count {
                let (openingTag, closingTag) = tags(for: blocks[index].kind,
                                                    following: blocks.dropFirst(index + 1).first,
                                                    inside: index > 0 ? blocks[index - 1] : nil)
                html += openingTag
                openBlocks.append((blocks[index], closingTag))
            }
            
            // A separator carries no text of its own.
            if case .thematicBreak = blocks.last?.kind {
                return
            }
            
            writeInline(text, inline: inline, link: link, imageURL: imageURL)
        }
        
        mutating func closeBlocks(downTo count: Int) {
            while openBlocks.count > count {
                html += openBlocks.removeLast().closingTag
            }
        }
        
        private mutating func tags(for kind: PresentationIntent.Kind,
                                   following nextBlock: PresentationIntent.IntentType?,
                                   inside parentBlock: PresentationIntent.IntentType?) -> (opening: String, closing: String) {
            switch kind {
            case .paragraph:
                return ("<p>", "</p>")
            case .header(let level):
                let tag = "h\(min(max(level, 1), 6))"
                return ("<\(tag)>", "</\(tag)>")
            case .orderedList:
                if case .listItem(let ordinal) = nextBlock?.kind, ordinal != 1 {
                    return ("<ol start=\"\(ordinal)\">", "</ol>")
                }
                return ("<ol>", "</ol>")
            case .unorderedList:
                return ("<ul>", "</ul>")
            case .listItem:
                return ("<li>", "</li>")
            case .codeBlock(let languageHint):
                var opening = "<div class=\"code\">"
                if let languageHint, let language = LeveragersMessageFormatting.languageName(forClassNames: "language-\(languageHint)") {
                    opening += "<div class=\"language\">\(escaped(language))</div>"
                }
                return (opening + "<pre><code>", "</code></pre></div>")
            case .blockQuote:
                return ("<blockquote>", "</blockquote>")
            case .thematicBreak:
                return ("<hr>", "")
            case .table(let columns):
                tableColumns = columns
                return ("<div class=\"table\"><table>", "</table></div>")
            case .tableHeaderRow, .tableRow:
                return ("<tr>", "</tr>")
            case .tableCell(let columnIndex):
                let tag = if case .tableHeaderRow = parentBlock?.kind {
                    "th"
                } else {
                    "td"
                }
                return ("<\(tag)\(alignmentAttribute(forColumn: columnIndex))>", "</\(tag)>")
            @unknown default:
                return ("<div>", "</div>")
            }
        }
        
        private func alignmentAttribute(forColumn index: Int) -> String {
            guard tableColumns.indices.contains(index) else { return "" }
            switch tableColumns[index].alignment {
            case .center: return " style=\"text-align:center\""
            case .right: return " style=\"text-align:right\""
            default: return ""
            }
        }
        
        private mutating func writeInline(_ text: String, inline: InlinePresentationIntent, link: URL?, imageURL: URL?) {
            if inline.contains(.lineBreak) {
                html += "<br>"
                return
            }
            if inline.contains(.softBreak) {
                html += " "
                return
            }
            
            // Images aren't loaded, their description links to them instead.
            let destination = (imageURL ?? link).flatMap(safeLinkDestination)
            
            var openingTags = ""
            var closingTags = ""
            func wrap(_ tag: String, attributes: String = "") {
                openingTags += "<\(tag)\(attributes)>"
                closingTags = "</\(tag)>" + closingTags
            }
            
            if let destination {
                wrap("a", attributes: " href=\"\(escaped(destination))\"")
            }
            if inline.contains(.stronglyEmphasized) {
                wrap("strong")
            }
            if inline.contains(.emphasized) {
                wrap("em")
            }
            if inline.contains(.strikethrough) {
                wrap("del")
            }
            if inline.contains(.code) {
                wrap("code")
            }
            
            let isCodeBlock = if case .codeBlock = openBlocks.last?.block.kind {
                true
            } else {
                false
            }
            // The parser keeps the newline that ends a code block, which would show as an empty last line.
            let content = isCodeBlock && text.hasSuffix("\n") ? String(text.dropLast()) : text
            html += openingTags + escaped(content.isEmpty && imageURL != nil ? destination ?? "" : content) + closingTags
        }
        
        /// The link as text when it leads to the web or to an email address, `nil` for any other scheme.
        private func safeLinkDestination(_ url: URL) -> String? {
            guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
            return url.absoluteString
        }
    }
    
    private static func escaped(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }
    
    // The message styles of our Element Web `config.json`, as in `LeveragersMessageFormatting`, on the app's cream background.
    private static let stylesheet = """
    :root { color-scheme: light; }
    html { -webkit-text-size-adjust: 100%; }
    body { margin: 0; background: #FAF8F4; color: #0F1627; font: -apple-system-body; line-height: 1.55; overflow-wrap: anywhere; }
    article { max-width: 46em; margin: 0 auto; padding: 24px 20px 48px; }
    h1, h2, h3, h4, h5, h6 { font-weight: 600; letter-spacing: -0.01em; line-height: 1.25; margin: 1.4em 0 0.5em; }
    h1 { font-size: 1.6em; } h2 { font-size: 1.35em; } h3 { font-size: 1.15em; } h4, h5, h6 { font-size: 1em; }
    article > :first-child { margin-top: 0; }
    p { margin: 0 0 0.9em; }
    ul, ol { margin: 0 0 0.9em; padding-left: 1.5em; }
    li { margin: 0.25em 0; }
    li > p { margin: 0; }
    li > ul, li > ol { margin: 0.25em 0 0; }
    a { color: inherit; text-decoration: underline; text-decoration-color: rgba(10, 10, 10, 0.4); text-underline-offset: 2px; }
    code { font-family: ui-monospace, Menlo, monospace; font-size: 0.88em; background: rgba(15, 22, 39, 0.07); border-radius: 4px; padding: 0.1em 0.3em; }
    .code { background: #FFFFFF; border: 1px solid rgba(15, 22, 39, 0.1); border-radius: 10px; padding: 10px 12px; margin: 0 0 0.9em; }
    .code .language { font-size: 0.75em; color: rgba(15, 22, 39, 0.5); margin-bottom: 6px; }
    pre { margin: 0; white-space: pre-wrap; }
    pre code { background: none; padding: 0; border-radius: 0; font-size: 0.85em; line-height: 1.5; }
    blockquote { margin: 0 0 0.9em; padding-left: 12px; border-left: 3px solid rgba(15, 22, 39, 0.18); color: #4A5468; }
    hr { border: none; border-top: 1px solid rgba(15, 22, 39, 0.12); margin: 1.5em 0; }
    .table { background: #FFFFFF; border: 1px solid rgba(15, 22, 39, 0.1); border-radius: 10px; overflow: hidden; margin: 0 0 0.9em; }
    table { border-collapse: collapse; width: 100%; }
    th, td { padding: 8px 10px; text-align: left; vertical-align: top; }
    th { background: rgba(15, 22, 39, 0.035); color: rgba(15, 22, 39, 0.62); font-size: 0.8em; font-weight: 600; }
    tr + tr td, tr + tr th { border-top: 1px solid rgba(15, 22, 39, 0.07); }
    """
}
