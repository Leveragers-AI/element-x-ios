//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct VoiceAgentRoom: Codable, Hashable {
    let roomID: String
    let name: String
    let agentName: String?
}

nonisolated enum VoiceAgentRoomsCache {
    static let key = "voice.agentRooms"
    
    static func save(_ rooms: [VoiceAgentRoom], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(rooms) else { return }
        defaults.set(data, forKey: key)
    }
    
    static func load(from defaults: UserDefaults) -> [VoiceAgentRoom] {
        let data = defaults.data(forKey: key) ?? defaults.string(forKey: key).map { Data($0.utf8) }
        guard let data, let rooms = try? JSONDecoder().decode([VoiceAgentRoom].self, from: data) else { return [] }
        return rooms
    }
    
    static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: key)
    }
}
