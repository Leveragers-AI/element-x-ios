//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// What an `m.room.encryption` event does to its room, which the SDK doesn't tell.
nonisolated enum RoomEncryptionChange {
    /// Encryption is turned on for the first time, which every room of ours does when it is created.
    case turnedOn
    /// Encryption is changed, refused or not supported, or the event can't be read.
    case other
    
    private static let supportedAlgorithm = "m.megolm.v1.aes-sha2"
    
    init(eventJSON: String?) {
        guard let data = eventJSON?.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = event["content"] as? [String: Any],
              content["algorithm"] as? String == Self.supportedAlgorithm else {
            self = .other
            return
        }
        
        let unsigned = event["unsigned"] as? [String: Any]
        let previousContent = unsigned?["prev_content"] as? [String: Any]
        self = previousContent?["algorithm"] == nil ? .turnedOn : .other
    }
}
