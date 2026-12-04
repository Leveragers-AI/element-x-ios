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
    @Test("Markdown, CSV and TSV files are formatted, going by their extension", arguments: [
        ("Notes.md", FormattedDocumentRenderer.Format.markdown),
        ("README.MARKDOWN", .markdown),
        ("table.csv", .csv),
        ("table.tsv", .tsv)
    ])
    func format(filename: String, format: FormattedDocumentRenderer.Format) {
        #expect(FormattedDocumentRenderer.format(of: URL(filePath: "/tmp/\(filename)")) == format)
    }
    
    @Test("Other files are shown as they are", arguments: ["notes.txt", "data.json", "page.html", "report.pdf", "README"])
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
        let html = try #require(FormattedDocumentRenderer.html(for: "\u{FEFF}a,b\nx,y", format: .csv, title: "table.csv"))
        #expect(html.contains("<th>a</th>"))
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
