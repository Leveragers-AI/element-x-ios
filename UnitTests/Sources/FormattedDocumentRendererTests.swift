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
        #expect(html.contains("<meta http-equiv=\"x-dns-prefetch-control\" content=\"off\">"))
        #expect(html.contains("<title>&lt;notes&gt;.md</title>"))
    }
    
    @Test("CSV saved by Excel in Windows-1252 keeps its accents, other formats need UTF-8")
    func windows1252() throws {
        let data = try #require("Prénom;Montant\nHélène;12".data(using: .windowsCP1252))
        #expect(String(data: data, encoding: .utf8) == nil)
        
        #expect(FormattedDocumentRenderer.text(of: data, format: .csv) == "Prénom;Montant\nHélène;12")
        #expect(FormattedDocumentRenderer.text(of: data, format: .tsv) != nil)
        #expect(FormattedDocumentRenderer.text(of: data, format: .markdown) == nil)
        #expect(FormattedDocumentRenderer.text(of: data, format: .json) == nil)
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
        
        let page = try #require(await FormattedDocumentRenderer.renderedFile(for: markdownURL))
        #expect(page.url.lastPathComponent == "Notes.html")
        #expect(try String(contentsOf: page.url, encoding: .utf8).contains("<h1>Hello</h1>"))
        
        #expect(await FormattedDocumentRenderer.renderedFile(for: textURL) == nil)
    }
    
    @Test("The page is deleted once let go of, as it holds the decrypted file as text")
    func renderedFileDeletion() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let markdownURL = directory.appending(path: "Secret.md")
        try Data("# Secret".utf8).write(to: markdownURL)
        
        var page = await FormattedDocumentRenderer.renderedFile(for: markdownURL)
        let pageURL = try #require(page?.url)
        #expect(FileManager.default.fileExists(atPath: pageURL.path()))
        
        page = nil
        #expect(!FileManager.default.fileExists(atPath: pageURL.path()))
        #expect(!FileManager.default.fileExists(atPath: pageURL.deletingLastPathComponent().path()))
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
    
    @Test("The table's columns are the keys of the rows shown, not of rows past the limit")
    func columnsOfShownRows() throws {
        let records = (0..<FormattedDocumentRenderer.maximumRowCount).map { "{\"n\": \($0)}" } + ["{\"hidden\": 1}"]
        let body = try #require(JSONDocumentRenderer.body(fromJSON: "[\(records.joined(separator: ","))]"))
        
        #expect(body.hasPrefix("<div class=\"table\"><table><tr><th class=\"numeric\">n</th></tr>"))
        #expect(!body.contains("hidden"))
    }
    
    @Test("Records with too many keys show as a tree, whose size is capped")
    func tooManyColumns() throws {
        let keys = (0...FormattedDocumentRenderer.maximumColumnCount).map { "\"k\($0)\": 1" }
        let body = try #require(JSONDocumentRenderer.body(fromJSON: "[{\(keys.joined(separator: ","))}, {}]"))
        
        #expect(body.hasPrefix("<ul class=\"tree\">"))
    }
    
    @Test("The tree stops after a set number of items in all, even for lists of lists")
    func treeItemBudget() throws {
        let row = "[" + Array(repeating: "1", count: 1000).joined(separator: ",") + "]"
        let json = "[" + Array(repeating: row, count: 1000).joined(separator: ",") + "]"
        let body = try #require(JSONDocumentRenderer.body(fromJSON: json))
        
        // 5,000 items (the list, 5 rows, 4,994 numbers), plus the notes of the list and of its fifth row.
        #expect(body.components(separatedBy: "<li>").count - 1 == JSONDocumentRenderer.maximumTreeItemCount + 2)
        #expect(body.contains(LeveragersL10n.documentRowsNotShown(995)))
        #expect(body.contains(LeveragersL10n.documentRowsNotShown(6)))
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
    
    @Test("A quote inside a cell is just a character, only one starting the field opens a quoted field")
    func strayQuote() {
        let rows = DelimitedTextDocumentRenderer.rows(fromText: "size,item\n12\" pizza,A\n10,B\n\"\",\"x\"\"y\"", separator: ",")
        
        #expect(rows == [["size", "item"], ["12\" pizza", "A"], ["10", "B"], ["", "x\"y"]])
    }
    
    @Test("Separators inside quoted header fields don't count when guessing the separator")
    func separatorInQuotedHeader() {
        #expect(DelimitedTextDocumentRenderer.likelySeparator(of: "\"Nom, prénom\";\"Montant\"\nA;1") == ";")
        #expect(DelimitedTextDocumentRenderer.likelySeparator(of: "\n\nname;amount\nA;1") == ";")
    }
    
    @Test("Empty cells at the end of a row don't widen the table")
    func trailingSeparators() throws {
        let body = try #require(DelimitedTextDocumentRenderer.body(fromText: "a;b\n1;2" + String(repeating: ";", count: 16384) + "\n3;4", separator: ";"))
        
        #expect(body.components(separatedBy: "<th").count - 1 == 2)
        #expect(body.components(separatedBy: "<td").count - 1 == 4)
    }
    
    @Test("A table wider than the limit isn't formatted, so the file shows as it is")
    func tooManyColumns() {
        let wideRow = (0...FormattedDocumentRenderer.maximumColumnCount).map(String.init).joined(separator: ";")
        let hostile = String(repeating: ";", count: 100_000) + "x\n" + String(repeating: "a\n", count: 1000)
        
        #expect(DelimitedTextDocumentRenderer.body(fromText: "a\n" + wideRow, separator: ";") == nil)
        #expect(DelimitedTextDocumentRenderer.body(fromText: hostile, separator: ";") == nil)
    }
    
    @Test("TSV splits on tabs only")
    func tsv() throws {
        let body = try #require(DelimitedTextDocumentRenderer.body(fromText: "a,b\tc\n1;2\t3", separator: "\t"))
        
        #expect(body == "<div class=\"table\"><table><tr><th>a,b</th><th class=\"numeric\">c</th></tr>"
            + "<tr><td>1;2</td><td class=\"numeric\">3</td></tr>"
            + "</table></div>")
    }
    
    @Test("A cut-short table says how many rows are not shown")
    func truncationNote() throws {
        let text = "n\n" + (0..<(FormattedDocumentRenderer.maximumRowCount + 3)).map(String.init).joined(separator: "\n")
        let body = try #require(DelimitedTextDocumentRenderer.body(fromText: text, separator: ","))
        
        #expect(body.hasSuffix("<p class=\"note\">\(LeveragersL10n.documentRowsNotShown(3))</p>"))
    }
}
