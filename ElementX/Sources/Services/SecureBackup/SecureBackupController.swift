//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import MatrixRustSDK
import Synchronization

class SecureBackupController: SecureBackupControllerProtocol {
    private let encryption: Encryption
    /// Leveragers: sends a sealed copy of every new recovery key to the chat server (RecoveryKeyEscrow.swift).
    private let recoveryKeyEscrow: RecoveryKeyEscrow?
    /// Leveragers: tells whether the account's first setup stopped halfway (RecoverySetupCheck.swift).
    private let recoverySetupCheck: RecoverySetupCheck?
    
    private let recoveryStateSubject = CurrentValueSubject<SecureBackupRecoveryState, Never>(.unknown)
    private let keyBackupStateSubject = CurrentValueSubject<SecureBackupKeyBackupState, Never>(.unknown)
    
    // periphery:ignore - retaining purpose
    private var backupStateListenerTaskHandle: TaskHandle?
    // periphery:ignore - required for instance retention in the rust codebase
    private var recoveryStateListenerTaskHandle: TaskHandle?
    
    /// Leveragers: seals and sends the copy of the key that has just become active.
    private var recoveryKeyCopyTask: Task<Void, Never>?
    
    /// A generated recovery key that is only handed to the SDK when it gets activated.
    private var pendingRecoveryKey: SecretStorageKey?
    
    /// Used to dedupe remote backup state requests
    @CancellableTask private var remoteBackupStateTask: Task<Void, Error>?
    
    var recoveryState: CurrentValuePublisher<SecureBackupRecoveryState, Never> {
        recoveryStateSubject.asCurrentValuePublisher()
    }
    
    var keyBackupState: CurrentValuePublisher<SecureBackupKeyBackupState, Never> {
        keyBackupStateSubject.asCurrentValuePublisher()
    }
    
    init(encryption: Encryption, recoveryKeyEscrow: RecoveryKeyEscrow? = nil, recoverySetupCheck: RecoverySetupCheck? = nil) {
        self.encryption = encryption
        self.recoveryKeyEscrow = recoveryKeyEscrow
        self.recoverySetupCheck = recoverySetupCheck
        
        backupStateListenerTaskHandle = encryption.backupStateListener(listener: SDKListener.onMainActor { [weak self] state in
            guard let self else { return }
            
            switch state {
            case .unknown:
                keyBackupStateSubject.send(.unknown)
            case .creating:
                keyBackupStateSubject.send(.enabling)
            case .enabling:
                keyBackupStateSubject.send(.enabling)
            case .resuming:
                keyBackupStateSubject.send(.enabled)
            case .enabled:
                keyBackupStateSubject.send(.enabled)
            case .downloading:
                keyBackupStateSubject.send(.enabled)
            case .disabling:
                keyBackupStateSubject.send(.disabling)
            }
            
            MXLog.info("Key backup state changed to: \(state), setting local state to \(keyBackupStateSubject.value)")
            
            if case .unknown = state {
                updateBackupStateFromRemote()
            }
        })
        
        recoveryStateListenerTaskHandle = encryption.recoveryStateListener(listener: SDKListener.onMainActor { [weak self] state in
            guard let self else { return }
            
            switch state {
            case .unknown:
                recoveryStateSubject.send(.unknown)
            case .enabled:
                recoveryStateSubject.send(.enabled)
            case .disabled:
                recoveryStateSubject.send(.disabled)
            case .incomplete:
                recoveryStateSubject.send(.incomplete)
            }
            
            MXLog.info("Recovery state changed to: \(state), setting local state to \(recoveryStateSubject.value)")
        })
    }
    
    func enable() async -> Result<Void, SecureBackupControllerError> {
        MXLog.info("Enabling secure backup")
        
        do {
            try await encryption.enableBackups()
        } catch {
            MXLog.error("Failed enabling secure backup with error: \(error)")
            
            return .failure(.failedEnablingBackup)
        }
        
        return .success(())
    }
    
