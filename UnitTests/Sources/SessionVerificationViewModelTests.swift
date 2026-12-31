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
        setupViewModel(requestDelay: .seconds(10))
        #expect(context.viewState.verificationState == .requestingVerification)
        
        viewModel.stop()
        #expect(context.viewState.verificationState == .cancelling)
        
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        try await cancelled.fulfill()
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        context.send(viewAction: .resendRequest)
        try await requesting.fulfill()
        try await expectStays(.requestingVerification)
        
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
        try await expectStays(.requestingVerification)
        
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: the cancellation of the previous request, also announced by the SDK, doesn't cancel the new one", arguments: [true, false])
    mutating func resendRequestWithAnnouncedCancellation(isAnnouncedBeforeCallReturns: Bool) async throws {
        try await setupUnansweredRequest()
        let (cancellation, endCancellation) = AsyncStream<Void>.makeStream()
        sessionVerificationController.cancelVerificationClosure = {
            for await _ in cancellation { }
            return .success(())
        }
        
        context.send(viewAction: .resendRequest)
        context.send(viewAction: .resendRequest) // A second tap changes nothing.
        if isAnnouncedBeforeCallReturns {
            sessionVerificationController.actions.send(.cancelled)
        }
        try await expectStays(.cancelling)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        endCancellation.finish()
        try await requesting.fulfill()
        
        if !isAnnouncedBeforeCallReturns {
            sessionVerificationController.actions.send(.cancelled)
        }
        try await expectStays(.requestingVerification)
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
        
        // The other device cancels the new request.
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        sessionVerificationController.actions.send(.cancelled)
        try await cancelled.fulfill()
    }
    
    @Test("Leveragers: a request that can't leave says so, and can be sent again")
    mutating func failedRequest() async throws {
        setupViewModel()
        // The request leaves in a task, so after this setup. Without a request, the SDK has nothing to cancel and fails.
        sessionVerificationController.requestDeviceVerificationClosure = nil
        sessionVerificationController.requestDeviceVerificationReturnValue = .failure(.failedRequestingVerification)
        sessionVerificationController.cancelVerificationClosure = nil
        sessionVerificationController.cancelVerificationReturnValue = .failure(.failedCancellingVerification)
        
        let failed = deferFulfillment(context.$viewState) { $0.hasRequestFailed }
        try await failed.fulfill()
        #expect(context.viewState.verificationState == .initial)
        
        sessionVerificationController.requestDeviceVerificationReturnValue = .success(())
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        context.send(viewAction: .resendRequest)
        #expect(context.viewState.isResendingRequest)
        try await requesting.fulfill()
        try await expectStays(.requestingVerification)
        
        #expect(!context.viewState.isResendingRequest)
        #expect(!context.viewState.hasRequestFailed)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: when the previous request can't be cancelled, the screen says so and the request can be sent again")
    mutating func failedCancellationWhenResending() async throws {
        try await setupUnansweredRequest()
        sessionVerificationController.cancelVerificationClosure = nil
        sessionVerificationController.cancelVerificationReturnValue = .failure(.failedCancellingVerification)
        
        let failed = deferFulfillment(context.$viewState) { $0.hasRequestFailed }
        context.send(viewAction: .resendRequest)
        try await failed.fulfill()
        #expect(!context.viewState.isResendingRequest)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
        
        sessionVerificationController.cancelVerificationReturnValue = .success(())
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        context.send(viewAction: .resendRequest)
        try await requesting.fulfill()
        try await expectStays(.requestingVerification)
        
        #expect(!context.viewState.isResendingRequest)
        #expect(!context.viewState.hasRequestFailed)
        #expect(sessionVerificationController.cancelVerificationCallsCount == 2)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: sending again while the first request is still leaving waits for its end, then cancels it")
    mutating func resendRequestStillLeaving() async throws {
        setupViewModel(unansweredRequestDelay: .milliseconds(100))
        // The request leaves in a task, so after this setup.
        let (departure, endDeparture) = AsyncStream<Void>.makeStream()
        sessionVerificationController.requestDeviceVerificationClosure = {
            for await _ in departure { }
            return .success(())
        }
        let unanswered = deferFulfillment(context.$viewState) { $0.isRequestUnanswered }
        try await unanswered.fulfill()
        
        context.send(viewAction: .resendRequest)
        try await expectStays(.cancelling)
        #expect(sessionVerificationController.cancelVerificationCallsCount == 0)
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        endDeparture.finish()
        try await requesting.fulfill()
        try await expectStays(.requestingVerification)
        
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: closing the screen while sending again doesn't send a new request")
    mutating func stopWhenResending() async throws {
        try await setupUnansweredRequest()
        
        context.send(viewAction: .resendRequest)
        viewModel.stop()
        try await expectStays(.cancelling)
        
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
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
    
    @Test("Leveragers: sending again right after declining the symbols waits for the end of the previous request")
    mutating func resendRequestAfterDecliningChallenge() async throws {
        try await setupChallengeReceived()
        // The SDK cancels the request at once, the call returns after telling the other device.
        let (decline, endDecline) = AsyncStream<Void>.makeStream()
        let actions = sessionVerificationController.actions
        sessionVerificationController.declineVerificationClosure = {
            actions.send(.cancelled)
            for await _ in decline { }
            return .success(())
        }
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        context.send(viewAction: .decline)
        try await cancelled.fulfill()
        
        context.send(viewAction: .resendRequest)
        try await expectStays(.cancelling)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 1)
        
        let accepted = deferFulfillment(context.$viewState) { $0.verificationState == .verificationRequestAccepted }
        endDecline.finish()
        try await accepted.fulfill()
        #expect(sessionVerificationController.cancelVerificationCallsCount == 0)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: when the other device goes to sleep before confirming, the screen says so and still ends by itself")
    mutating func unansweredConfirmation() async throws {
        try await setupUnansweredConfirmation()
        #expect(context.viewState.verificationState == .acceptingChallenge(emojis: SessionVerificationControllerProxyMock.emojis))
        
        let verified = deferFulfillment(context.$viewState) { $0.verificationState == .verified && !$0.isConfirmationUnanswered }
        sessionVerificationController.actions.send(.finished)
        try await verified.fulfill()
    }
    
    @Test("Leveragers: sending again while the symbols wait for the other device starts over, even if confirming them fails later")
    mutating func resendRequestAfterUnansweredConfirmation() async throws {
        let (approval, endApproval) = AsyncStream<Void>.makeStream()
        try await setupUnansweredConfirmation {
            for await _ in approval { }
            return .failure(.failedApprovingVerification)
        }
        
        let requesting = deferFulfillment(context.$viewState) { $0.verificationState == .requestingVerification }
        sessionVerificationController.requestDeviceVerificationClosure = { .success(()) }
        context.send(viewAction: .resendRequest)
        try await requesting.fulfill()
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
        #expect(!context.viewState.isConfirmationUnanswered)
        
        endApproval.finish()
        try await expectStays(.requestingVerification)
        #expect(!context.viewState.hasRequestFailed)
        #expect(sessionVerificationController.requestDeviceVerificationCallsCount == 2)
    }
    
    @Test("Leveragers: going back while the symbols wait for the other device cancels the request")
    mutating func stopDuringUnansweredConfirmation() async throws {
        try await setupUnansweredConfirmation()
        
        let cancelled = deferFulfillment(context.$viewState) { $0.verificationState == .cancelled }
        viewModel.stop()
        try await cancelled.fulfill()
        #expect(sessionVerificationController.cancelVerificationCallsCount == 1)
    }
    
    // MARK: - Private
    
    private mutating func setupViewModel(requestDelay: Duration = .milliseconds(500), unansweredRequestDelay: Duration = .seconds(45)) {
        sessionVerificationController = SessionVerificationControllerProxyMock.configureMock(requestDelay: requestDelay)
        viewModel = SessionVerificationScreenViewModel(sessionVerificationControllerProxy: sessionVerificationController,
                                                       flow: .deviceInitiator,
                                                       userSession: UserSessionMock(.init()),
                                                       unansweredRequestDelay: unansweredRequestDelay,
                                                       unansweredConfirmationDelay: .milliseconds(100))
        context = viewModel.context
    }
    
    private mutating func setupUnansweredRequest() async throws {
        setupViewModel(requestDelay: .seconds(10), unansweredRequestDelay: .milliseconds(100))
        let unanswered = deferFulfillment(context.$viewState) { $0.isRequestUnanswered }
        try await unanswered.fulfill()
    }
    
    /// The symbols are confirmed here, and the other device says nothing.
    private mutating func setupUnansweredConfirmation(approval: @escaping () async -> Result<Void, SessionVerificationControllerProxyError> = { .success(()) }) async throws {
        try await setupChallengeReceived()
        sessionVerificationController.approveVerificationClosure = approval
        
        let unanswered = deferFulfillment(context.$viewState) { $0.isConfirmationUnanswered }
        context.send(viewAction: .accept)
        try await unanswered.fulfill()
    }
    
    /// Leaves the time for late events to change the state.
    private func expectStays(_ verificationState: SessionVerificationScreenStateMachine.State, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let changed = deferFailure(context.$viewState, timeout: .milliseconds(200), sourceLocation: sourceLocation) { $0.verificationState != verificationState }
        try await changed.fulfill()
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
