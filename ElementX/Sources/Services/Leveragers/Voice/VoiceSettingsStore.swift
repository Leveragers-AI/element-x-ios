//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Observation

/// Leveragers Voice: the sign-in state shown in the settings, set by `VoiceService`.
@MainActor @Observable
final class VoiceSettingsStore {
    static let shared = VoiceSettingsStore()
    
    var signOutHandler: (() -> Void)?
    var signInHandler: (() -> Void)?
}
