//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import SwiftUI
import Testing

@MainActor
struct SilentRecoverySetupTests {
    private let securityStates = CurrentValueSubject<SessionSecurityState, Never>(.init(verificationState: .unknown, recoveryState: .unknown))
    private let secureBackupController = SecureBackupControllerMock(.init(recoveryState: .disabled))
    private let otherDevices = OtherDevicesCheck()
    private let notificationCenter = NotificationCenter()
    
    // MARK: - First sign-in
    
    @Test("A new account becoming \"verified\" with recovery off and no other device: recovery is set up silently")
    func newIdentitySetsUpRecovery() async throws {
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        #expect(setup.isPending.value)
        
        let deferred = deferFulfillment(setup.isPending) { !$0 }
        securityStates.send(.init(verificationState: .verified, recoveryState: .unknown))
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
        
        #expect(otherDevices.calls == 1)
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
    }
    
    @Test("A new account reports \"not verified\" for a moment before \"verified\": recovery is still set up")
    func newAccountTransientUnverifiedThenVerifiedSetsUp() async throws {
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        
        // The identity is known (device_signing/upload) before this device is signed with it (signatures/upload).
        securityStates.send(.init(verificationState: .unverified, recoveryState: .unknown))
        securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await Task.sleep(for: .milliseconds(300))
        
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
        #expect(!setup.isPending.value)
    }
    
    @Test("An account that had an identity, its new device confirmed by another device: left alone")
    func existingAccountConfirmedByOtherDeviceNotSetUp() async throws {
        otherDevices.result = .success(true)
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        
        let deferred = deferFulfillment(setup.isPending) { !$0 }
        securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
        
        #expect(otherDevices.calls == 1)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
    }
    
    @Test("\"Verified\" with recovery already on (confirmed with the recovery key): left alone")
    func verifiedWithRecoveryEnabledNotSetUp() async throws {
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        
        let deferred = deferFulfillment(setup.isPending) { !$0 }
        securityStates.send(.init(verificationState: .unverified, recoveryState: .enabled))
        securityStates.send(.init(verificationState: .verified, recoveryState: .enabled))
        try await deferred.fulfill()
        
        #expect(otherDevices.calls == 0)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
    }
    
    @Test("When the other devices can't be checked: left alone")
    func hasDevicesErrorNotSetUp() async throws {
        otherDevices.result = .failure(.sdkError(ClientProxyMockError.generic))
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        
        let deferred = deferFulfillment(setup.isPending) { !$0 }
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
        
        #expect(otherDevices.calls == 1)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
    }
    
    // MARK: - Interrupted setup
    
    @Test("At launch, once this device is verified with recovery off, an interrupted setup is finished once")
    func launchAfterInterruptedSetup() async throws {
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: false)
        #expect(!setup.isPending.value)
        
        try await waitForConfirmation("The setup is finished") { confirmation in
            secureBackupController.finishRecoverySetupClosure = {
                confirmation()
                return .success(())
            }
            securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
            securityStates.send(.init(verificationState: .verified, recoveryState: .unknown))
            securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        }
        try await waitUntilIdle(setup)
        
