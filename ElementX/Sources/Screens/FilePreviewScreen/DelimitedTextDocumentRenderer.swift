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
        // Separators inside a quoted field, such as "Name, first name", don't count.
        var semicolonCount = 0
        var commaCount = 0
        var isQuoted = false
        var hasHeaderStarted = false // Empty lines before the header are skipped.
        for character in text.prefix(4096) {
            switch character {
            case "\n", "\r\n", "\r":
                if hasHeaderStarted, !isQuoted {
                    return semicolonCount > commaCount ? ";" : ","
                }
                continue
            case "\"": isQuoted.toggle()
            case ";" where !isQuoted: semicolonCount += 1
            case "," where !isQuoted: commaCount += 1
            default: break
            }
            hasHeaderStarted = true
        }
        return semicolonCount > commaCount ? ";" : ","
    }
    
    /// The HTML showing the given text as a table, `nil` when it has no rows or too many columns.
    static func body(fromText text: String, separator: Character) -> String? {
        let rows = rows(fromText: text, separator: separator)
        guard let header = rows.first else { return nil }
        
        let bodyRows = rows.dropFirst().prefix(FormattedDocumentRenderer.maximumRowCount)
        // Empty cells at the end of a row don't widen the table: spreadsheets often write a row
        // followed by thousands of separators.
        let columnCount = rows.prefix(FormattedDocumentRenderer.maximumRowCount + 1).map { row in
            (row.lastIndex { !$0.isEmpty } ?? -1) + 1
        }.max() ?? 0
        guard columnCount > 0, columnCount <= FormattedDocumentRenderer.maximumColumnCount else { return nil }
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
        /// Whether the field has begun, even with an empty quoted value such as `""`.
        var isFieldStarted = false
        
        func endRow() {
            row.append(field)
            if row != [""] {
                rows.append(row)
            }
            row = []
            field = ""
            isFieldStarted = false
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
            case "\"" where isAfterClosingQuote:
                // A quote right after a closing one is a doubled quote, standing for one.
                field.append("\"")
                isQuoted = true
            case "\"" where !isFieldStarted:
                isQuoted = true
                isFieldStarted = true
            case "\"":
                // Only a quote starting the field opens a quoted field: in `12" pizza` it is just a character.
                field.append(character)
            case separator:
                row.append(field)
                field = ""
                isFieldStarted = false
            case "\n", "\r\n", "\r":
                endRow()
            default:
                field.append(character)
                isFieldStarted = true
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
