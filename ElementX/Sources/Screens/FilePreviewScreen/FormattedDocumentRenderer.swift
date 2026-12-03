//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// Leveragers: turns a text file QuickLook shows raw (Markdown, JSON, CSV, TSV) into an HTML page that shows it formatted,
/// like the document viewer of Element Web.
///
/// The page loads nothing: its content security policy blocks scripts and requests.
nonisolated enum FormattedDocumentRenderer {
    /// The kinds of file that get a formatted page.
    enum Format: Equatable {
        case markdown
        case json
        /// Comma or semicolon separated values, whichever the header row uses most.
        case csv
        case tsv
    }
    
    /// Larger files stay raw text, as a parse that long would keep the preview waiting.
    static let maximumFileSize = 2_000_000
    /// Tables stop after this many rows, saying how many more the file holds.
    static let maximumRowCount = 1000
    
    /// The format of the file at the given URL, going by its extension, `nil` for a file shown as it is.
    static func format(of url: URL) -> Format? {
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "mdown", "mkd", "mkdn": .markdown
        case "json", "geojson": .json
        case "csv": .csv
        case "tsv", "tab": .tsv
        default: nil
        }
    }
    
    /// Writes the formatted page of the given file into the temporary directory, returning its URL,
    /// or `nil` when the file is shown as it is or can't be read as UTF-8 text in its format.
    @concurrent
    static func renderedFile(for fileURL: URL) async -> URL? {
        guard let format = format(of: fileURL),
              let size = try? FileManager.default.sizeForItem(at: fileURL), size <= maximumFileSize,
              let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8),
              let html = html(for: text, format: format, title: fileURL.lastPathComponent) else {
            return nil
        }
        
        let directory = URL.temporaryDirectory.appending(path: "FormattedDocuments/\(UUID().uuidString)", directoryHint: .isDirectory)
        let pageURL = directory.appending(path: fileURL.deletingPathExtension().lastPathComponent).appendingPathExtension("html")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(html.utf8).write(to: pageURL)
            return pageURL
        } catch {
            MXLog.error("Failed writing the formatted document: \(error)")
            return nil
        }
    }
    
    /// A standalone HTML page showing the given text in its format, `nil` when the text isn't valid in it.
    static func html(for text: String, format: Format, title: String) -> String? {
        // Editors on Windows often start UTF-8 files with a byte order mark.
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        
        let body: String? = switch format {
        case .markdown: MarkdownDocumentRenderer.body(fromMarkdown: text)
        case .json: JSONDocumentRenderer.body(fromJSON: text)
        case .csv: DelimitedTextDocumentRenderer.body(fromText: text, separator: DelimitedTextDocumentRenderer.likelySeparator(of: text))
        case .tsv: DelimitedTextDocumentRenderer.body(fromText: text, separator: "\t")
        }
        guard let body else { return nil }
        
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
        <body><article>\(body)</article></body>
        </html>
        """
    }
    
    /// The note closing a table that stopped before the end of the file.
    static func truncationNote(hiddenRowCount: Int) -> String {
        "<p class=\"note\">\(escaped(LeveragersL10n.documentRowsNotShown(hiddenRowCount)))</p>"
    }
    
    /// The text with the characters that HTML reads as markup escaped.
    static func escaped(_ text: String) -> String {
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
    .table { background: #FFFFFF; border: 1px solid rgba(15, 22, 39, 0.1); border-radius: 10px; overflow-x: auto; margin: 0 0 0.9em; }
    table { border-collapse: collapse; width: 100%; }
    th, td { padding: 8px 10px; text-align: left; vertical-align: top; white-space: pre-line; overflow-wrap: normal; min-width: 4.5em; max-width: 22em; }
    th { background: rgba(15, 22, 39, 0.035); color: rgba(15, 22, 39, 0.62); font-size: 0.8em; font-weight: 600; }
    tr + tr td, tr + tr th { border-top: 1px solid rgba(15, 22, 39, 0.07); }
    th.numeric, td.numeric { text-align: right; white-space: nowrap; font-variant-numeric: tabular-nums; }
    .note { font-size: 0.85em; color: rgba(15, 22, 39, 0.5); }
    .tree { font-family: ui-monospace, Menlo, monospace; font-size: 0.85em; }
    .tree, .tree ul { list-style: none; margin: 0; padding-left: 1.1em; }
    .tree { padding-left: 0; }
    .tree li { margin: 0.15em 0; }
    .tree summary { cursor: pointer; }
    .tree .key { font-weight: 600; }
    .tree .count { color: rgba(15, 22, 39, 0.45); }
    .string { color: #1F6B43; }
    .number { color: #1D4E89; }
    .literal { color: #7A3E9D; }
    """
}
