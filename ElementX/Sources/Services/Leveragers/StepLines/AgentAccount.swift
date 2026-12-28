//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: an agent's account is named after its person, `@<person>.<agent>:<server>`.
nonisolated struct AgentAccount: Equatable {
    let person: String
    let name: String
    let server: String
    
    init?(userID: String) {
        guard let match = userID.wholeMatch(of: /@([^:]+)\.([^.:]+):(.+)/) else { return nil }
        (person, name, server) = (String(match.1), String(match.2), String(match.3))
    }
    
    /// Whether it is the main agent of this person; the oldest bear the first part of their name only.
    func isMain(of userID: String) -> Bool {
        name == "main" && (userID == "@\(person):\(server)" || (userID.hasPrefix("@\(person).") && userID.hasSuffix(":\(server)")))
    }
    
    func hasSamePerson(as other: Self) -> Bool {
        person == other.person && server == other.server
    }
    
    /// Whether it only holds messages brought from another app, `@<person>.tg-<number>`: nobody answers with it.
    var holdsOldMessages: Bool {
        name.wholeMatch(of: /tg-[0-9]+/) != nil
    }
}
