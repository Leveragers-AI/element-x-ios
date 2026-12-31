//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// Leveragers: recovery is set up without asking anything, in place of Element's "Set up recovery" banner, when this
/// app has just created the account's encryption identity:
/// - at the first sign-in of an account that had none: the SDK creates the identity itself and signs this device with
///   it, so the device becomes "verified" with recovery off and no other device signed by the identity;
/// - after "Reset identity".
///
/// A setup that was interrupted or refused is finished when the app is opened again, launched or back on screen, by the rule of
/// RecoverySetupCheck.swift: nothing is kept on the phone about it, so the accounts cut short before this existed are finished too.
///
/// `SecureBackupController.generateRecoveryKey` then sends a sealed copy of the new key (RecoveryKeyEscrow.swift).
/// A new device of an account that already had an identity only becomes "verified" through another device (which the
/// check on other devices sees), through the recovery key (recovery is then on) or through "Reset identity" (set up by
/// the reset hook): it is left as in Element X. Nothing happens without a recipient in
/// `AppSettings.leveragersRecoveryKeyRecipient`.
final class SilentRecoverySetup {
    private let securityStates: CurrentValuePublisher<SessionSecurityState, Never>
    private let secureBackupController: SecureBackupControllerProtocol
    /// Whether other devices of the account are signed by its identity (the SDK queries the keys itself).
    private let hasDevicesToVerifyAgainst: @MainActor () async -> Result<Bool, ClientProxyError>
    private let isEnabled: Bool
    /// How long, at most, Element's banner waits for a new sign-in to become "verified" (a broken encryption setup may
    /// never do so). The watch goes on after it.
    private let decisionTimeout: Duration
    
    /// True while a new sign-in is undecided (at most ``decisionTimeout``) and while recovery is being set up:
    /// Element's "Set up recovery" banner waits for it.
    private let isPendingSubject = CurrentValueSubject<Bool, Never>(false)
    var isPending: CurrentValuePublisher<Bool, Never> {
        isPendingSubject.asCurrentValuePublisher()
    }
    
    private enum SignInWatch {
        case off
        /// Waiting for "verified" with a known recovery state.
        case waiting
        /// "Verified" with recovery off: asking the SDK about the account's other devices.
        case checkingOtherDevices
    }
    
    /// Nothing is left to finish, as far as this run of the app knows.
    private var isSettled = false
    private var openingsCancellable: AnyCancellable?
    private var interruptedSetupCancellable: AnyCancellable?
    private var hasWatchedSignIn = false
    private var signInWatch = SignInWatch.off
    private var signInCancellable: AnyCancellable?
    private var decisionTimeoutTask: Task<Void, Never>?
    private var holdsBannerForSignIn = false
    private var runningSetups = 0
    
