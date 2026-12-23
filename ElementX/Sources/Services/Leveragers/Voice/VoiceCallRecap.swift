//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct VoiceCallRecap: Hashable {
    static let contentKey = "com.leveragers.voice_call"
    static let maxDurationSeconds = 86_400
    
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
        durationSeconds < 60
            ? LeveragersL10n.voiceCallCardDurationSeconds(durationSeconds)
            : LeveragersL10n.voiceCallCardDurationMinutes(Int((Double(durationSeconds) / 60).rounded()))
    }
}
