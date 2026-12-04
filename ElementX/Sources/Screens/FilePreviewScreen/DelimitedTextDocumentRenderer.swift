//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: turns CSV or TSV into the body of a formatted page, see `FormattedDocumentRenderer`:
/// a table headed by the first row, with columns of numbers aligned right.
nonisolated enum DelimitedTextDocumentRenderer {
    /// The separator of a CSV file: a semicolon when the header row has more of them than commas,
    /// as spreadsheets write in languages whose decimal separator is a comma.
    static func likelySeparator(of text: String) -> Character {
        let header = rows(fromText: String(text.prefix(4096)), separator: ",").first?.joined(separator: ",") ?? ""
        return header.count { $0 == ";" } > header.count { $0 == "," } ? ";" : ","
    }
    
    /// The HTML showing the given text as a table, `nil` when it has no rows.
    static func body(fromText text: String, separator: Character) -> String? {
        let rows = rows(fromText: text, separator: separator)
        guard let header = rows.first else { return nil }
        
        let bodyRows = rows.dropFirst().prefix(FormattedDocumentRenderer.maximumRowCount)
        let columnCount = rows.prefix(FormattedDocumentRenderer.maximumRowCount + 1).map(\.count).max() ?? 0
        let numericColumns = Set((0..<columnCount).filter { column in isNumeric(bodyRows.map { $0.indices.contains(column) ? $0[column] : "" }) })
        
        var html = "<div class=\"table\"><table><tr>"
        html += (0..<columnCount).map { column in
            let title = header.indices.contains(column) ? header[column] : ""
            return "<th\(numericColumns.contains(column) ? " class=\"numeric\"" : "")>\(FormattedDocumentRenderer.escaped(title))</th>"
        }.joined()
        html += "</tr>"
        for row in bodyRows {
            html += "<tr>"
            for column in 0..<columnCount {
                let cell = row.indices.contains(column) ? row[column] : ""
                html += numericColumns.contains(column) ? "<td class=\"numeric\">" : "<td>"
                html += FormattedDocumentRenderer.escaped(cell) + "</td>"
            }
            html += "</tr>"
        }
        html += "</table></div>"
        
        let hiddenRowCount = rows.count - 1 - bodyRows.count
        if hiddenRowCount > 0 {
            html += FormattedDocumentRenderer.truncationNote(hiddenRowCount: hiddenRowCount)
        }
        return html
    }
    
    /// The rows of the given text (RFC 4180): fields in double quotes may hold separators, line breaks and doubled quotes.
    /// Empty lines are skipped.
    static func rows(fromText text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isQuoted = false
        var isAfterClosingQuote = false
        
        func endRow() {
            row.append(field)
            if row != [""] {
                rows.append(row)
            }
            row = []
            field = ""
        }
        
        for character in text {
            if isQuoted {
                if character == "\"" {
                    isQuoted = false
                    isAfterClosingQuote = true
                } else {
                    field.append(character)
                }
                continue
            }
            
            switch character {
            case "\"":
                // A quote right after a closing one is a doubled quote, standing for one.
                if isAfterClosingQuote {
                    field.append("\"")
                }
                isQuoted = true
            case separator:
                row.append(field)
                field = ""
            case "\n", "\r\n", "\r":
                endRow()
            default:
                field.append(character)
            }
            isAfterClosingQuote = false
        }
        if !field.isEmpty || !row.isEmpty {
            endRow()
        }
        return rows
    }
    
    // MARK: - Private
    
    /// Whether the cells hold numbers (amounts, percentages…), empty ones aside, with at least one.
    private static func isNumeric(_ cells: [String]) -> Bool {
        let values = cells.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return !values.isEmpty && values.allSatisfy { $0.wholeMatch(of: /[-+]?[0-9][0-9 .,\u{00A0}\u{202F}]*\s?[%€$£]?/) != nil }
    }
}