        openApp()
        try await deferFailure(setup.isPending, timeout: .milliseconds(200)) { $0 }.fulfill()
        #expect(secureBackupController.finishRecoverySetupCallsCount == 1)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
        #expect(secureBackupController.sendPendingRecoveryKeyCopyCallsCount == 2)
    }
    
    @Test("A setup that can't be finished is tried again at the next opening")
    func failedFinish() async throws {
        secureBackupController.finishRecoverySetupReturnValue = .failure(.failedFinishingRecoverySetup)
        let setup = makeSetup()
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        
        var deferred = deferFulfillment(setup.isPending.dropFirst()) { !$0 }
        setup.startAfterSignIn(isNewLogin: false)
        try await deferred.fulfill()
        #expect(secureBackupController.finishRecoverySetupCallsCount == 1)
        
        deferred = deferFulfillment(setup.isPending.dropFirst()) { !$0 }
        openApp()
        try await deferred.fulfill()
        #expect(secureBackupController.finishRecoverySetupCallsCount == 2)
    }
    
    @Test("A first sign-in whose setup is refused by the server is finished at the next opening")
    func refusedFirstSetup() async throws {
        secureBackupController.generateRecoveryKeyWithPassphraseClosure = { _ in .failure(.failedGeneratingRecoveryKey) }
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        var deferred = deferFulfillment(setup.isPending) { !$0 }
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
        #expect(!secureBackupController.finishRecoverySetupCalled)
        
        deferred = deferFulfillment(setup.isPending.dropFirst()) { !$0 }
        openApp()
        try await deferred.fulfill()
        #expect(secureBackupController.finishRecoverySetupCallsCount == 1)
    }
    
    @Test("At launch, recovery on or another confirmed device: left alone", arguments: [SecureBackupRecoveryState.enabled, .incomplete, .disabled])
    func launchWithNothingToFinish(recoveryState: SecureBackupRecoveryState) async throws {
        otherDevices.result = .success(true)
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: false)
        
        securityStates.send(.init(verificationState: .verified, recoveryState: recoveryState))
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(otherDevices.calls == (recoveryState == .disabled ? 1 : 0))
        #expect(!secureBackupController.finishRecoverySetupCalled)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
    }
    
    // MARK: - Reset identity
    
    @Test("After \"Reset identity\", recovery is set up silently")
    func identityResetSetsUpRecovery() async throws {
        let setup = makeSetup()
        setup.startAfterIdentityReset()
        #expect(setup.isPending.value)
        
        try await deferFulfillment(setup.isPending) { !$0 }.fulfill()
        
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
    }
    
    @Test("A reset while the sign-in watch waits sets recovery up once, and ends the watch")
    func resetDuringSignInWatchSetsUpOnce() async throws {
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
        
        setup.startAfterIdentityReset()
        try await deferFulfillment(setup.isPending) { !$0 }.fulfill()
        
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(otherDevices.calls == 0)
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
        #expect(!setup.isPending.value)
    }
    
    @Test("A reset while the other devices are being checked sets recovery up once")
    func resetDuringOtherDevicesCheckSetsUpOnce() async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        otherDevices.gate = gate
        let setup = makeSetup()
        setup.startAfterSignIn(isNewLogin: true)
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await Task.sleep(for: .milliseconds(200))
        #expect(otherDevices.calls == 1)
        
        setup.startAfterIdentityReset()
        release.yield(())
        try await Task.sleep(for: .milliseconds(200))
        
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
        #expect(!setup.isPending.value)
    }
    
    @Test("Without a recipient in the build, nothing happens, as in Element X")
    func disabledDoesNothing() async throws {
        let setup = makeSetup(isEnabled: false)
        setup.startAfterSignIn(isNewLogin: true)
        setup.startAfterIdentityReset()
        #expect(!setup.isPending.value)
        
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(otherDevices.calls == 0)
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
    }
    
    // MARK: - Banner
    
    @Test("The \"Set up recovery\" banner waits until it is known whether this sign-in created the identity")
    func bannerHeldBackWhilePending() async throws {
        otherDevices.result = .success(true)
        let setup = makeSetup()
        let bannerRecoveryStates = setup.securityStateForBanner(securityStates.asCurrentValuePublisher()).map(\.recoveryState)
        setup.startAfterSignIn(isNewLogin: true)
        
        var deferred = deferFulfillment(bannerRecoveryStates) { $0 == .settingUp }
        securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
        try await deferred.fulfill()
        
        // Confirmed by another device: Element's banner as usual.
        deferred = deferFulfillment(bannerRecoveryStates) { $0 == .disabled }
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await deferred.fulfill()
    }
    
    @Test("Without \"verified\" in time, the banner is released, and the watch goes on")
    func bannerReleasedWhenUndecided() async throws {
        let setup = makeSetup(decisionTimeout: .milliseconds(200))
        let bannerRecoveryStates = setup.securityStateForBanner(securityStates.asCurrentValuePublisher()).map(\.recoveryState)
        setup.startAfterSignIn(isNewLogin: true)
        
        let deferred = deferFulfillment(bannerRecoveryStates) { $0 == .disabled }
        securityStates.send(.init(verificationState: .unverified, recoveryState: .disabled))
        try await deferred.fulfill()
        #expect(!secureBackupController.generateRecoveryKeyWithPassphraseCalled)
        
        // The watch went on: a late "verified" still sets recovery up.
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        try await Task.sleep(for: .milliseconds(200))
        #expect(secureBackupController.generateRecoveryKeyWithPassphraseReceivedInvocations == [nil])
        #expect(!setup.isPending.value)
    }
    
    @Test("Each user session has its own silent setup", .enabled(if: !AppSettings.leveragersRecoveryKeyRecipient.isEmpty))
    func oneSetupPerUserSession() async throws {
        let userSession = UserSessionMock(.init())
        userSession.sessionSecurityStatePublisher = securityStates.asCurrentValuePublisher()
        let otherUserSession = UserSessionMock(.init())
        otherUserSession.sessionSecurityStatePublisher = securityStates.asCurrentValuePublisher()
        
        SilentRecoverySetup.startAfterSignIn(isNewLogin: true, userSession: userSession)
        securityStates.send(.init(verificationState: .unknown, recoveryState: .disabled))
        
        try await deferFulfillment(SilentRecoverySetup.securityStateForBanner(of: userSession).map(\.recoveryState)) { $0 == .settingUp }.fulfill()
        try await deferFulfillment(SilentRecoverySetup.securityStateForBanner(of: otherUserSession).map(\.recoveryState)) { $0 == .disabled }.fulfill()
    }
    
    // MARK: - Signing out
    
    @Test("Signing out first finishes an interrupted setup, then sends what is still on the phone")
    func signOutFinishesSetup() async {
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        var steps = [String]()
        secureBackupController.finishRecoverySetupClosure = {
            try? await Task.sleep(for: .milliseconds(50))
            steps.append("setup")
            return .success(())
        }
        secureBackupController.sendPendingBackupClosure = {
            steps.append("send")
            return true
        }
        
        #expect(await makeSetup().finishBeforeSignOut())
        #expect(steps == ["setup", "send"])
    }
    
    @Test("Signing out with nothing to finish only sends what is still on the phone, a recovery that isn't in order counts as not saved",
          arguments: [(SecureBackupRecoveryState.enabled, true), (.incomplete, false), (.unknown, false)])
    func signOutWithoutSetup(recoveryState: SecureBackupRecoveryState, isSaved: Bool) async {
        securityStates.send(.init(verificationState: .verified, recoveryState: recoveryState))
        #expect(await makeSetup().finishBeforeSignOut() == isSaved)
        
        #expect(!secureBackupController.finishRecoverySetupCalled)
        #expect(secureBackupController.sendPendingBackupCallsCount == 1)
    }
    
    @Test("Signing out: a setup that couldn't be finished counts as not saved")
    func signOutWithFailedSetup() async {
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        secureBackupController.finishRecoverySetupReturnValue = .failure(.failedFinishingRecoverySetup)
        
        #expect(await !makeSetup().finishBeforeSignOut())
    }
    
    @Test("Signing out: recovery left off as other devices hold the identity, only the backup counts", arguments: [true, false])
    func signOutWithOtherDevices(isBackupSaved: Bool) async {
        otherDevices.result = .success(true)
        securityStates.send(.init(verificationState: .verified, recoveryState: .disabled))
        secureBackupController.sendPendingBackupReturnValue = isBackupSaved
        
        #expect(await makeSetup().finishBeforeSignOut() == isBackupSaved)
        #expect(!secureBackupController.finishRecoverySetupCalled)
    }
    
    @Test("Signing out doesn't wait longer than its limit, which counts as not saved")
    func signOutTimeout() async {
        securityStates.send(.init(verificationState: .verified, recoveryState: .enabled))
        secureBackupController.sendPendingBackupClosure = {
            try? await Task.sleep(for: .seconds(60))
            return true
        }
        
        let duration = await ContinuousClock().measure {
            #expect(await !makeSetup().finishBeforeSignOut(timeout: .milliseconds(200)))
        }
        #expect(duration < .seconds(30))
    }
    
    // MARK: - Helpers
    
    private func makeSetup(isEnabled: Bool = true, decisionTimeout: Duration = .seconds(120)) -> SilentRecoverySetup {
        let otherDevices = otherDevices
        return SilentRecoverySetup(securityStates: securityStates.asCurrentValuePublisher(),
                                   secureBackupController: secureBackupController,
                                   hasDevicesToVerifyAgainst: { await otherDevices.check() },
                                   isEnabled: isEnabled,
                                   decisionTimeout: decisionTimeout,
                                   notificationCenter: notificationCenter)
    }
    
    private func openApp() {
        notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
    }
    
    private func waitUntilIdle(_ setup: SilentRecoverySetup) async throws {
        try await deferFulfillment(setup.isPending) { !$0 }.fulfill()
    }
}

/// The SDK's check of the account's other devices signed by its identity: counts the calls, can wait for a gate.
private final class OtherDevicesCheck {
    var result: Result<Bool, ClientProxyError> = .success(false)
    var gate: AsyncStream<Void>?
    private(set) var calls = 0
    
    func check() async -> Result<Bool, ClientProxyError> {
        calls += 1
        if let gate {
            for await _ in gate {
                break
            }
        }
        return result
    }
}
