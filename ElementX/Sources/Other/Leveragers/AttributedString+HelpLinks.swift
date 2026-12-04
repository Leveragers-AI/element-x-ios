//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

extension AttributedString {
    /// Leveragers: removes the placeholder of a help link ending a sentence, with the spaces before it,
    /// and a full stop after it that would double the sentence's own. Some languages put a space before
    /// that full stop (`%1$@ .`): it goes too, or stays right after the text when the sentence has no other.
    mutating func removeLinkPlaceholder(_ placeholder: String) {
        let text = String(characters)
        guard let range = text.range(of: placeholder) else { return }
        
        var lowerBound = range.lowerBound
        var upperBound = range.upperBound
        while lowerBound > text.startIndex, text[text.index(before: lowerBound)].isWhitespace {
            lowerBound = text.index(before: lowerBound)
        }
        var fullStop = upperBound
        while fullStop < text.endIndex, text[fullStop].isWhitespace {
            fullStop = text.index(after: fullStop)
        }
        if fullStop < text.endIndex, text[fullStop] == "." {
            let hasFullStopBefore = lowerBound > text.startIndex && text[text.index(before: lowerBound)] == "."
            upperBound = hasFullStopBefore ? text.index(after: fullStop) : fullStop
        }
        
        let start = characters.index(startIndex, offsetBy: text.distance(from: text.startIndex, to: lowerBound))
        let end = characters.index(startIndex, offsetBy: text.distance(from: text.startIndex, to: upperBound))
        removeSubrange(start..<end)
    }
}