    func disable() async -> Result<Void, SecureBackupControllerError> {
        MXLog.info("Disabling secure backup")
        
        do {
            try await encryption.disableRecovery()
        } catch {
            MXLog.error("Failed disabling secure backup with error: \(error)")
            return .failure(.failedDisablingBackup)
        }
        
        return .success(())
    }
    
    func generateRecoveryKey() -> String {
        MXLog.info("Generating recovery key")
        
        let key = SecretStorageKey()
        pendingRecoveryKey = key
        return key.toBase58()
    }
    
    func activateRecoveryKey() async -> Result<Void, SecureBackupControllerError> {
        guard let key = pendingRecoveryKey else {
            MXLog.error("Failed activating recovery key: none has been generated")
            return .failure(.failedActivatingRecoveryKey)
        }
        
        switch await enableRecovery(with: key) {
        case .success:
            pendingRecoveryKey = nil
            return .success(())
        case .failure:
            return .failure(.failedActivatingRecoveryKey)
        }
    }
    
    func generateRecoveryKey(withPassphrase passphrase: String?) async -> Result<String, SecureBackupControllerError> {
        let key = passphrase.map { SecretStorageKey.newFromPassphrase(passphrase: $0) } ?? SecretStorageKey()
        return await enableRecovery(with: key)
    }
    
    func finishRecoverySetup() async -> Result<Void, SecureBackupControllerError> {
        guard let recoverySetupCheck else { return .success(()) }
        
        // The SDK creates a missing backup by itself when it starts. Its requests also refresh the access token.
        await encryption.waitForE2eeInitializationTasks()
        
        do {
            switch try await recoverySetupCheck.status(backupState: encryption.backupState()) {
            case .finished:
                MXLog.info("Leveragers: no recovery setup to finish.")
                return .success(())
            case .unfinished(let emptyBackupVersion):
                MXLog.info("Leveragers: finishing an interrupted recovery setup.")
                if let emptyBackupVersion {
                    try await recoverySetupCheck.deleteEmptyBackup(version: emptyBackupVersion)
                }
            }
        } catch {
            MXLog.warning("Leveragers: couldn't tell whether the recovery setup is finished, asking again at the next opening: \(error)")
            return .failure(.failedFinishingRecoverySetup)
        }
        
        return await generateRecoveryKey(withPassphrase: nil).map { _ in () }
    }
    
    func sendPendingRecoveryKeyCopy() async {
        guard let recoveryKeyEscrow else { return }
        await encryption.waitForE2eeInitializationTasks()
        await recoveryKeyEscrow.sendPendingCopy()
    }
    
    func sendPendingBackup() async -> Bool {
        async let areMessageKeysSaved = uploadMessageKeys()
        
        if let recoveryKeyEscrow, recoveryKeyEscrow.hasPendingCopy {
            // A new attempt now, the current one may be waiting for its next retry.
            await recoveryKeyEscrow.sendPendingCopy(isUrgent: true)
        } else {
            await recoveryKeyCopyTask?.value
        }
        
        // A refused copy is still waiting.
        let isRecoveryKeyCopySent = recoveryKeyEscrow?.hasPendingCopy != true
        return await areMessageKeysSaved && isRecoveryKeyCopySent
    }
    
    func confirmRecoveryKey(_ key: String) async -> Result<Void, SecureBackupControllerError> {
        do {
            MXLog.info("Confirming recovery key")
            try await encryption.recoverAndFixBackup(recoveryKey: key)
            return .success(())
        } catch {
            MXLog.info("Failed confirming recovery key with error: \(error)")
            return .failure(.failedConfirmingRecoveryKey)
        }
    }
    
    func checkRecoveryKey(_ key: String) async -> Result<Void, SecureBackupControllerError> {
        do {
            // The SDK has no way to only verify a key, so this recovers (re-imports) the secrets with it, which is harmless as they're already known.
            try await encryption.recover(recoveryKey: key)
            return .success(())
        } catch {
            MXLog.info("Recovery key check failed with error: \(error)")
            return .failure(.failedConfirmingRecoveryKey)
        }
    }
    
