//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import AVFAudio
import Compound
import SwiftUI

/// Leveragers Voice: the agents' voice, only when the account has agents to call.
struct VoiceSettingsSection: View {
    var feature = VoiceFeature.shared
    var callState = VoiceCallState.shared
    @Bindable var settings = VoiceSettingsStore.shared
    
    @State private var microphonePermission = AVAudioApplication.shared.recordPermission
    
    var body: some View {
        if feature.isOn, !callState.callableRoomIDs.isEmpty {
            Section {
                ListRow(label: .default(title: LeveragersL10n.voiceSettingsAgentVoice, icon: \.volumeOn),
                        kind: .picker(selection: $settings.voice,
                                      items: SpokenVoice.allCases.map { (title: $0.title, tag: $0) }))
                
                ListRow(label: .default(title: LeveragersL10n.voiceSettingsMicrophone,
                                        description: microphonePermission == .denied ? LeveragersL10n.voiceSettingsMicrophoneDeniedHint : nil,
                                        icon: \.micOn),
                        details: .icon(microphoneStatus),
                        kind: .button(action: changeMicrophonePermission))
            } header: {
                Text(LeveragersL10n.voiceSettingsTitle)
                    .compoundListSectionHeader()
            } footer: {
                Text(LeveragersL10n.voiceSettingsAgentVoiceFooter)
                    .compoundListSectionFooter()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                microphonePermission = AVAudioApplication.shared.recordPermission
            }
        }
    }
    
    /// Red once refused: no call works without the microphone.
    private var microphoneStatus: some View {
        Text(microphonePermission.title)
            .font(.compound.bodyLG)
            .foregroundStyle(microphonePermission == .denied ? .compound.textCriticalPrimary : .compound.textSecondary)
    }
    
    /// iOS asks only once: afterwards, the permission changes in its Settings.
    private func changeMicrophonePermission() {
        if microphonePermission == .undetermined {
            Task {
                _ = await AVAudioApplication.requestRecordPermission()
                microphonePermission = AVAudioApplication.shared.recordPermission
            }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

private extension AVAudioApplication.recordPermission {
    var title: String {
        switch self {
        case .granted: LeveragersL10n.voiceSettingsMicrophoneAllowed
        case .denied: LeveragersL10n.voiceSettingsMicrophoneDenied
        default: LeveragersL10n.voiceSettingsMicrophoneUndetermined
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
