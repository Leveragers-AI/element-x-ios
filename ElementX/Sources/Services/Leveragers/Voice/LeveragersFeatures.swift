//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: what is switched on for a person, a state event of one of their Spaces.
nonisolated struct LeveragersFeatures: Equatable {
    static let eventType = "com.leveragers.features"
    
    /// The accounts it is about: the other members of the Space can read it too.
    let userIDs: [String]
    let voice: Bool
    
    /// What reading the event in a Space gave.
    enum Answer: Equatable {
        case marker(LeveragersFeatures)
        case missing
        case failed
    }
    
    /// Whether calls are on for this account; `nil` when it can't be told (no Space yet, or one couldn't be read).
    static func voice(for userID: String, in answers: [Answer]) -> Bool? {
        for case .marker(let features) in answers where features.voice && features.userIDs.contains(userID) {
            return true
        }
        return answers.isEmpty || answers.contains(.failed) ? nil : false
    }
}

nonisolated extension LeveragersFeatures {
    init?(stateJSON: Data) {
        guard let content = try? JSONSerialization.jsonObject(with: stateJSON) as? [String: Any],
              content["v"] as? Int == 1,
              let userIDs = content["users"] as? [String],
              let voice = content["voice"] as? Bool else { return nil }
        self.init(userIDs: userIDs, voice: voice)
    }
}
