//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation
import MatrixRustSDK

/// Leveragers: a message sent to this device alone, as the server delivered it.
nonisolated struct StepLineMessage: Sendable {
    let senderID: String
    let contentJSON: String
}

/// Leveragers: the device messages that carry what the agents are doing.
nonisolated protocol StepLineLinkProtocol: Sendable {
    /// What the agents say, addressed to this device. The subscription ends with the stream.
    func messages() -> AsyncStream<StepLineMessage>
    
    /// Tells the agent of a room whether this device looks at it, and the key that seals what it says back.
    func watch(_ isOn: Bool, key: SymmetricKey, roomID: String, agentID: String) async throws
}

final nonisolated class StepLineLink: StepLineLinkProtocol {
    enum LinkError: Error {
        case missingClient
        case notDelivered
    }
    
    // Weak for the reason given in `MediaLoader`: a followed room can outlive the session. Only set by `init`.
    private nonisolated(unsafe) weak var client: ClientProtocol?
    
    init(client: ClientProtocol) {
        self.client = client
    }
    
    func messages() -> AsyncStream<StepLineMessage> {
        AsyncStream { continuation in
            guard let client else {
                continuation.finish()
                return
            }
            let listener = SDKToDeviceListener { message in
                continuation.yield(StepLineMessage(senderID: message.senderId, contentJSON: message.content))
            }
            let handle = client.subscribeToCustomToDeviceMessages(eventTypes: [StepLineContract.lineEventType], listener: listener)
            continuation.onTermination = { _ in handle.cancel() }
        }
    }
    
    /// It holds a key: always encrypted.
    func watch(_ isOn: Bool, key: SymmetricKey, roomID: String, agentID: String) async throws {
        guard let client else { throw LinkError.missingClient }
        let content = try StepLineContract.watchContent(roomID: roomID, deviceID: client.session().deviceId, isOn: isOn, key: key)
        let outcome = try await client.sendEncryptedToDeviceMessage(eventType: StepLineContract.watchEventType,
                                                                    recipients: [agentID: ["*"]],
                                                                    content: content)
        if !outcome.failures.isEmpty {
            throw LinkError.notDelivered
        }
    }
}
