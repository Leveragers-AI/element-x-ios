//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: turns JSON into the body of a formatted page, see `FormattedDocumentRenderer`.
///
/// A list of records shows as a table, anything else as a tree whose first levels are open.
/// Keys keep the order of the file, which `JSONSerialization` would lose.
nonisolated enum JSONDocumentRenderer {
    /// A parsed JSON value, objects keeping the order of their members.
    indirect enum Value: Equatable {
        case object([Member])
        case array([Value])
        case string(String)
        /// The number as written in the file, so that it shows exactly as it was sent.
        case number(String)
        case bool(Bool)
        case null
    }
    
    struct Member: Equatable {
        let key: String
        let value: Value
    }
    
    /// Containers deeper than this start closed in the tree.
    private static let openDepth = 2
    /// The tree stops after this many items in all, its containers saying how many more they hold:
    /// a list of lists would otherwise give a million lines.
    static let maximumTreeItemCount = 5000
    
    /// The HTML showing the given JSON, `nil` when it isn't valid JSON.
    static func body(fromJSON text: String) -> String? {
        guard let value = parse(text) else { return nil }
        if let table = recordsTable(for: value) {
            return table
        }
        var remainingItemCount = maximumTreeItemCount
        return "<ul class=\"tree\">\(treeItem(label: "", value: value, depth: 0, remainingItemCount: &remainingItemCount))</ul>"
    }
    
    /// The value of the given JSON text, `nil` when it isn't valid JSON.
    static func parse(_ text: String) -> Value? {
        var parser = Parser(text)
        return parser.parseDocument()
    }
    
    // MARK: - Private
    
    /// A table with a column per key of the rows shown when the value is a list of objects,
    /// `nil` otherwise or when that makes too many columns.
    private static func recordsTable(for value: Value) -> String? {
        guard case .array(let elements) = value, !elements.isEmpty else { return nil }
        
        var records: [[Member]] = []
        for element in elements {
            guard case .object(let members) = element else { return nil }
            records.append(members)
        }
        let shownRecords = records.prefix(FormattedDocumentRenderer.maximumRowCount)
        
        var columns: [String] = []
        var seenColumns: Set<String> = []
        for member in shownRecords.lazy.flatMap(\.self) where seenColumns.insert(member.key).inserted {
            columns.append(member.key)
            guard columns.count <= FormattedDocumentRenderer.maximumColumnCount else { return nil }
        }
        
        let rows = shownRecords.map { members in
            Dictionary(members.map { ($0.key, $0.value) }) { first, _ in first }
        }
        let numericColumns = Set(columns.filter { column in
            let values = rows.compactMap { $0[column] }
            return !values.isEmpty && values.allSatisfy {
                if case .number = $0 {
                    true
                } else {
                    false
                }
            }
        })
        
        var html = "<div class=\"table\"><table><tr>"
        html += columns.map { "<th\(numericColumns.contains($0) ? " class=\"numeric\"" : "")>\(FormattedDocumentRenderer.escaped($0))</th>" }.joined()
        html += "</tr>"
        for row in rows {
            html += "<tr>" + columns.map { tableCell(for: row[$0], isNumeric: numericColumns.contains($0)) }.joined() + "</tr>"
        }
        html += "</table></div>"
        
        if records.count > FormattedDocumentRenderer.maximumRowCount {
            html += FormattedDocumentRenderer.truncationNote(hiddenRowCount: records.count - FormattedDocumentRenderer.maximumRowCount)
        }
        return html
    }
    
    private static func tableCell(for value: Value?, isNumeric: Bool) -> String {
        let content = switch value {
        case .none: ""
        case .string(let string), .number(let string): FormattedDocumentRenderer.escaped(string)
        case .some(let value): "<code>\(FormattedDocumentRenderer.escaped(compactText(of: value)))</code>"
        }
        return isNumeric ? "<td class=\"numeric\">\(content)</td>" : "<td>\(content)</td>"
    }
    
    /// A list item of the tree, with the given label (HTML) before the value, using up one of the
    /// remaining items, and one per item inside it.
    private static func treeItem(label: String, value: Value, depth: Int, remainingItemCount: inout Int) -> String {
        remainingItemCount -= 1
        switch value {
        case .object(let members):
            var children: [String] = []
            for member in members {
                guard remainingItemCount > 0 else { break }
                children.append(treeItem(label: "<span class=\"key\">\(FormattedDocumentRenderer.escaped(member.key))</span>: ",
                                         value: member.value,
                                         depth: depth + 1,
                                         remainingItemCount: &remainingItemCount))
            }
            return containerItem(label: label, brackets: ("{", "}"), children: children, hiddenCount: members.count - children.count, depth: depth)
        case .array(let elements):
            var children: [String] = []
            for (index, element) in elements.prefix(FormattedDocumentRenderer.maximumRowCount).enumerated() {
                guard remainingItemCount > 0 else { break }
                children.append(treeItem(label: "<span class=\"count\">\(index)</span>: ",
                                         value: element,
                                         depth: depth + 1,
                                         remainingItemCount: &remainingItemCount))
            }
            return containerItem(label: label, brackets: ("[", "]"), children: children, hiddenCount: elements.count - children.count, depth: depth)
        default:
            return "<li>\(label)\(scalarHTML(value))</li>"
        }
    }
    
    private static func containerItem(label: String, brackets: (open: String, close: String), children: [String], hiddenCount: Int, depth: Int) -> String {
        guard !children.isEmpty else { return "<li>\(label)\(brackets.open)\(brackets.close)</li>" }
        
        var html = "<li><details\(depth < openDepth ? " open" : "")>"
        html += "<summary>\(label)<span class=\"count\">\(brackets.open) \(children.count + hiddenCount) \(brackets.close)</span></summary>"
        html += "<ul>" + children.joined()
        if hiddenCount > 0 {
            html += "<li>\(FormattedDocumentRenderer.truncationNote(hiddenRowCount: hiddenCount))</li>"
        }
        return html + "</ul></details></li>"
    }
    
    private static func scalarHTML(_ value: Value) -> String {
        switch value {
        case .string(let string): "<span class=\"string\">\"\(FormattedDocumentRenderer.escaped(string))\"</span>"
        case .number(let number): "<span class=\"number\">\(FormattedDocumentRenderer.escaped(number))</span>"
        case .bool(let bool): "<span class=\"literal\">\(bool)</span>"
        case .null: "<span class=\"literal\">null</span>"
        case .object, .array: FormattedDocumentRenderer.escaped(compactText(of: value))
        }
    }
    
    /// The value written back as JSON on one line, cut short when long, for a table cell.
    private static func compactText(of value: Value, limit: Int = 120) -> String {
        let text = compactJSON(value)
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
    
    private static func compactJSON(_ value: Value) -> String {
        switch value {
        case .object(let members): "{" + members.map { "\(quoted($0.key)):\(compactJSON($0.value))" }.joined(separator: ",") + "}"
        case .array(let elements): "[" + elements.map(compactJSON).joined(separator: ",") + "]"
        case .string(let string): quoted(string)
        case .number(let number): number
        case .bool(let bool): "\(bool)"
        case .null: "null"
        }
    }
    
    private static func quoted(_ string: String) -> String {
        "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    
    /// A JSON parser (RFC 8259) keeping the order of object members.
    private struct Parser {
        /// Deeper nesting is rejected rather than risking the stack.
        private static let maximumDepth = 256
        
        private let scalars: [Unicode.Scalar]
        private var index = 0
        private var depth = 0
        
        init(_ text: String) {
            scalars = Array(text.unicodeScalars)
        }
        
        mutating func parseDocument() -> Value? {
            skipWhitespace()
            guard let value = parseValue() else { return nil }
            skipWhitespace()
            return index == scalars.count ? value : nil
        }
        
        private var current: Unicode.Scalar? {
            index < scalars.count ? scalars[index] : nil
        }
        
        private mutating func parseValue() -> Value? {
            switch current {
            case "{": parseObject()
            case "[": parseArray()
            case "\"": parseString().map(Value.string)
            case "t": parseLiteral("true", value: .bool(true))
            case "f": parseLiteral("false", value: .bool(false))
            case "n": parseLiteral("null", value: .null)
            case .some: parseNumber()
            case .none: nil
            }
        }
        
        private mutating func parseObject() -> Value? {
            guard enterContainer() else { return nil }
            defer { depth -= 1 }
            
            var members: [Member] = []
            skipWhitespace()
            if consume("}") {
                return .object(members)
            }
            
            while true {
                skipWhitespace()
                guard current == "\"", let key = parseString() else { return nil }
                skipWhitespace()
                guard consume(":") else { return nil }
                skipWhitespace()
                guard let value = parseValue() else { return nil }
                members.append(Member(key: key, value: value))
                skipWhitespace()
                if consume("}") {
                    return .object(members)
                }
                guard consume(",") else { return nil }
            }
        }
        
        private mutating func parseArray() -> Value? {
            guard enterContainer() else { return nil }
            defer { depth -= 1 }
            
            var elements: [Value] = []
            skipWhitespace()
            if consume("]") {
                return .array(elements)
            }
            
            while true {
                skipWhitespace()
                guard let value = parseValue() else { return nil }
                elements.append(value)
                skipWhitespace()
                if consume("]") {
                    return .array(elements)
                }
                guard consume(",") else { return nil }
            }
        }
        
        /// Steps into an object or array, `false` when nesting too deep.
        private mutating func enterContainer() -> Bool {
            guard depth < Self.maximumDepth else { return false }
            depth += 1
            index += 1
            return true
        }
        
        private mutating func parseString() -> String? {
            index += 1 // The opening quote.
            var result = String.UnicodeScalarView()
            
            while let scalar = current {
                index += 1
                switch scalar {
                case "\"":
                    return String(result)
                case "\\":
                    guard let escape = current else { return nil }
                    index += 1
                    switch escape {
                    case "\"", "\\", "/": result.append(escape)
                    case "b": result.append("\u{08}")
                    case "f": result.append("\u{0C}")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    case "u":
                        guard let scalar = parseUnicodeEscape() else { return nil }
                        result.append(scalar)
                    default: return nil
                    }
                default:
                    guard scalar.value >= 0x20 else { return nil }
                    result.append(scalar)
                }
            }
            return nil // No closing quote.
        }
        
        /// The character of a `\u` escape, joining a surrogate pair, after its `\u`.
        private mutating func parseUnicodeEscape() -> Unicode.Scalar? {
            guard let unit = parseHexUnit() else { return nil }
            
            if (0xD800...0xDBFF).contains(unit), current == "\\", index + 1 < scalars.count, scalars[index + 1] == "u" {
                let resumeIndex = index
                index += 2
                if let low = parseHexUnit(), (0xDC00...0xDFFF).contains(low) {
                    return Unicode.Scalar(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))
                }
                index = resumeIndex
            }
            // A lone surrogate isn't a character, show it as the replacement character.
            return Unicode.Scalar(unit) ?? "\u{FFFD}"
        }
        
        private mutating func parseHexUnit() -> UInt32? {
            guard index + 4 <= scalars.count,
                  let unit = UInt32(String(String.UnicodeScalarView(scalars[index..<index + 4])), radix: 16) else {
                return nil
            }
            index += 4
            return unit
        }
        
        private mutating func parseNumber() -> Value? {
            let start = index
            while let scalar = current, "+-0123456789.eE".unicodeScalars.contains(scalar) {
                index += 1
            }
            let number = String(String.UnicodeScalarView(scalars[start..<index]))
            return number.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil ? .number(number) : nil
        }
        
        private mutating func parseLiteral(_ literal: String, value: Value) -> Value? {
            let literalScalars = Array(literal.unicodeScalars)
            guard index + literalScalars.count <= scalars.count,
                  Array(scalars[index..<index + literalScalars.count]) == literalScalars else {
                return nil
            }
            index += literalScalars.count
            return value
        }
        
        private mutating func consume(_ scalar: Unicode.Scalar) -> Bool {
            guard current == scalar else { return false }
            index += 1
            return true
        }
        
        private mutating func skipWhitespace() {
            while let scalar = current, [" ", "\t", "\n", "\r"].contains(scalar) {
                index += 1
            }
        }
    }
}
