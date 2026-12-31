//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

/// Leveragers: tells whether the account's first setup stopped halfway (app closed, connection lost): the identity exists, but
/// no recovery key was ever made. Same rule as our Element Web build (`isSetupUnfinished` in recoveryKeyRenewal.ts).
///
/// A backup that holds messages and whose key isn't on this device is never replaced. Any doubt (server out of reach, answer
/// that can't be read) is an error: nothing is done, and the next opening asks again.
struct RecoverySetupCheck {
    enum Status: Equatable {
        case finished
        /// `emptyBackupVersion`: a backup that never received anything and whose key was lost, to delete before the setup.
        case unfinished(emptyBackupVersion: String?)
    }
    
    enum CheckError: Error {
        case unexpectedStatus(Int)
        case unreadableAnswer
        /// The SDK is changing the backup at this moment.
        case backupChanging
    }
    
    let requests: HomeserverRequests
    
    /// Asks the server itself, as the SDK's cache may be behind.
    func status(backupState: BackupState) async throws -> Status {
        if let key = try await accountData("m.secret_storage.default_key")["key"] {
            guard let key = key as? String else { throw CheckError.unreadableAnswer }
            if !key.isEmpty {
                return .finished
            }
        }
        
        // Backup or recovery turned off by the person, here or in another app.
        guard try await flag("enabled", of: "m.key_backup") != false,
              try await flag("disabled", of: "m.org.matrix.custom.backup_disabled") != true,
              try await flag("enabled", of: "io.element.recovery") != false else {
            return .finished
        }
        
        switch backupState {
        case .enabled, .resuming, .downloading:
            return .unfinished(emptyBackupVersion: nil)
        case .creating, .enabling, .disabling:
            throw CheckError.backupChanging
        case .unknown:
            return try await statusWithoutBackupKey()
        }
    }
    
    /// Deletes the backup that ``status(backupState:)`` has just found empty.
    func deleteEmptyBackup(version: String) async throws {
        let (status, _) = try await requests.send("DELETE", "/_matrix/client/v3/room_keys/version/\(HomeserverRequests.encode(version))")
        guard status == 200 else { throw CheckError.unexpectedStatus(status) }
        MXLog.info("Leveragers: deleted a key backup that never received anything.")
    }
    
    // MARK: - Private
    
    private func statusWithoutBackupKey() async throws -> Status {
        let (status, data) = try await requests.send("GET", "/_matrix/client/v3/room_keys/version")
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        
        switch status {
        case 200:
            guard let version = answer?["version"] as? String, let count = answer?["count"] as? Int else { throw CheckError.unreadableAnswer }
            guard count == 0 else {
                MXLog.warning("Leveragers: no recovery key, but a key backup with messages that this device can't open: left alone.")
                return .finished
            }
            return .unfinished(emptyBackupVersion: version)
        case 404 where answer?["errcode"] as? String == "M_NOT_FOUND":
            return .unfinished(emptyBackupVersion: nil)
        default:
            throw CheckError.unexpectedStatus(status)
        }
    }
    
    /// The content of an account data event, empty when there is none.
    private func accountData(_ type: String) async throws -> [String: Any] {
        let (status, data) = try await requests.accountData(type)
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        
        switch status {
        case 200:
            guard let answer else { throw CheckError.unreadableAnswer }
            return answer
        case 404 where answer?["errcode"] as? String == "M_NOT_FOUND":
            return [:]
        default:
            throw CheckError.unexpectedStatus(status)
        }
    }
    
    /// `nil` when the event or its field isn't there.
    private func flag(_ name: String, of type: String) async throws -> Bool? {
        guard let value = try await accountData(type)[name] else { return nil }
        guard let flag = value as? Bool else { throw CheckError.unreadableAnswer }
        return flag
    }
}
