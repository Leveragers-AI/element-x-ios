//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

/// Leveragers: the agents of the rooms without a server, for the previews and the tests.
@MainActor final class StepLineLinkMock: StepLineLinkProtocol {
    struct Request {
        let isOn: Bool
        let key: SymmetricKey
        let roomID: String
        let agentID: String
    }
    
    /// What was told to the agents, in order.
    private(set) var requests: [Request] = []
    /// What they say back.
    let stream = AsyncStream<StepLineMessage>.makeStream()
    
    nonisolated func messages() -> AsyncStream<StepLineMessage> {
        stream.stream
    }
    
    @MainActor func watch(_ isOn: Bool, key: SymmetricKey, roomID: String, agentID: String) async throws {
        requests.append(.init(isOn: isOn, key: key, roomID: roomID, agentID: agentID))
    }
}
