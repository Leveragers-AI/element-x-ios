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
}
