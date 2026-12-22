//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import Foundation
import Observation

/// Leveragers Voice: what the settings show, the sign-in state (set by `VoiceService`) and the agents' voice.
@MainActor @Observable
final class VoiceSettingsStore {
    static let shared = VoiceSettingsStore(defaults: LeveragersVoice.sharedDefaults)
    
    private static let voiceKey = "voice.spokenVoice"
    
    var signOutHandler: (() -> Void)?
    var signInHandler: (() -> Void)?
    
    /// Used from the next call on.
    var voice: SpokenVoice {
        didSet { defaults.set(voice.rawValue, forKey: Self.voiceKey) }
    }
    
    @ObservationIgnored private let defaults: UserDefaults
    
    init(defaults: UserDefaults) {
        self.defaults = defaults
        voice = defaults.string(forKey: Self.voiceKey).flatMap(SpokenVoice.init) ?? .female
    }
    
    /// Back to the default voice, nothing kept.
    func forgetVoice() {
        voice = .female
        defaults.removeObject(forKey: Self.voiceKey)
    }
}
