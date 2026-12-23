//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing

struct SecureBackupRecoveryKeyScreenViewActionTests {
    private let secureBackupController = SecureBackupControllerMock()
    private let userIndicatorController = UserIndicatorControllerMock()
    private var viewModel: SecureBackupRecoveryKeyScreenViewModel!
    
    @Test("Copying the key enables done")
    mutating func copyKey() {
        setupViewModel(recoveryState: .disabled)
        #expect(!viewModel.context.viewState.doneButtonEnabled)
        
        viewModel.context.send(viewAction: .copyKey)
        
        #expect(viewModel.context.viewState.doneButtonEnabled)
        #expect(userIndicatorController.submitIndicatorDelayCalled)
    }
    
    @Test("Saving the key elsewhere enables done")
    mutating func keySaved() {
        setupViewModel(recoveryState: .disabled)
        #expect(!viewModel.context.viewState.doneButtonEnabled)
        
        viewModel.context.send(viewAction: .keySaved)
        
        #expect(viewModel.context.viewState.doneButtonEnabled)
    }
    
    @Test("Confirming the right key completes the screen")
    mutating func confirmRightKey() async throws {
        setupViewModel(recoveryState: .incomplete)
        secureBackupController.confirmRecoveryKeyReturnValue = .success(())
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .complete }
        viewModel.context.confirmationRecoveryKey = "the key"
        viewModel.context.send(viewAction: .confirmKey)
        try await deferred.fulfill()
        
        #expect(secureBackupController.confirmRecoveryKeyReceivedKey == "the key")
        #expect(viewModel.context.alertInfo == nil)
    }
    
    @Test("Leveragers: a wrong key shows under the field, without an alert, until the key changes")
    mutating func confirmWrongKey() async throws {
        setupViewModel(recoveryState: .incomplete)
        secureBackupController.confirmRecoveryKeyReturnValue = .failure(.failedConfirmingRecoveryKey)
        #expect(viewModel.context.viewState.isBranded)
        #expect(viewModel.context.viewState.keyValidity == .unchecked)
        
        let deferred = deferFulfillment(viewModel.context.observe(\.viewState.keyValidity)) { $0 == .invalid }
        viewModel.context.confirmationRecoveryKey = "not the key"
        viewModel.context.send(viewAction: .confirmKey)
        try await deferred.fulfill()
        #expect(viewModel.context.alertInfo == nil)
        
        viewModel.context.confirmationRecoveryKey = "not the key either"
        viewModel.context.send(viewAction: .checkedKeyChanged)
        #expect(viewModel.context.viewState.keyValidity == .unchecked)
    }
    
    @Test("Cancelling completes the screen")
    mutating func cancel() async throws {
        setupViewModel(recoveryState: .disabled)
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .complete }
        viewModel.context.send(viewAction: .cancel)
        try await deferred.fulfill()
    }
    
    @Test("The confirmation alert can be dismissed without activating the key")
    mutating func confirmKeySaved() {
        setupViewModel(recoveryState: .disabled)
        
        viewModel.context.send(viewAction: .confirmKeySaved)
        
        #expect(viewModel.context.alertInfo?.secondaryButton?.role == .cancel)
        #expect(!secureBackupController.activateRecoveryKeyCalled)
        #expect(!viewModel.context.viewState.isCompleted)
    }
    
    // MARK: - Helpers
    
    private mutating func setupViewModel(recoveryState: SecureBackupRecoveryState) {
        secureBackupController.recoveryState = CurrentValueSubject<SecureBackupRecoveryState, Never>(recoveryState).asCurrentValuePublisher()
        secureBackupController.generateRecoveryKeyReturnValue = "a key"
        
        viewModel = SecureBackupRecoveryKeyScreenViewModel(secureBackupController: secureBackupController,
                                                           userIndicatorController: userIndicatorController,
                                                           isModallyPresented: false)
    }
}
