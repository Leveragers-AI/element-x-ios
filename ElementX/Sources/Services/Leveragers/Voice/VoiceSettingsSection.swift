//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import Compound
import SwiftUI

/// Leveragers Voice: the agents' voice, then signing in or out, only while calls are on for the account.
struct VoiceSettingsSection: View {
    var feature = VoiceFeature.shared
    @Bindable var settings = VoiceSettingsStore.shared
    
    var body: some View {
        if feature.isOn, settings.signInHandler != nil || settings.signOutHandler != nil {
            Section {
                ListRow(label: .default(title: LeveragersL10n.voiceSettingsAgentVoice, icon: \.volumeOn),
                        kind: .picker(selection: $settings.voice,
                                      items: SpokenVoice.allCases.map { (title: $0.title, tag: $0) }))
                
                if let signIn = settings.signInHandler {
                    ListRow(label: .action(title: LeveragersL10n.voiceSettingsSignIn, icon: \.voiceCallSolid),
                            kind: .button { signIn() })
                } else if let signOut = settings.signOutHandler {
                    ListRow(label: .action(title: LeveragersL10n.voiceSettingsSignOut, icon: \.leave, role: .destructive),
                            kind: .button { signOut() })
                }
            } footer: {
                Text(LeveragersL10n.voiceSettingsAgentVoiceFooter)
                    .compoundListSectionFooter()
            }
        }
    }
}

private extension SpokenVoice {
    var title: String {
        switch self {
        case .female: LeveragersL10n.voiceSettingsAgentVoiceFemale
        case .male: LeveragersL10n.voiceSettingsAgentVoiceMale
        }
    }
}
