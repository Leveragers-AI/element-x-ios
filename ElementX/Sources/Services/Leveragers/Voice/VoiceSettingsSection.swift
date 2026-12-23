//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers Voice: "Sign in to Voice" or "Sign out of Voice", only while calls are on for the account.
struct VoiceSettingsSection: View {
    var feature = VoiceFeature.shared
    var settings = VoiceSettingsStore.shared
    
    var body: some View {
        if feature.isOn {
            if let signIn = settings.signInHandler {
                Section {
                    ListRow(label: .action(title: LeveragersL10n.voiceSettingsSignIn, icon: \.voiceCallSolid),
                            kind: .button { signIn() })
                }
            } else if let signOut = settings.signOutHandler {
                Section {
                    ListRow(label: .action(title: LeveragersL10n.voiceSettingsSignOut, icon: \.leave, role: .destructive),
                            kind: .button { signOut() })
                }
            }
        }
    }
}