    func waitForKeyBackupUpload(uploadStateSubject: CurrentValueSubject<SecureBackupSteadyState, Never>) async -> Result<Void, SecureBackupControllerError> {
        do {
            MXLog.info("Waiting for backup upload steady state")
            try await encryption.waitForBackupUploadSteadyState(progressListener: SDKListener.onMainActor { state in
                let uploadState: SecureBackupSteadyState = switch state {
                case .waiting: .waiting
                case .uploading(let backedUpCount, let totalCount): .uploading(uploadedKeyCount: Int(backedUpCount), totalKeyCount: Int(totalCount))
                case .error: .error
                case .done: .done
                }
                
                uploadStateSubject.send(uploadState)
            })
            return .success(())
        } catch let error as SteadyStateError {
            MXLog.error("Failed waiting for backup upload steady state with error: \(error)")
            
            switch error {
            case .BackupDisabled:
                MXLog.error("Key backup disabled, continuing logout.")
                return .success(())
            case .Connection, .Lagged:
                MXLog.error("Key backup upload failure: \(error)")
                return .failure(.failedUploadingForBackup)
            }
        } catch {
            MXLog.error("Unknown key backup upload failure")
            return .failure(.failedUploadingForBackup)
        }
    }
    
    // MARK: - Private
    
    /// Leveragers: whether the backup has all the messages' keys. Unlike in ``waitForKeyBackupUpload(uploadStateSubject:)``,
    /// a backup that is off is a "no".
    private func uploadMessageKeys() async -> Bool {
        do {
            try await encryption.waitForBackupUploadSteadyState(progressListener: nil)
            return true
        } catch {
            MXLog.warning("Leveragers: the messages' keys aren't all in the backup: \(error)")
            return false
        }
    }
    
    private func enableRecovery(with key: SecretStorageKey) async -> Result<String, SecureBackupControllerError> {
        let previousState = recoveryState.value
        
        do {
            if previousState == .disabled {
                MXLog.info("Enabling recovery")
            } else {
                MXLog.info("Resetting recovery key")
            }
            
            let keyUploadErrored = Mutex(false)
            // Note: `enableRecovery` also handles the reset case (equivalent to `resetRecoveryKey`).
            // Despite the name, it is the correct call for both initial setup and key rotation.
            let recoveryKey = try await encryption.enableRecovery(waitForBackupsToUpload: false, key: key, progressListener: SDKListener.onMainActor { [weak self] state in
                guard let self else { return }
                
                switch state {
                case .starting, .creatingBackup, .creatingRecoveryKey, .backingUp:
                    recoveryStateSubject.send(.settingUp)
                case .done:
                    recoveryStateSubject.send(.enabled)
                case .roomKeyUploadError:
                    MXLog.error("Failed enabling recovery: room key upload error")
                    keyUploadErrored.withLock { $0 = true }
                }
            })
            
            // Leveragers: here, every key that has just become active is copied, whether it was generated by the silent
            // setup or activated from the recovery key screen.
            if let recoveryKeyEscrow {
                recoveryKeyCopyTask = Task { await recoveryKeyEscrow.escrow(recoveryKey: recoveryKey) }
            }
            
            return keyUploadErrored.withLock { $0 } ? .failure(.failedGeneratingRecoveryKey) : .success(recoveryKey)
        } catch {
            MXLog.error("Failed enabling recovery with error: \(error)")
            
            // The SDK only publishes the changes, and nothing has changed for it.
            if recoveryState.value == .settingUp {
                recoveryStateSubject.send(previousState)
            }
            
            return .failure(.failedGeneratingRecoveryKey)
        }
    }
    
    private func updateBackupStateFromRemote(retry: Bool = true) {
        remoteBackupStateTask = Task { [weak self] in
            guard let self else { return }
            
            do {
                MXLog.info("Checking if backup exists on the server")
                let backupExists = try await self.encryption.backupExistsOnServer()
                
                if Task.isCancelled {
                    return
                }
                
                if !backupExists {
                    keyBackupStateSubject.send(.unknown)
                }
            } catch {
                MXLog.error("Failed retrieving remote backup state with error: \(error)")
                
                if retry {
                    updateBackupStateFromRemote(retry: false)
                }
            }
        }
    }
}