    init(securityStates: CurrentValuePublisher<SessionSecurityState, Never>,
         secureBackupController: SecureBackupControllerProtocol,
         hasDevicesToVerifyAgainst: @escaping @MainActor () async -> Result<Bool, ClientProxyError>,
         isEnabled: Bool,
         decisionTimeout: Duration = .seconds(120),
         notificationCenter: NotificationCenter = .default) {
        self.securityStates = securityStates
        self.secureBackupController = secureBackupController
        self.hasDevicesToVerifyAgainst = hasDevicesToVerifyAgainst
        self.isEnabled = isEnabled
        self.decisionTimeout = decisionTimeout
        
        guard isEnabled else { return }
        openingsCancellable = notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.finishWhatWasInterrupted() }
    }
    
    /// Watches a new sign-in until this device is "verified" with a known recovery state, then sets up recovery if it
    /// is off and no other device is signed by the account's identity (this sign-in created it). For a session that was already
    /// open, finishes what an earlier run of the app couldn't.
    func startAfterSignIn(isNewLogin: Bool) {
        guard isEnabled, !hasWatchedSignIn else { return }
        guard isNewLogin else {
            finishWhatWasInterrupted()
            return
        }
        
        hasWatchedSignIn = true
        signInWatch = .waiting
        holdsBannerForSignIn = true
        updatePending()
        
        signInCancellable = securityStates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.signInSecurityStateChanged(state)
            }
        
        decisionTimeoutTask = Task { [weak self, decisionTimeout] in
            try? await Task.sleep(for: decisionTimeout)
            guard let self, !Task.isCancelled, signInWatch != .off else { return }
            
            MXLog.warning("Leveragers: this sign-in is still undecided, the recovery banner is no longer held back.")
            holdsBannerForSignIn = false
            updatePending()
        }
    }
    
    /// "Reset identity" has completed: the SDK turned recovery off, set it up again on the new identity.
    func startAfterIdentityReset() {
        guard isEnabled else { return }
        
        MXLog.info("Leveragers: identity reset, setting up recovery silently.")
        setUpRecovery()
    }
    
    /// Before signing out: finishes the setup and sends what is still on the phone, the messages' keys included, within `timeout`.
    /// Whether everything is saved: any doubt is a "no".
    func finishBeforeSignOut(timeout: Duration = .seconds(15)) async -> Bool {
        let work = Task {
            let state = securityStates.value
            if isEnabled, !isSettled, !isSettingUp, state.verificationState == .verified, state.recoveryState == .disabled {
                endSignInWatch()
                runSetup { await self.finishInterruptedSetup() }
            }
            for await _ in isPendingSubject.values where !isSettingUp {
                break
            }
            return await secureBackupController.sendPendingBackup() && isRecoveryReady
        }
        defer { work.cancel() }
        
        do {
            let isSaved = try await ExpiringTaskRunner { await work.value }.run(timeout: timeout)
            MXLog.info("Leveragers: before signing out, everything is saved: \(isSaved).")
            return isSaved
        } catch {
            MXLog.warning("Leveragers: before signing out, not everything was sent in time.")
            return false
        }
    }
    
    /// Element's session security state for the home screen banner, with recovery shown as being set up (no "Set up
    /// recovery" banner) while a silent setup is pending or running.
    func securityStateForBanner(_ securityStates: CurrentValuePublisher<SessionSecurityState, Never>) -> AnyPublisher<SessionSecurityState, Never> {
        securityStates
            .combineLatest(isPendingSubject.removeDuplicates())
            .map { state, isPending in
                guard isPending, state.recoveryState == .disabled else { return state }
                return SessionSecurityState(verificationState: state.verificationState, recoveryState: .settingUp)
            }
            .eraseToAnyPublisher()
    }
    
    // MARK: - Private
    
    private var isSettingUp: Bool {
        signInWatch == .checkingOtherDevices || runningSetups > 0
    }
    
    private var isRecoveryReady: Bool {
        switch securityStates.value.recoveryState {
        case .enabled: true
        // Just set up, or left off as other devices hold the account's identity.
        case .disabled, .settingUp: isSettled
        case .incomplete, .unknown: false
        }
    }
    
    /// Sends the copy still on the phone and, once this device is "verified" with recovery off, finishes the setup.
    private func finishWhatWasInterrupted() {
        Task { await secureBackupController.sendPendingRecoveryKeyCopy() }
        
        guard !isSettled, signInWatch == .off, runningSetups == 0 else { return }
        
        interruptedSetupCancellable = securityStates
            .filter { $0.verificationState == .verified && ![.unknown, .settingUp].contains($0.recoveryState) }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, !isSettled, runningSetups == 0 else { return }
                
                if state.recoveryState == .disabled {
                    runSetup { await self.finishInterruptedSetup() }
                } else {
                    isSettled = true
                }
            }
    }
    
    /// Whether nothing is left to do.
    private func finishInterruptedSetup() async -> Bool {
        switch await hasDevicesToVerifyAgainst() {
        case .success(false):
            guard case .success = await secureBackupController.finishRecoverySetup() else { return false }
            return true
        case .success(true):
            // Nothing tells whether this device holds all the private keys of the identity: a recovery key made without them
            // would open nothing.
            MXLog.info("Leveragers: recovery is off, left alone as other devices are signed by the account's identity.")
            return true
        case .failure(let error):
            MXLog.warning("Leveragers: the other devices couldn't be checked, asking again at the next opening: \(error)")
            return false
        }
    }
    
    private func signInSecurityStateChanged(_ state: SessionSecurityState) {
        // "Not verified" can be transient too: on a new account the SDK knows the identity a moment before this
        // device is signed with it. So only "verified" decides.
        guard signInWatch == .waiting, state.verificationState == .verified, state.recoveryState != .unknown else { return }
        
        guard state.recoveryState == .disabled else {
            MXLog.info("Leveragers: no silent recovery setup for this sign-in, recovery is \(state.recoveryState).")
            isSettled = true
            endSignInWatch()
            updatePending()
            return
        }
        
        signInWatch = .checkingOtherDevices
        
        Task {
            let otherDevices = await hasDevicesToVerifyAgainst()
            // An identity reset may have set recovery up meanwhile.
            guard signInWatch == .checkingOtherDevices else { return }
            
            switch otherDevices {
            case .success(false):
                MXLog.info("Leveragers: this sign-in created the account's identity, setting up recovery silently.")
                setUpRecovery()
            case .success(true):
                MXLog.info("Leveragers: no silent recovery setup for this sign-in, other devices are signed by the account's identity.")
                isSettled = true
                endSignInWatch()
                updatePending()
            case .failure(let error):
                MXLog.error("Leveragers: no silent recovery setup for this sign-in, the other devices couldn't be checked: \(error)")
                endSignInWatch()
                updatePending()
            }
        }
    }
    
    private func endSignInWatch() {
        signInWatch = .off
        signInCancellable = nil
        decisionTimeoutTask?.cancel()
        holdsBannerForSignIn = false
    }
    
    private func updatePending() {
        isPendingSubject.send(holdsBannerForSignIn || runningSetups > 0)
    }
    
    /// Also ends the sign-in watch: a single setup for a reset during the watch.
    private func setUpRecovery() {
        endSignInWatch()
        
        runSetup { [secureBackupController] in
            switch await secureBackupController.generateRecoveryKey(withPassphrase: nil) {
            case .success:
                MXLog.info("Leveragers: recovery set up silently.")
                return true
            case .failure(let error):
                MXLog.error("Leveragers: failed setting up recovery silently, trying again at the next opening: \(error)")
                return false
            }
        }
    }
    
    /// `setup` returns whether nothing is left to do.
    private func runSetup(_ setup: @escaping @MainActor () async -> Bool) {
        runningSetups += 1
        isSettled = false
        updatePending()
        
        Task {
            isSettled = await setup()
            runningSetups -= 1
            updatePending()
        }
    }
}

