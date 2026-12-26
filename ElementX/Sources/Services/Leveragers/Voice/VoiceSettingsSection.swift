//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import Compound
import SwiftUI

/// Leveragers Voice: the agents' voice, only when the account has agents to call.
struct VoiceSettingsSection: View {
    var feature = VoiceFeature.shared
    var callState = VoiceCallState.shared
    @Bindable var settings = VoiceSettingsStore.shared
    
    var body: some View {
        if feature.isOn, !callState.callableRoomIDs.isEmpty {
            Section {
                ListRow(label: .default(title: LeveragersL10n.voiceSettingsAgentVoice, icon: \.volumeOn),
                        kind: .picker(selection: $settings.voice,
                                      items: SpokenVoice.allCases.map { (title: $0.title, tag: $0) }))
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
