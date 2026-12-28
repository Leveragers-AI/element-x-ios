//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the SDK reads what is searched for as a query with its own syntax (tantivy's strict parser): "10:30", "l'offre" or a
/// quote that isn't closed yet fail, and it looks for any of the words rather than all of them.
nonisolated enum SearchQuery {
    /// The characters its syntax gives a meaning to within a word.
    private static let escapedCharacters: Set<Character> = ["^", "`", ":", "{", "}", "\"", "'", "[", "]", "(", ")", "\\", "-"]
    
    /// The messages that hold every word, whatever the characters typed.
    static func sdkQuery(for text: String) -> String {
        text.lowercased() // "AND", "OR", "NOT" and "IN" are operators, and the index ignores the case.
            .split(whereSeparator: \.isWhitespace)
            .compactMap { word in
                // What surrounds a word isn't indexed, and has a meaning too.
                guard let first = word.firstIndex(where: \.isIndexed), let last = word.lastIndex(where: \.isIndexed) else { return nil }
                return "+" + word[first...last].map { escapedCharacters.contains($0) ? "\\\($0)" : String($0) }.joined()
            }
            .joined(separator: " ")
    }
}

private nonisolated extension Character {
    var isIndexed: Bool {
        isLetter || isNumber
    }
}
