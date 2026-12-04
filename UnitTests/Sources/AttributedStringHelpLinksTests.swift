//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct AttributedStringHelpLinksTests {
    @Test("A help link's placeholder goes with the space before it and a doubled full stop", arguments: [
        ("Changes won't affect past messages, only new ones. {link}", "Changes won't affect past messages, only new ones."),
        ("It is required for backup of chats and digital identity. {link}.", "It is required for backup of chats and digital identity."),
        ("Read more {link} here", "Read more here"),
        ("È necessario per il backup delle chat e dell'identità digitale.{link} .", "È necessario per il backup delle chat e dell'identità digitale."),
        ("A sentence without its full stop {link} .", "A sentence without its full stop."),
        ("A sentence without its full stop {link}.", "A sentence without its full stop."),
        ("No placeholder.", "No placeholder.")
    ])
    func removeLinkPlaceholder(text: String, expected: String) {
        var string = AttributedString(text)
        string.removeLinkPlaceholder("{link}")
        #expect(String(string.characters) == expected)
    }
}
