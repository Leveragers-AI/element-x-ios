//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

struct RoomSearchScreenCoordinatorParameters {
    let roomID: String
    let userSession: UserSessionProtocol
    let userIndicatorController: UserIndicatorControllerProtocol
    let initialSearchQuery: String
}

enum RoomSearchScreenCoordinatorAction {
    case presentMessage(eventID: String, searchQuery: String)
}

final class RoomSearchScreenCoordinator: CoordinatorProtocol {
    private let viewModel: RoomSearchScreenViewModelProtocol
    
    private var cancellables = Set<AnyCancellable>()
    
    private let actionsSubject: PassthroughSubject<RoomSearchScreenCoordinatorAction, Never> = .init()
    var actionsPublisher: AnyPublisher<RoomSearchScreenCoordinatorAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(parameters: RoomSearchScreenCoordinatorParameters) {
        viewModel = RoomSearchScreenViewModel(roomID: parameters.roomID,
                                              clientProxy: parameters.userSession.clientProxy,
                                              mediaProvider: parameters.userSession.mediaProvider,
                                              userIndicatorController: parameters.userIndicatorController,
                                              initialSearchQuery: parameters.initialSearchQuery)
    }
    
    func start() {
        viewModel.actionsPublisher.sink { [weak self] action in
            guard let self else { return }
            switch action {
            case .presentMessage(let eventID, let searchQuery):
                actionsSubject.send(.presentMessage(eventID: eventID, searchQuery: searchQuery))
            }
        }
        .store(in: &cancellables)
    }
    
    func toPresentable() -> AnyView {
        AnyView(RoomSearchScreen(context: viewModel.context))
    }
}
