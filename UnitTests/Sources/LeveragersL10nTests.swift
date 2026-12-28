//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct LeveragersL10nTests {
    @Test("Every Voice text exists in French and Spanish, with the same placeholders as in English", arguments: ["fr", "es"])
    func voiceTexts(language: String) throws {
        let english = try voiceTable("en")
        let translated = try voiceTable(language)
        #expect(!english.isEmpty)
        #expect(Set(translated.keys) == Set(english.keys))
        for (key, text) in english {
            #expect(placeholders(in: translated[key] ?? "") == placeholders(in: text), "\(language): \(key)")
        }
    }
    
    // MARK: - Helpers
    
    private func voiceTable(_ language: String) throws -> [String: String] {
        let bundle = try #require(Bundle.lprojBundle(for: language))
        let url = try #require(bundle.url(forResource: "Leveragers", withExtension: "strings"))
        let table = try #require(NSDictionary(contentsOf: url) as? [String: String])
        return table.filter { $0.key.hasPrefix("voice_") }
    }
    
    private func placeholders(in text: String) -> [String] {
        text.matches(of: /%\d\$\d*[@d]/).map { String($0.output) }.sorted()
    }
}
