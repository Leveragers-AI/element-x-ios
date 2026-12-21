//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct SessionVerificationViewModelTests {
    var viewModel: SessionVerificationScreenViewModelProtocol!
    var context: SessionVerificationViewModelType.Context!
    var sessionVerificationController: SessionVerificationControllerProxyMock!
    
    @Test("Leveragers: the request goes to the other device as soon as the screen opens")
    mutating func requestVerification() async throws {
        setupViewModel()
        #expect(context.viewState.verificationState == .requestingVerification)
        
        let deferred = deferFulfillment(context.$viewState) { $0.verificationState == .verificationRequestAccepted }
        try await deferred.fulfill()
        
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
    }
    
    @Test("Leveragers: after a cancellation, retrying sends a new request")
    mutating func verificationCancellation() async throws {
        setupViewModel()
        #expect(context.viewState.verificationState == .requestingVerification)
        
        viewModel.stop()
        #expect(context.viewState.verificationState == .cancelling)
        
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        try await cancelled.fulfill()
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        context.send(viewAction: .restart)
        try await requesting.fulfill()
        
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: the screen says so when the other device leaves the request unanswered")
    mutating func unansweredRequest() async throws {
        setupViewModel(requestDelay: .seconds(10), unansweredRequestDelay: .milliseconds(100))
        #expect(!context.viewState.isRequestUnanswered)
        
        let deferred = deferFulfillment(context.$viewState) { $0.isRequestUnanswered }
        try await deferred.fulfill()
        
        #expect(context.viewState.verificationState == .requestingVerification)
    }
    
    @Test("Leveragers: sending the request again cancels the unanswered one first, staying on the waiting screen")
    mutating func resendRequest() async throws {
        setupViewModel(requestDelay: .seconds(10), unansweredRequestDelay: .milliseconds(100))
        let unanswered = deferFulfillment(context.$viewState) { $0.isRequestUnanswered }
        try await unanswered.fulfill()
        
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        context.send(viewAction: .resendRequest)
        #expect(context.viewState.isResendingRequest)
        try await cancelled.fulfill()
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification && !$0.isRequestUnanswered }
        try await requesting.fulfill()
        #expect(!context.viewState.isResendingRequest)
        
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("The symbols to compare are shown once the other device sends them")
    mutating func receiveChallenge() async throws {
        try await setupChallengeReceived()
    }
    
    @Test("Accepting the symbols verifies the device")
    mutating func acceptChallenge() async throws {
        try await setupChallengeReceived()
        
        let deferred = deferFulfillment(sessionVerificationController.actions
            .delay(for: .seconds(0.1), scheduler: DispatchQueue.main)) { callback in
                if case .finished = callback {
                    return true
                }
                return false
            }
        
        context.send(viewAction: .accept)
        
        try await deferred.fulfill()
        
        #expect(context.viewState.verificationState == .verified)
        #expect(sessionVerificationController.approveVerificationCallsCount == 1)
    }
    
    @Test("Declining the symbols cancels the verification")
    mutating func declineChallenge() async throws {
        try await setupChallengeReceived()
        
        let deferred = deferFulfillment(sessionVerificationController.actions
            .delay(for: .seconds(0.1), scheduler: DispatchQueue.main)) { callback in
                if case .cancelled = callback {
                    return true
                }
                return false
            }
        
        context.send(viewAction: .decline)
        
        try await deferred.fulfill()
        
        #expect(context.viewState.verificationState == .cancelled)
        #expect(sessionVerificationController.declineVerificationCallsCount == 1)
    }
    
    // MARK: - Private
    
    private mutating func setupViewModel(requestDelay: Duration = .milliseconds(500), unansweredRequestDelay: Duration = .seconds(45)) {
        sessionVerificationController = SessionVerificationControllerProxyMock.configureMock(requestDelay: requestDelay)
        viewModel = SessionVerificationScreenViewModel(sessionVerificationControllerProxy: sessionVerificationController,
                                                       flow: .deviceInitiator,
                                                       userSession: UserSessionMock(.init()),
                                                       unansweredRequestDelay: unansweredRequestDelay)
        context = viewModel.context
    }
    
    private mutating func setupChallengeReceived() async throws {
        setupViewModel()
        let actionsPublisher = sessionVerificationController.actions.delay(for: .seconds(0.1), scheduler: DispatchQueue.main)
        
        let deferred = deferFulfillment(actionsPublisher,
                                        keyPath: \.self,
                                        transitionValues: [.acceptedVerificationRequest,
                                                           .startedSasVerification,
                                                           .receivedVerificationData(SessionVerificationControllerProxyMock.emojis)])
        try await deferred.fulfill()
        
        #expect(context.viewState.verificationState == .showingChallenge(emojis: SessionVerificationControllerProxyMock.emojis))
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
        #expect(sessionVerificationController.startSasVerificationCallsCount == 1)
    }
}
