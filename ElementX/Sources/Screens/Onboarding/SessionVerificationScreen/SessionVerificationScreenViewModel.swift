//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

typealias SessionVerificationViewModelType = StateStoreViewModel<SessionVerificationScreenViewState, SessionVerificationScreenViewAction>

class SessionVerificationScreenViewModel: SessionVerificationViewModelType, SessionVerificationScreenViewModelProtocol {
    private let sessionVerificationControllerProxy: SessionVerificationControllerProxyProtocol
    private let flow: SessionVerificationScreenFlow
    
    private var stateMachine: SessionVerificationScreenStateMachine
    
    private var actionsSubject: PassthroughSubject<SessionVerificationScreenViewModelAction, Never> = .init()
    
    /// Leveragers: how long the request waits for the other device before the screen offers to send it again.
    private let unansweredRequestDelay: Duration
    private var unansweredRequestTask: Task<Void, Never>?
    /// Leveragers: how long the symbols confirmed here wait for the other device before the screen says so.
    private let unansweredConfirmationDelay: Duration
    private var unansweredConfirmationTask: Task<Void, Never>?
    
    /// Leveragers: the call sending or declining the current request, a new request waits for its end.
    private var requestCall: Task<Void, Never>?
    /// Leveragers: whether a request was sent and the SDK hasn't announced its cancellation.
    private var isRequestActive = false
    /// Leveragers: whether the SDK still has to announce the cancellation of the request before the current one.
    private var ignoresNextCancellation = false
    
    var actions: AnyPublisher<SessionVerificationScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(sessionVerificationControllerProxy: SessionVerificationControllerProxyProtocol,
         flow: SessionVerificationScreenFlow,
         userSession: UserSessionProtocol,
         verificationState: SessionVerificationScreenStateMachine.State = .initial,
         unansweredRequestDelay: Duration = .seconds(45),
         unansweredConfirmationDelay: Duration = .seconds(15)) {
        self.sessionVerificationControllerProxy = sessionVerificationControllerProxy
        self.flow = flow
        self.unansweredRequestDelay = unansweredRequestDelay
        self.unansweredConfirmationDelay = unansweredConfirmationDelay
        
        stateMachine = SessionVerificationScreenStateMachine(state: verificationState)
        
        super.init(initialViewState: .init(flow: flow,
                                           learnMoreURL: userSession.userSettings.app.encryptionURL,
                                           ownProfile: userSession.clientProxy.userProfilePublisher.value,
                                           verificationState: verificationState),
                   mediaProvider: userSession.mediaProvider)
        
        setupStateMachine()
        
        // Leveragers: as on Element Web, choosing the other device sends the request, no extra tap needed.
        if state.isBranded, verificationState == .initial {
            stateMachine.processEvent(.requestVerification)
        }
        
        sessionVerificationControllerProxy.actions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] callback in
                guard let self else { return }
                
