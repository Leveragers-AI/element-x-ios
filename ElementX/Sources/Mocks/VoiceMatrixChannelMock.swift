//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceCore
import Foundation

/// Leveragers Voice: device messages that stay here, for the previews and the tests.
@MainActor final class VoiceMatrixChannelMock: MatrixVoiceChannel {
    private(set) var sentMessages: [(content: String, account: String)] = []
    private(set) var isListenedTo = false
    private var continuation: AsyncStream<MatrixVoiceMessage>.Continuation?
    
    func send(_ content: String, to account: String, refreshingKeys: Bool) async throws {
        sentMessages.append((content, account))
    }
    
    nonisolated func messages() -> AsyncStream<MatrixVoiceMessage> {
        let (stream, continuation) = AsyncStream<MatrixVoiceMessage>.makeStream()
        continuation.onTermination = { _ in
            Task { @MainActor in self.isListenedTo = false }
        }
        Task { @MainActor in
            self.continuation = continuation
            isListenedTo = true
        }
        return stream
    }
    
    func receive(_ content: String, from sender: String) {
        continuation?.yield(MatrixVoiceMessage(sender: sender, content: content))
    }
}
