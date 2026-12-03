//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

extension AttributedString {
    /// Leveragers: removes the placeholder of a help link ending a sentence, with the spaces before it,
    /// and a full stop after it that would double the sentence's own.
    mutating func removeLinkPlaceholder(_ placeholder: String) {
        let text = String(characters)
        guard let range = text.range(of: placeholder) else { return }
        
        var lowerBound = range.lowerBound
        var upperBound = range.upperBound
        while lowerBound > text.startIndex, text[text.index(before: lowerBound)].isWhitespace {
            lowerBound = text.index(before: lowerBound)
        }
        if upperBound < text.endIndex, text[upperBound] == ".", lowerBound > text.startIndex, text[text.index(before: lowerBound)] == "." {
            upperBound = text.index(after: upperBound)
        }
        
        let start = characters.index(startIndex, offsetBy: text.distance(from: text.startIndex, to: lowerBound))
        let end = characters.index(startIndex, offsetBy: text.distance(from: text.startIndex, to: upperBound))
        removeSubrange(start..<end)
    }
}
