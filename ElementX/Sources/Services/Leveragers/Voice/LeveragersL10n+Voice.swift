//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated extension LeveragersL10n {
    static var voiceUnavailableDuringCall: String {
        L10n.tr("Leveragers", "voice_unavailable_during_call")
    }
    
    static var voiceCallCardTitle: String {
        L10n.tr("Leveragers", "voice_call_card_title")
    }
    
    static func voiceCallCardDurationSeconds(_ seconds: Int) -> String {
        L10n.tr("Leveragers", "voice_call_card_duration_seconds", seconds)
    }
    
    static func voiceCallCardDurationMinutes(_ minutes: Int) -> String {
        L10n.tr("Leveragers", "voice_call_card_duration_minutes", minutes)
    }
    
    static var voiceCallCardCallAgain: String {
        L10n.tr("Leveragers", "voice_call_card_call_again")
    }
    
    static var voiceSettingsAgentVoice: String {
        L10n.tr("Leveragers", "voice_settings_agent_voice")
    }
    
    static var voiceSettingsAgentVoiceFemale: String {
        L10n.tr("Leveragers", "voice_settings_agent_voice_female")
    }
    
    static var voiceSettingsAgentVoiceMale: String {
        L10n.tr("Leveragers", "voice_settings_agent_voice_male")
    }
    
    static var voiceSettingsAgentVoiceFooter: String {
        L10n.tr("Leveragers", "voice_settings_agent_voice_footer")
    }
    
    static func voiceCallButton(_ agentName: String) -> String {
        L10n.tr("Leveragers", "voice_call_button", agentName)
    }
    
    static var voiceCallButtonShowCall: String {
        L10n.tr("Leveragers", "voice_call_button_show_call")
    }
    
    static func voiceCallButtonBusy(_ agentName: String) -> String {
        L10n.tr("Leveragers", "voice_call_button_busy", agentName)
    }
    
    static var voiceCallButtonOtherCall: String {
        L10n.tr("Leveragers", "voice_call_button_other_call")
    }
}
