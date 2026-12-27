//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceCore
import Foundation
import MatrixRustSDK

/// Leveragers Voice: the device messages of the account's Matrix session, for `MatrixVoiceLink`.
final nonisolated class VoiceMatrixChannel: MatrixVoiceChannel {
    enum ChannelError: Error {
        case missingClient
        case notDelivered
    }
    
    private static let eventType = "com.leveragers.voice"
    
    // Weak for the reason given in `MediaLoader`: a call can outlive the session. Only set by `init`.
    private nonisolated(unsafe) weak var client: ClientProtocol?
    
    init(client: ClientProtocol) {
        self.client = client
    }
    
    func send(_ content: String, to account: String, refreshingKeys: Bool) async throws {
        guard let client else { throw ChannelError.missingClient }
        if refreshingKeys {
            // Without a room in common the SDK knows no device of that account, and would send to none without a failure.
            // Only the request matters: its answer is not used.
            _ = try await client.encryption().userIdentity(userId: account, fallbackToServer: true)
        }
        let outcome = try await client.sendEncryptedToDeviceMessage(eventType: Self.eventType, recipients: [account: ["*"]], content: content)
        guard outcome.failures.isEmpty else {
            MXLog.warning("Leveragers Voice: a message didn't reach \(outcome.failures.values.joined().count) device(s).")
            throw ChannelError.notDelivered
        }
    }
    
    func messages() -> AsyncStream<MatrixVoiceMessage> {
        AsyncStream { continuation in
            guard let client else {
                continuation.finish()
                return
            }
            let listener = SDKToDeviceListener { message in
                continuation.yield(MatrixVoiceMessage(sender: message.senderId, content: message.content))
            }
            let handle = client.subscribeToCustomToDeviceMessages(eventTypes: [Self.eventType], listener: listener)
            continuation.onTermination = { _ in handle.cancel() }
        }
    }
}
