//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the search finds an edited message by its last edit, which isn't an item of the timeline: the message it replaces is.
nonisolated struct EditedEvent: Decodable {
    private struct Content: Decodable {
        struct Relation: Decodable {
            let relationType: String?
            let eventID: String?
            
            enum CodingKeys: String, CodingKey {
                case relationType = "rel_type"
                case eventID = "event_id"
            }
        }
        
        let relation: Relation?
        
        enum CodingKeys: String, CodingKey {
            case relation = "m.relates_to"
        }
    }
    
    private let content: Content
    
    /// The message that an event edits, from the event as the homeserver holds it: the relation isn't encrypted.
    static func eventID(fromJSON data: Data) -> String? {
        guard let relation = try? JSONDecoder().decode(EditedEvent.self, from: data).content.relation, relation.relationType == "m.replace" else { return nil }
        return relation.eventID
    }
}
