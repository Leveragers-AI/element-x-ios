//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceUI
import MatrixRustSDK
import SwiftUI

enum VoiceUITestsScreens {
    static let roomID = "!atlas:leveragers.com"
    static let agentName = "Atlas"
    
    private static var voiceService: VoiceService?
    
    static func room(navigationRootCoordinator: NavigationRootCoordinator,
                     windowManager: SecureWindowManagerProtocol,
                     appSettings: AppSettings,
                     analytics: AnalyticsServiceProtocol,
                     userIndicatorController: UserIndicatorControllerProtocol) -> CoordinatorProtocol {
        let navigationStackCoordinator = NavigationStackCoordinator()
        let clientProxy = ClientProxyMock(.init(userIDServerName: "leveragers.com"))
        clientProxy.leveragersVoiceTokenReturnValue = .success(OpenIdToken(accessToken: "ui-tests", tokenType: "Bearer", matrixServerName: "leveragers.com", expiresInSeconds: 300))
        let userSession = UserSessionMock(.init(clientProxy: clientProxy))
        let parameters = RoomScreenCoordinatorParameters(userSession: userSession,
                                                         roomProxy: JoinedRoomProxyMock(.init(id: roomID, name: agentName, avatarURL: .mockMXCUserAvatar)),
                                                         timelineController: TimelineControllerMock(.init(timelineItems: TimelineFixtures.smallChunk)),
                                                         mediaPlayerProvider: MediaPlayerProviderMock(),
                                                         emojiProvider: EmojiProvider(userSettings: .mock()),
                                                         linkMetadataProvider: LinkMetadataProvider(userSession: userSession),
                                                         completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                         appMediator: AppMediatorMock(.init()),
                                                         analytics: analytics,
                                                         composerDraftService: ComposerDraftServiceMock(.init()),
                                                         timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                         userIndicatorController: userIndicatorController)
        navigationStackCoordinator.setRootCoordinator(RoomScreenCoordinator(parameters: parameters))
        
        let context = VoiceService.Context(navigationRootCoordinator: navigationRootCoordinator,
                                           window: { [weak windowManager] in windowManager?.mainWindow },
                                           clientProxy: { clientProxy },
                                           agentDirectory: { MockVoiceAgentDirectory() },
                                           userIndicatorController: userIndicatorController)
        #if DEBUG
        VoiceFeature.shared.switchOnForTests()
        #endif
        voiceService = VoiceService(frontDoorURL: appSettings.leveragersFrontDoorURL, context: context)
        
        return navigationStackCoordinator
    }
    
    static func gallery(navigationRootCoordinator: NavigationRootCoordinator) -> CoordinatorProtocol {
        #if DEBUG
        navigationRootCoordinator.setSheetCoordinator(VoiceViewCoordinator(AnyView(CallUIGallery(agentName: agentName,
                                                                                                 agentAvatar: MockVoiceAgentDirectory.avatar))))
        #endif
        return PlaceholderScreenCoordinator(hideBrandChrome: false)
    }
}

private struct MockVoiceAgentDirectory: VoiceAgentDirectoryProtocol {
    static var avatar: UIImage? {
        Bundle.main.url(forResource: "preview_avatar_user", withExtension: "jpg")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap(UIImage.init(data:))
    }
    
    var mediaProvider: MediaProviderProtocol? {
        nil
    }
    
    func agent(inRoomID roomID: String, agentName: String?) -> VoiceAgentIdentity? {
        roomID == VoiceUITestsScreens.roomID ? VoiceAgentIdentity(name: VoiceUITestsScreens.agentName, avatarURL: .mockMXCUserAvatar) : nil
    }
    
    func loadAvatar(_ url: URL) async -> UIImage? {
        Self.avatar
    }
    
    func cachedAvatar(_ url: URL) -> UIImage? {
        nil
    }
}

private final class VoiceViewCoordinator: CoordinatorProtocol {
    private let view: AnyView
    
    init(_ view: AnyView) {
        self.view = view
    }
    
    func toPresentable() -> AnyView {
        view
    }
}
