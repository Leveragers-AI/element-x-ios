//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct MarkdownDocumentRendererTests {
    @Test("Headings, emphasis, lists, quotes and separators become their HTML elements")
    func blocks() throws {
        let body = try body(of: """
        # Title
        
        Some **bold**, *italic*, ~~struck~~ and `code`.
        
        3. Three
        4. Four
        
        - One
          - Nested
        
        > Quoted
        
        ---
        """)
        
        #expect(body == "<h1>Title</h1>"
            + "<p>Some <strong>bold</strong>, <em>italic</em>, <del>struck</del> and <code>code</code>.</p>"
            + "<ol start=\"3\"><li><p>Three</p></li><li><p>Four</p></li></ol>"
            + "<ul><li><p>One</p><ul><li><p>Nested</p></li></ul></li></ul>"
            + "<blockquote><p>Quoted</p></blockquote>"
            + "<hr>")
    }
    
    @Test("A table has header cells and keeps the alignment of its columns")
    func table() throws {
        let body = try body(of: """
        | Name | Count | Total |
        |---|:---:|---:|
        | A | 1 | 10 € |
        """)
        
        #expect(body == "<div class=\"table\"><table>"
            + "<tr><th>Name</th><th style=\"text-align:center\">Count</th><th style=\"text-align:right\">Total</th></tr>"
            + "<tr><td>A</td><td style=\"text-align:center\">1</td><td style=\"text-align:right\">10 €</td></tr>"
            + "</table></div>")
    }
    
    @Test("A code block keeps its lines, names its language like messages do and loses its last newline")
    func codeBlock() throws {
        let body = try body(of: """
        ```json
        {"a": 1}
        {"b": 2}
        ```
        """)
        
        #expect(body == "<div class=\"code\"><div class=\"language\">JSON</div>"
            + "<pre><code>{&quot;a&quot;: 1}\n{&quot;b&quot;: 2}</code></pre></div>")
    }
    
    @Test("HTML written in the Markdown shows as text and never runs")
    func rawHTML() throws {
        let body = try body(of: "Hello <img src=x onerror=alert(1)> <b>world</b>")
        
        #expect(!body.contains("<img"))
        #expect(!body.contains("<b>"))
        #expect(body.contains("&lt;img src=x onerror=alert(1)&gt;"))
    }
    
    @Test("Web links are kept but other schemes lose their link")
    func links() throws {
        let body = try body(of: "[web](https://example.com) [mail](mailto:a@example.com) [script](javascript:alert(1))")
        
        #expect(body == "<p><a href=\"https://example.com\">web</a> <a href=\"mailto:a@example.com\">mail</a> script</p>")
    }
    
    @Test("An image isn't loaded, its description links to it instead")
    func image() throws {
        let body = try body(of: "![A chart](https://example.com/chart.png)")
        
        #expect(body == "<p><a href=\"https://example.com/chart.png\">A chart</a></p>")
    }
    
    @Test("The page forbids scripts and any request")
    func contentSecurityPolicy() throws {
        let html = try #require(MarkdownDocumentRenderer.html(fromMarkdown: "Hello", title: "notes.md"))
        
        #expect(html.contains("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"))
        #expect(html.contains("<title>notes.md</title>"))
    }
    
    @Test("A Markdown file gets a formatted page, any other file doesn't")
    func renderedFile() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        
        let markdownURL = directory.appending(path: "Notes.md")
        try Data("# Hello".utf8).write(to: markdownURL)
        let textURL = directory.appending(path: "Notes.txt")
        try Data("# Hello".utf8).write(to: textURL)
        
        let pageURL = try #require(await MarkdownDocumentRenderer.renderedFile(for: markdownURL))
        #expect(pageURL.lastPathComponent == "Notes.html")
        #expect(try String(contentsOf: pageURL, encoding: .utf8).contains("<h1>Hello</h1>"))
        
        #expect(await MarkdownDocumentRenderer.renderedFile(for: textURL) == nil)
    }
    
    // MARK: - Helpers
    
    private func body(of markdown: String) throws -> String {
        let html = try #require(MarkdownDocumentRenderer.html(fromMarkdown: markdown, title: "Test"))
        let start = try #require(html.range(of: "<article>"))
        let end = try #require(html.range(of: "</article>"))
        return String(html[start.upperBound..<end.lowerBound])
    }
}
