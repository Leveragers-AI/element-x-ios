//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

struct VoiceSignInScreenCoordinatorParameters {
    let agentName: String?
    let agentAvatar: UIImage?
    let accountDomain: String?
    let knownEmail: String?
    let signIn: (_ email: String) async -> VoiceSignInOutcome
}

final class VoiceSignInScreenCoordinator: CoordinatorProtocol {
    private let viewModel: VoiceSignInScreenViewModel
    
    var actions: AnyPublisher<VoiceSignInScreenViewModelAction, Never> {
        viewModel.actions
    }
    
    init(parameters: VoiceSignInScreenCoordinatorParameters) {
        viewModel = VoiceSignInScreenViewModel(agentName: parameters.agentName,
                                               agentAvatar: parameters.agentAvatar,
                                               accountDomain: parameters.accountDomain,
                                               knownEmail: parameters.knownEmail,
                                               signIn: parameters.signIn)
    }
    
    func toPresentable() -> AnyView {
        AnyView(VoiceSignInScreen(context: viewModel.context))
    }
}
