//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct VoiceCallRecap: Hashable {
    static let contentKey = "com.leveragers.voice_call"
    static let maxDurationSeconds = 86400
    
    let durationSeconds: Int
    let callID: String
    
    init(durationSeconds: Int, callID: String) {
        self.durationSeconds = durationSeconds
        self.callID = callID
    }
    
    init?(eventJSON: String?) {
        guard let data = eventJSON?.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = event["content"] as? [String: Any],
              let marker = content[Self.contentKey] as? [String: Any],
              let duration = marker["duration_s"] as? NSNumber,
              CFGetTypeID(duration) != CFBooleanGetTypeID(),
              duration.doubleValue.isFinite, duration.doubleValue >= 0,
              duration.doubleValue <= Double(Self.maxDurationSeconds),
              let callID = marker["call_id"] as? String,
              !callID.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        
        self.init(durationSeconds: Int(duration.doubleValue.rounded()), callID: callID)
    }
    
    var formattedDuration: String {
        let (minutes, seconds) = durationSeconds.quotientAndRemainder(dividingBy: 60)
        return switch (minutes, seconds) {
        case (0, _): LeveragersL10n.voiceCallCardDurationSeconds(seconds)
        case (_, 0): LeveragersL10n.voiceCallCardDurationMinutes(minutes)
        default: LeveragersL10n.voiceCallCardDuration(minutes: minutes, seconds: seconds)
        }
    }
    
    /// The text of the message without its first line ("📞 Voice call with Atlas · 3min04"), which the card's header already says.
    static func summary(of text: AttributedString) -> AttributedString {
        // The scalar: the emoji may come with a variation selector.
        guard text.unicodeScalars.first == "\u{1F4DE}" else { return text }
        guard let lineEnd = text.characters.firstIndex(where: \.isNewline),
              let start = text.characters[lineEnd...].firstIndex(where: { !$0.isWhitespace }) else { return AttributedString() }
        return AttributedString(text[start...])
    }
}
