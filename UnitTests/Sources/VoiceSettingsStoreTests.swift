//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

final class VoiceSettingsStoreTests {
    private let suiteName = "VoiceSettingsStoreTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    
    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }
    
    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
    
    @Test("The chosen voice is kept for the next launch, until the person is forgotten")
    func chooseVoice() {
        let store = VoiceSettingsStore(defaults: defaults)
        #expect(store.voice == .female)
        
        store.voice = .male
        #expect(VoiceSettingsStore(defaults: defaults).voice == .male)
        
        store.forgetVoice()
        #expect(store.voice == .female)
        #expect(VoiceSettingsStore(defaults: defaults).voice == .female)
    }
}
