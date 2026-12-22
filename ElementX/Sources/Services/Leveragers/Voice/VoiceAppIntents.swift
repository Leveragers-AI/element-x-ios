//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import AppIntents

/// Leveragers Voice: the call card's buttons run in the app. Neither shows in Shortcuts, Spotlight or Siri.
nonisolated struct VoiceAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [AgentVoiceActivityIntents.self]
    }
}
