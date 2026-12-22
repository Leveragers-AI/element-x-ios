//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

struct VoiceSignInScreenCoordinatorParameters {
    let reason: VoiceSignInReason
    let agentAvatar: UIImage?
    /// Fetches the agent's picture when it isn't at hand.
    let loadAgentAvatar: () async -> UIImage?
    let accountDomain: String?
    let knownEmail: String?
    let signIn: (_ email: String) async -> VoiceSignInOutcome
}

final class VoiceSignInScreenCoordinator: CoordinatorProtocol {
    private let parameters: VoiceSignInScreenCoordinatorParameters
    private let viewModel: VoiceSignInScreenViewModel
    
    var actions: AnyPublisher<VoiceSignInScreenViewModelAction, Never> {
        viewModel.actions
    }
    
    init(parameters: VoiceSignInScreenCoordinatorParameters) {
        self.parameters = parameters
        viewModel = VoiceSignInScreenViewModel(reason: parameters.reason,
                                               agentAvatar: parameters.agentAvatar,
                                               accountDomain: parameters.accountDomain,
                                               knownEmail: parameters.knownEmail,
                                               signIn: parameters.signIn)
    }
    
    func start() {
        guard parameters.agentAvatar == nil else { return }
        Task { [viewModel, loadAgentAvatar = parameters.loadAgentAvatar] in
            guard let avatar = await loadAgentAvatar() else { return }
            viewModel.showAgentAvatar(avatar)
        }
    }
    
    func toPresentable() -> AnyView {
        AnyView(VoiceSignInScreen(context: viewModel.context))
    }
}
