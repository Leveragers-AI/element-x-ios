//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct FormattedDocumentRendererTests {
    @Test("Markdown, JSON, CSV and TSV files are formatted, going by their extension", arguments: [
        ("Notes.md", FormattedDocumentRenderer.Format.markdown),
        ("README.MARKDOWN", .markdown),
        ("data.json", .json),
        ("table.csv", .csv),
        ("table.tsv", .tsv)
    ])
    func format(filename: String, format: FormattedDocumentRenderer.Format) {
        #expect(FormattedDocumentRenderer.format(of: URL(filePath: "/tmp/\(filename)")) == format)
    }
    
    @Test("Other files are shown as they are", arguments: ["notes.txt", "page.html", "report.pdf", "README"])
    func unformattedFile(filename: String) {
        #expect(FormattedDocumentRenderer.format(of: URL(filePath: "/tmp/\(filename)")) == nil)
    }
    
    @Test("The page forbids scripts and any request")
    func contentSecurityPolicy() throws {
        let html = try #require(FormattedDocumentRenderer.html(for: "Hello", format: .markdown, title: "<notes>.md"))
        
        #expect(html.contains("<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"))
        #expect(html.contains("<title>&lt;notes&gt;.md</title>"))
    }
    
    @Test("A byte order mark at the start of the file is ignored")
    func byteOrderMark() throws {
        let html = try #require(FormattedDocumentRenderer.html(for: "\u{FEFF}{\"a\": 1}", format: .json, title: "data.json"))
        #expect(html.contains("<span class=\"key\">a</span>"))
    }
    
    @Test("Invalid JSON gets no page, so the file shows as it is")
    func invalidJSON() {
        #expect(FormattedDocumentRenderer.html(for: "[1, 2", format: .json, title: "data.json") == nil)
    }
    
    @Test("A formatted file gets a page, any other file doesn't")
    func renderedFile() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        
        let markdownURL = directory.appending(path: "Notes.md")
        try Data("# Hello".utf8).write(to: markdownURL)
        let textURL = directory.appending(path: "Notes.txt")
        try Data("# Hello".utf8).write(to: textURL)
        
        let pageURL = try #require(await FormattedDocumentRenderer.renderedFile(for: markdownURL))
        #expect(pageURL.lastPathComponent == "Notes.html")
        #expect(try String(contentsOf: pageURL, encoding: .utf8).contains("<h1>Hello</h1>"))
        
        #expect(await FormattedDocumentRenderer.renderedFile(for: textURL) == nil)
    }
}

struct JSONDocumentRendererTests {
    @Test("Objects keep the order of their keys and strings their escapes")
    func parse() throws {
        let value = try #require(JSONDocumentRenderer.parse(#"{"z": 1, "a": [true, null, -2.5e3], "s": "\"é😀\n"}"#))
        
        #expect(value == .object([.init(key: "z", value: .number("1")),
                                  .init(key: "a", value: .array([.bool(true), .null, .number("-2.5e3")])),
                                  .init(key: "s", value: .string("\"é😀\n"))]))
    }
    
    @Test("Invalid JSON is rejected", arguments: ["", "{", "[1,]", "{\"a\" 1}", "01", "tru", "\"a", "[1] 2", "{'a': 1}"])
    func invalid(text: String) {
        #expect(JSONDocumentRenderer.parse(text) == nil)
    }
    
    @Test("Nesting too deep is rejected rather than overflowing the stack")
    func deepNesting() {
        #expect(JSONDocumentRenderer.parse(String(repeating: "[", count: 10000) + String(repeating: "]", count: 10000)) == nil)
    }
    
    @Test("A list of records shows as a table with a column per key")
    func records() throws {
        let body = try #require(JSONDocumentRenderer.body(fromJSON: #"[{"name": "A", "age": 30}, {"name": "<B>", "city": {"zip": "75"}}]"#))
        
        #expect(body == "<div class=\"table\"><table><tr><th>name</th><th class=\"numeric\">age</th><th>city</th></tr>"
            + "<tr><td>A</td><td class=\"numeric\">30</td><td></td></tr>"
            + "<tr><td>&lt;B&gt;</td><td class=\"numeric\"></td><td><code>{&quot;zip&quot;:&quot;75&quot;}</code></td></tr>"
            + "</table></div>")
    }
    
    @Test("Any other value shows as a tree, its first levels open")
    func tree() throws {
        let body = try #require(JSONDocumentRenderer.body(fromJSON: #"{"a": {"b": {"c": "<x>"}}, "list": []}"#))
        
        #expect(body == "<ul class=\"tree\"><li><details open><summary><span class=\"count\">{ 2 }</span></summary><ul>"
            + "<li><details open><summary><span class=\"key\">a</span>: <span class=\"count\">{ 1 }</span></summary><ul>"
            + "<li><details><summary><span class=\"key\">b</span>: <span class=\"count\">{ 1 }</span></summary><ul>"
            + "<li><span class=\"key\">c</span>: <span class=\"string\">\"&lt;x&gt;\"</span></li>"
            + "</ul></details></li></ul></details></li>"
            + "<li><span class=\"key\">list</span>: []</li>"
            + "</ul></details></li></ul>")
    }
    
    @Test("A long list stops after its first rows, saying how many more there are")
    func truncation() throws {
        let records = (0..<(FormattedDocumentRenderer.maximumRowCount + 5)).map { "{\"n\": \($0)}" }
        let body = try #require(JSONDocumentRenderer.body(fromJSON: "[\(records.joined(separator: ","))]"))
        
        #expect(body.components(separatedBy: "<tr>").count - 2 == FormattedDocumentRenderer.maximumRowCount)
        #expect(body.hasSuffix("<p class=\"note\">\(LeveragersL10n.documentRowsNotShown(5))</p>"))
    }
}

struct DelimitedTextDocumentRendererTests {
    @Test("Quoted fields keep their separators, line breaks and doubled quotes, empty lines are skipped")
    func rows() {
        let rows = DelimitedTextDocumentRenderer.rows(fromText: "a,b\r\n\"x, y\",\"say \"\"hi\"\"\nthere\"\n\nlast,", separator: ",")
        
        #expect(rows == [["a", "b"], ["x, y", "say \"hi\"\nthere"], ["last", ""]])
    }
    
    @Test("A CSV file uses semicolons when its header has more of them than commas")
    func separator() {
        #expect(DelimitedTextDocumentRenderer.likelySeparator(of: "name;amount;note\nA;1,5;x") == ";")
        #expect(DelimitedTextDocumentRenderer.likelySeparator(of: "name,amount\nA,1") == ",")
    }
    
    @Test("The first row heads the table, columns of numbers align right and short rows are padded")
    func table() throws {
        let body = try #require(DelimitedTextDocumentRenderer.body(fromText: "name;amount;rate\n<A>;1 200,50;12 %\nB;-3", separator: ";"))
        
        #expect(body == "<div class=\"table\"><table><tr><th>name</th><th class=\"numeric\">amount</th><th class=\"numeric\">rate</th></tr>"
            + "<tr><td>&lt;A&gt;</td><td class=\"numeric\">1 200,50</td><td class=\"numeric\">12 %</td></tr>"
            + "<tr><td>B</td><td class=\"numeric\">-3</td><td class=\"numeric\"></td></tr>"
            + "</table></div>")
    }
    
    @Test("An empty file has no table")
    func empty() {
        #expect(DelimitedTextDocumentRenderer.body(fromText: "\n\n", separator: ",") == nil)
    }
}