// MARK: - One per user session

extension SilentRecoverySetup {
    /// At the start of a user session (`OnboardingFlowCoordinator`).
    static func startAfterSignIn(isNewLogin: Bool, userSession: UserSessionProtocol) {
        of(userSession).startAfterSignIn(isNewLogin: isNewLogin)
    }
    
    /// When "Reset identity" has completed (`EncryptionResetFlowCoordinator`).
    static func startAfterIdentityReset(userSession: UserSessionProtocol) {
        of(userSession).startAfterIdentityReset()
    }
    
    /// Before signing out (`UserSessionFlowCoordinator`).
    static func finishBeforeSignOut(userSession: UserSessionProtocol) async -> Bool {
        await of(userSession).finishBeforeSignOut()
    }
    
    /// The session security state for the home screen banner (`HomeScreenViewModel`).
    static func securityStateForBanner(of userSession: UserSessionProtocol) -> AnyPublisher<SessionSecurityState, Never> {
        of(userSession).securityStateForBanner(userSession.sessionSecurityStatePublisher)
    }
    
    private static var associationKey: UInt8 = 0
    
    /// The silent setup of a user session, made on first use and kept with the session object.
    private static func of(_ userSession: UserSessionProtocol) -> SilentRecoverySetup {
        let session = userSession as AnyObject
        if let setup = objc_getAssociatedObject(session, &associationKey) as? SilentRecoverySetup {
            return setup
        }
        
        // The client proxy, not the session: the session keeps the setup.
        let clientProxy = userSession.clientProxy
        let setup = SilentRecoverySetup(securityStates: userSession.sessionSecurityStatePublisher,
                                        secureBackupController: clientProxy.secureBackupController,
                                        hasDevicesToVerifyAgainst: { await clientProxy.hasDevicesToVerifyAgainst() },
                                        isEnabled: !AppSettings.leveragersRecoveryKeyRecipient.isEmpty)
        objc_setAssociatedObject(session, &associationKey, setup, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return setup
    }
}
