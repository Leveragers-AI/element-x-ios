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
    
    static var voiceSettingsSignOut: String {
        L10n.tr("Leveragers", "voice_settings_sign_out")
    }
    
    static var voiceSettingsSignIn: String {
        L10n.tr("Leveragers", "voice_settings_sign_in")
    }
    
    static func voiceSignInTitleAgent(_ agentName: String) -> String {
        L10n.tr("Leveragers", "voice_sign_in_title_agent", agentName)
    }
    
    static var voiceSignInTitle: String {
        L10n.tr("Leveragers", "voice_sign_in_title")
    }
    
    static var voiceSignInMessage: String {
        L10n.tr("Leveragers", "voice_sign_in_message")
    }
    
    static func voiceSignInTitleResume(_ agentName: String) -> String {
        L10n.tr("Leveragers", "voice_sign_in_title_resume", agentName)
    }
    
    static var voiceSignInMessageResume: String {
        L10n.tr("Leveragers", "voice_sign_in_message_resume")
    }
    
    static var voiceSignInDone: String {
        L10n.tr("Leveragers", "voice_sign_in_done")
    }
    
    static var voiceSignInHint: String {
        L10n.tr("Leveragers", "voice_sign_in_hint")
    }
    
    static var voiceSignInEmailLabel: String {
        L10n.tr("Leveragers", "voice_sign_in_email_label")
    }
    
    static var voiceSignInEmailPlaceholder: String {
        L10n.tr("Leveragers", "voice_sign_in_email_placeholder")
    }
    
    static func voiceSignInEmailPlaceholderDomain(_ domain: String) -> String {
        L10n.tr("Leveragers", "voice_sign_in_email_placeholder_domain", domain)
    }
    
    static var voiceSignInContinue: String {
        L10n.tr("Leveragers", "voice_sign_in_continue")
    }
    
    static var voiceSignInOtherEmail: String {
        L10n.tr("Leveragers", "voice_sign_in_other_email")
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
}
