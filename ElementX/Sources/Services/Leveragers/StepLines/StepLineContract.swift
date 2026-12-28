//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

/// Leveragers: what the app and our server say to each other so that a room shows, while its agent works, one short sentence
/// about what it is doing. Only device messages: nothing is written in the room. Element Web has the same contract.
nonisolated enum StepLineContract {
    /// This device to every device of the agent, always encrypted.
    static let watchEventType = "com.leveragers.steps.watch"
    /// The agent to this device only; in clear, except `data`.
    static let lineEventType = "com.leveragers.steps.line"
    
    /// A device says again that it looks at this interval, and gets the current sentence again.
    static let renewInterval: Duration = .seconds(30)
    /// Without news for that long, each side forgets the other.
    static let leaseInterval: Duration = .seconds(90)
    
    /// A short job shows nothing in the room list: its answer is already there.
    static let listInterval: Duration = .seconds(3)
    /// After a message of the agent, how long before its dots come back. Our server stops the typing signal a few seconds after
    /// the last message of a job: sooner, the dots would flash below each answer.
    static let backInterval: Duration = .seconds(5)
    /// Our server never types longer: past that, the end of the signal was missed.
    static let typingInterval: Duration = .seconds(600)
    
    /// - Parameter isOn: `false` when this device no longer looks at the room.
    static func watchContent(roomID: String, deviceID: String, isOn: Bool, key: SymmetricKey) throws -> String {
        let content = WatchContent(roomID: roomID,
                                   deviceID: deviceID,
                                   isOn: isOn,
                                   key: key.withUnsafeBytes { Data($0) })
        return try String(decoding: JSONEncoder().encode(content), as: UTF8.self)
    }
    
    private struct WatchContent: Encodable {
        enum CodingKeys: String, CodingKey {
            case version = "v"
            case roomID = "room_id"
            case deviceID = "device_id"
            case isOn = "on"
            case key
        }
        
        let version = 1
        let roomID: String
        let deviceID: String
        let isOn: Bool
        /// In base64.
        let key: Data
    }
}

/// Leveragers: the sentence of the moment, as our server says it.
nonisolated struct StepLineUpdate: Decodable, Equatable {
    /// Only ever grows for a room: a sentence said again keeps its own, a new step has another.
    let n: Int
    /// `nil`: the agent is done, has just written, or has nothing to show yet.
    let text: String?
    /// Whether the agent is working: only in answer to a device that says it looks.
    let working: Bool?
}

nonisolated extension StepLineUpdate {
    private struct Sealed: Decodable {
        enum CodingKeys: String, CodingKey {
            case version = "v"
            case roomID = "room_id"
            case iv, data
        }
        
        let version: Int
        let roomID: String
        let iv: Data
        /// AES-256-GCM of the update in JSON, the tag at the end. Authenticated data: the ID of the room.
        let data: Data
    }
    
    /// `nil` when the message is about another room, or not written for this key.
    init?(contentJSON: String, roomID: String, key: SymmetricKey) {
        let decoder = JSONDecoder()
        guard let sealed = try? decoder.decode(Sealed.self, from: Data(contentJSON.utf8)),
              sealed.version == 1, sealed.roomID == roomID, sealed.iv.count == 12,
              let box = try? AES.GCM.SealedBox(combined: sealed.iv + sealed.data),
              let clear = try? AES.GCM.open(box, using: key, authenticating: Data(roomID.utf8)),
              let update = try? decoder.decode(Self.self, from: clear) else { return nil }
        self = update
    }
}