                switch callback {
                case .receivedVerificationRequest:
                    break // Incoming verification requests are handled on the higher levels
                case .acceptedVerificationRequest:
                    self.stateMachine.processEvent(.didAcceptVerificationRequest)
                case .startedSasVerification:
                    self.stateMachine.processEvent(.didStartSasVerification)
                case .receivedVerificationData(let emojis):
                    guard self.stateMachine.state == .sasVerificationStarted else {
                        MXLog.warning("Callbacks: Ignoring receivedVerificationData due to invalid state.")
                        return
                    }
                    
                    self.stateMachine.processEvent(.didReceiveChallenge(emojis: emojis))
                case .finished:
                    self.stateMachine.processEvent(.didAcceptChallenge)
                case .cancelled:
                    self.didCancelRequest()
                case .failed:
                    self.stateMachine.processEvent(.didFail)
                }
            }
            .store(in: &cancellables)
        
        userSession.clientProxy.userProfilePublisher
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.ownProfile, on: self)
            .store(in: &cancellables)
        
        switch flow {
        case .deviceResponder(let details), .userResponder(let details):
            Task {
                await self.sessionVerificationControllerProxy.acknowledgeVerificationRequest(details: details)
            }
        default:
            break
        }
    }
    
    override func process(viewAction: SessionVerificationScreenViewAction) {
        switch viewAction {
        case .acceptVerificationRequest:
            stateMachine.processEvent(.acceptVerificationRequest)
        case .ignoreVerificationRequest:
            actionsSubject.send(.finished)
        case .requestVerification:
            stateMachine.processEvent(.requestVerification)
        case .restart:
            stateMachine.processEvent(.restart)
        case .accept:
            stateMachine.processEvent(.acceptChallenge)
        case .decline:
            stateMachine.processEvent(.declineChallenge)
        case .cancel:
            stateMachine.processEvent(.cancel)
            actionsSubject.send(.finished)
        case .done:
            actionsSubject.send(.finished)
        case .resendRequest:
            resendRequest()
        }
    }
    
    func stop() {
        // Leveragers: the previous request is already being cancelled, the new one mustn't leave.
        guard !state.isResendingRequest else {
            state.isResendingRequest = false
            return
        }
        
        switch stateMachine.state {
        case .initial, .verified, .cancelled: // non-cancellable states
            return
        default:
            stateMachine.processEvent(.cancel)
        }
    }
    
    // MARK: - Private
    
    private func setupStateMachine() {
        stateMachine.addTransitionHandler { [weak self] context in
            guard let self else { return }
            
            state.verificationState = context.toState
            if state.isBranded {
                watchForUnansweredRequest()
                watchForUnansweredConfirmation()
            }
            
            switch (context.fromState, context.event, context.toState) {
            case (.initial, .acceptVerificationRequest, .acceptingVerificationRequest):
                acceptVerificationRequest()
            case (.initial, .requestVerification, .requestingVerification):
                isRequestActive = true
                requestCall = Task {
                    switch await self.requestVerification() {
                    case .success:
                        // Need to wait for the callback from the remote
                        break
                    case .failure:
                        self.isRequestActive = false
                        self.stateMachine.processEvent(.didFail)
                    }
                }
            case (.requestingVerification, .didFail, .initial) where state.isBranded:
                state.hasRequestFailed = true
            case (.acceptingVerificationRequest, .didAcceptVerificationRequest, .verificationRequestAccepted),
                 (.requestingVerification, .didAcceptVerificationRequest, .verificationRequestAccepted):
                ignoresNextCancellation = false
                // Either side may start the SAS verification, the SDK resolves the conflict if both do.
                startSasVerification()
            case (.showingChallenge, .acceptChallenge, .acceptingChallenge):
                acceptChallenge()
            case (.showingChallenge, .declineChallenge, .decliningChallenge):
                declineChallenge()
            case (_, .cancel, .cancelling) where !state.isResendingRequest:
                cancelVerification()
            case (_, _, .verified):
                actionsSubject.send(.finished)
            case (.initial, _, .cancelled):
                switch flow {
                case .deviceResponder, .userResponder:
                    actionsSubject.send(.finished)
                default:
                    break
                }
            default:
                break
            }
        }
        
        stateMachine.addErrorHandler { context in
            MXLog.error("Failed transition with context: \(context)")
        }
    }
    
    /// Leveragers: says so once the other device leaves the request unanswered for a while.
    private func watchForUnansweredRequest() {
        if state.verificationState == .requestingVerification {
            state.isResendingRequest = false
            state.hasRequestFailed = false
        }
        guard state.verificationState == .requestingVerification else {
            unansweredRequestTask?.cancel()
            unansweredRequestTask = nil
            state.isRequestUnanswered = false
            return
        }
        guard unansweredRequestTask == nil else { return }
        
        unansweredRequestTask = Task { [weak self] in
            guard let delay = self?.unansweredRequestDelay else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, state.verificationState == .requestingVerification else { return }
            state.isRequestUnanswered = true
        }
    }
    
    /// Leveragers: says so once the other device leaves the confirmed symbols unanswered for a while. The wait goes on.
    private func watchForUnansweredConfirmation() {
        guard case .acceptingChallenge = state.verificationState else {
            unansweredConfirmationTask?.cancel()
            unansweredConfirmationTask = nil
            state.isConfirmationUnanswered = false
            return
        }
        guard unansweredConfirmationTask == nil else { return }
        
        unansweredConfirmationTask = Task { [weak self] in
            guard let delay = self?.unansweredConfirmationDelay else { return }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.state.isConfirmationUnanswered = true
        }
    }
    
    /// Leveragers: sends a new request once the previous one is over, the screen staying on the waiting content.
    private func resendRequest() {
        guard !state.isResendingRequest else { return }
        state.isResendingRequest = true
        
        // Already over: cancelled by the other device, or the symbols were different.
        let isCancelled = state.verificationState == .cancelled && !state.hasRequestFailed
        stateMachine.processEvent(.cancel)
        
        Task {
            // The SDK can't cancel a request that hasn't left yet, and the result of a call about the previous
            // request mustn't be taken for the new one's.
            await requestCall?.value
            
            if !isCancelled {
                let wasRequestActive = isRequestActive
                let result = await sessionVerificationControllerProxy.cancelVerification()
                
                // Without an active request the call may only fail because there is nothing to cancel.
                if case .failure = result, wasRequestActive {
                    state.hasRequestFailed = true
                    state.isResendingRequest = false
                    stateMachine.processEvent(.didCancel)
                    return
                }
            }
            guard state.isResendingRequest else { return } // The screen was closed.
            
            if isRequestActive {
                ignoresNextCancellation = true
            }
            stateMachine.processEvent(.didCancel)
            stateMachine.processEvent(.restart)
            stateMachine.processEvent(.requestVerification)
        }
    }
    
    /// Leveragers: the SDK also announces the cancellations asked from here, before or after the call returns.
    /// The one of the previous request mustn't cancel the new one.
    private func didCancelRequest() {
        guard !ignoresNextCancellation else {
            ignoresNextCancellation = false
            return
        }
        isRequestActive = false
        guard !state.isResendingRequest else { return }
        stateMachine.processEvent(.didCancel)
    }
    
    private func acceptVerificationRequest() {
        Task {
            guard flow.isResponder else {
                fatalError("Incorrect API usage.")
            }
            
            switch await sessionVerificationControllerProxy.acceptVerificationRequest() {
            case .success:
                // Need to wait for the callback from the remote
                break
            case .failure:
                stateMachine.processEvent(.didFail)
            }
        }
    }
    
    private func requestVerification() async -> Result<Void, SessionVerificationControllerProxyError> {
        switch flow {
        case .deviceInitiator:
            return await sessionVerificationControllerProxy.requestDeviceVerification()
        case .userInitiator(let userID):
            return await sessionVerificationControllerProxy.requestUserVerification(userID)
        default:
            fatalError("Incorrect API usage.")
        }
    }
    
    private func cancelVerification() {
        Task {
            switch await sessionVerificationControllerProxy.cancelVerification() {
            case .success:
                stateMachine.processEvent(.didCancel)
            case .failure:
                stateMachine.processEvent(.didFail)
            }
        }
    }
    
    private func startSasVerification() {
        Task {
            switch await sessionVerificationControllerProxy.startSasVerification() {
            case .success:
                // Need to wait for the callback from the remote
                break
            case .failure:
                stateMachine.processEvent(.didFail)
            }
        }
    }
    
    private func acceptChallenge() {
        Task {
            switch await sessionVerificationControllerProxy.approveVerification() {
            case .success:
                // Need to wait for the callback from the remote
                break
            case .failure:
                // Leveragers: a new request may have been sent since.
                guard case .acceptingChallenge = stateMachine.state else { return }
                stateMachine.processEvent(.didFail)
            }
        }
    }
    
    private func declineChallenge() {
        requestCall = Task {
            switch await sessionVerificationControllerProxy.declineVerification() {
            case .success:
                stateMachine.processEvent(.didCancel)
            case .failure:
                stateMachine.processEvent(.didFail)
            }
        }
    }
}
