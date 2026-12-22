//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import UIKit

typealias VoiceSignInScreenViewModelType = StateStoreViewModelV2<VoiceSignInScreenViewState, VoiceSignInScreenViewAction>

class VoiceSignInScreenViewModel: VoiceSignInScreenViewModelType {
    private let signIn: (_ email: String) async -> VoiceSignInOutcome
    private let actionsSubject: PassthroughSubject<VoiceSignInScreenViewModelAction, Never> = .init()
    
    var actions: AnyPublisher<VoiceSignInScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(reason: VoiceSignInReason,
         agentAvatar: UIImage? = nil,
         accountDomain: String?,
         knownEmail: String?,
         signIn: @escaping (_ email: String) async -> VoiceSignInOutcome) {
        self.signIn = signIn
        super.init(initialViewState: VoiceSignInScreenViewState(reason: reason,
                                                                agentAvatar: agentAvatar,
                                                                accountDomain: accountDomain,
                                                                knownEmail: knownEmail,
                                                                isEnteringEmail: knownEmail == nil))
    }
    
    override func process(viewAction: VoiceSignInScreenViewAction) {
        switch viewAction {
        case .signIn:
            guard !state.isSigningIn else { return }
            guard let email = state.emailToUse else {
                state.errorMessage = LeveragersL10n.signInErrorInvalidEmail
                return
            }
            Task { await performSignIn(email: email) }
        case .useAnotherEmail:
            state.isEnteringEmail = true
            state.bindings.email = ""
            state.errorMessage = nil
        case .emailChanged:
            state.errorMessage = nil
        case .close:
            actionsSubject.send(.cancelled)
        }
    }
    
    func showAgentAvatar(_ avatar: UIImage) {
        state.agentAvatar = avatar
    }
    
    private func performSignIn(email: String) async {
        state.isSigningIn = true
        state.errorMessage = nil
        let outcome = await signIn(email)
        state.isSigningIn = false
        
        switch outcome {
        case .signedIn:
            actionsSubject.send(.signedIn(email: email))
        case .cancelled:
            break
        case .failed(let message):
            state.errorMessage = message
        }
    }
}
