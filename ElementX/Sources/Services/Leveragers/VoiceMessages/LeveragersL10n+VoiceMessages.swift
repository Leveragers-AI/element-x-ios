//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated extension LeveragersL10n {
    static var voiceMessageUnsentTitle: String {
        L10n.tr("Leveragers", "voice_message_unsent_title")
    }
    
    static func voiceMessageUnsentMessage(roomName: String) -> String {
        L10n.tr("Leveragers", "voice_message_unsent_message", roomName)
    }
    
    static var voiceMessageUnsentOpen: String {
        L10n.tr("Leveragers", "voice_message_unsent_open")
    }
    
    static var voiceMessageUnsentLater: String {
        L10n.tr("Leveragers", "voice_message_unsent_later")
    }
    
    static var voiceMessageRecording: String {
        L10n.tr("Leveragers", "voice_message_recording")
    }
    
    static var voiceMessagePause: String {
        L10n.tr("Leveragers", "voice_message_pause")
    }
    
    static var voiceMessageResume: String {
        L10n.tr("Leveragers", "voice_message_resume")
    }
    
    static var voiceMessageListen: String {
        L10n.tr("Leveragers", "voice_message_listen")
    }
    
    static var voiceMessageStopListening: String {
        L10n.tr("Leveragers", "voice_message_stop_listening")
    }
    
    static var voiceMessageSending: String {
        L10n.tr("Leveragers", "voice_message_sending")
    }
    
    static var voiceMessageNotSent: String {
        L10n.tr("Leveragers", "voice_message_not_sent")
    }
}
