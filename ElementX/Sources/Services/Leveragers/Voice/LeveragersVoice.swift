//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum LeveragersVoice {
    /// The defaults of the app group, shared with the call card's extension.
    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: InfoPlistReader.main.appGroupIdentifier) ?? .standard
    }
}
