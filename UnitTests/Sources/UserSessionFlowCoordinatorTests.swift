//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDKMocks
import SwiftUI
import Testing

@MainActor
struct UserSessionFlowCoordinatorTests {
    private var userSessionFlowCoordinator: UserSessionFlowCoordinator!
    private var rootCoordinator: NavigationRootCoordinator!
    private let secureBackupController = SecureBackupControllerMock(.init())
    private let userIndicatorController: UserIndicatorControllerMock
    private let stateMachineFactory = PublishedStateMachineFactory()
    
    private let networkReachabilitySubject: CurrentValueSubject<NetworkMonitorReachability, Never> = .init(.reachable)
    private let homeserverReachabilitySubject: CurrentValueSubject<HomeserverReachability, Never> = .init(.reachable)
    private let loadingStateSubject: CurrentValueSubject<ClientProxyLoadingState, Never> = .init(.notLoading)
    private let elementCallService = ElementCallServiceMock(.init())
    private let networkMonitor = NetworkMonitorMock(.init())
    private let voiceMessageRecorder = VoiceMessageRecorderMock()
    private let voiceMessageDrafts: VoiceMessageDrafts
    private var tabCoordinator: NavigationTabCoordinator<UserSessionFlowCoordinator.HomeTab>? {
        rootCoordinator?.rootCoordinator as? NavigationTabCoordinator
    }
    
    private var chatsSplitCoordinator: NavigationSplitCoordinator? {
        tabCoordinator?.tabCoordinators.first as? NavigationSplitCoordinator
    }
    
    private var detailCoordinator: CoordinatorProtocol? {
        chatsSplitCoordinator?.detailCoordinator
    }
    
    private var detailNavigationStack: NavigationStackCoordinator? {
        detailCoordinator as? NavigationStackCoordinator
    }
    
    init() async throws {
        rootCoordinator = NavigationRootCoordinator()
        
        let clientProxy = ClientProxyMock(.init(userID: "hi@bob", deviceID: "call-device-id", roomSummaryProvider: RoomSummaryProviderMock(.init(state: .loaded(.mockRooms)))))
        clientProxy.homeserverReachabilityPublisher = homeserverReachabilitySubject.asCurrentValuePublisher()
        clientProxy.loadingStatePublisher = loadingStateSubject.asCurrentValuePublisher()
        clientProxy.secureBackupController = secureBackupController
        
        networkMonitor.reachabilityPublisher = networkReachabilitySubject.asCurrentValuePublisher()
        let appMediator = AppMediatorMock(.init())
        appMediator.networkMonitor = networkMonitor
        
        userIndicatorController = UserIndicatorControllerMock()
        let userSession = UserSessionMock(.init(clientProxy: clientProxy, elementCallService: elementCallService))
        voiceMessageRecorder.isRecording = false
        voiceMessageDrafts = VoiceMessageDrafts { [voiceMessageRecorder] _, _ in voiceMessageRecorder }
        userSession.voiceMessageDrafts = voiceMessageDrafts
        
        let flowParameters = CommonFlowParameters(userSession: userSession,
                                                  availableSessionsPublisher: .init([.init(userSession: userSession)]),
                                                  bugReportService: BugReportServiceMock(.init()),
                                                  timelineControllerFactory: TimelineControllerFactoryMock(.init()),
                                                  emojiProvider: EmojiProvider(userSettings: userSession.userSettings),
                                                  linkMetadataProvider: LinkMetadataProvider(userSession: UserSessionMock(.init())),
                                                  appMediator: appMediator,
                                                  analytics: AnalyticsServiceMock(.init()),
                                                  userIndicatorController: userIndicatorController,
                                                  stateMachineFactory: stateMachineFactory)
        
        userSessionFlowCoordinator = UserSessionFlowCoordinator(isNewLogin: false,
                                                                navigationRootCoordinator: rootCoordinator,
                                                                appLockService: AppLockServiceMock(),
                                                                flowParameters: flowParameters)
        
        userSessionFlowCoordinator.start()
    }
    
    // MARK: Navigation
    
    @Test("The flow starts on the room list without a room")
    func initialState() {
        #expect(chatsSplitCoordinator != nil)
        #expect(detailCoordinator == nil)
    }
    
    @Test("The settings route presents the settings screen")
    mutating func settingsPresentation() async throws {
        try await process(route: .settings, expectedUserSessionState: .settingsScreen)
        #expect((tabCoordinator?.sheetCoordinator as? NavigationStackCoordinator)?.rootCoordinator is SettingsScreenCoordinator)
    }
    
    @Test("Leveragers: the chat backup route stops at the settings, the page about the recovery key isn't shown")
    mutating func chatBackupSettingsRoute() async throws {
        try await process(route: .chatBackupSettings, expectedUserSessionState: .settingsScreen)
        let settingsStack = try #require(tabCoordinator?.sheetCoordinator as? NavigationStackCoordinator)
        #expect(settingsStack.rootCoordinator is SettingsScreenCoordinator)
        #expect(settingsStack.stackCoordinators.isEmpty)
        #expect(settingsStack.sheetCoordinator == nil)
    }
    
    @Test("The room route presents the room")
    mutating func roomPresentation() async throws {
        try await process(route: .room(roomID: "1", via: []), expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(detailCoordinator != nil)
    }
    
    @Test("Presenting a room closes the settings screen")
    mutating func roomPresentationClearsSettings() async throws {
        try await process(route: .settings, expectedUserSessionState: .settingsScreen)
        #expect((tabCoordinator?.sheetCoordinator as? NavigationStackCoordinator)?.rootCoordinator is SettingsScreenCoordinator)
        #expect(detailCoordinator == nil)
        
        try await process(route: .room(roomID: "1", via: []),
                          expectedUserSessionState: .tabBar,
                          expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(detailCoordinator != nil)
    }
    
    @Test("The child room route pushes the room above the current one")
    mutating func childRoomPresentation() async throws {
        try await process(route: .room(roomID: "1", via: []), expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        let detailNavigationStack = try #require(detailNavigationStack, "There must be a navigation stack.")
        #expect(detailNavigationStack.rootCoordinator is RoomScreenCoordinator)
        #expect(detailCoordinator != nil)
        
        let deferred = deferFulfillment(detailNavigationStack.observe(\.stackCoordinators.count)) { $0 == 1 }
        try await process(route: .childRoom(roomID: "2", via: []))
        try await deferred.fulfill()
        #expect(detailNavigationStack.rootCoordinator is RoomScreenCoordinator)
        #expect(detailCoordinator != nil)
        #expect(detailNavigationStack.stackCoordinators.count == 1)
        #expect(detailNavigationStack.stackCoordinators.first is RoomScreenCoordinator)
    }
    
    @Test("Sharing media to a room opens the room with an upload preview")
    mutating func shareMediaRouteWithRoom() async throws {
        try await process(route: .event(eventID: "1", roomID: "1", via: []), expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(chatsSplitCoordinator?.sheetCoordinator == nil)
        
        let sharePayload: ShareExtensionPayload = .mediaFiles(roomID: "2", mediaFiles: [.init(url: .picturesDirectory, suggestedName: nil)])
        try await process(route: .share(sharePayload),
                          expectedChatsState: .roomList(detailState: .room(roomID: "2")))
        
        let splitCoordinator = try #require(chatsSplitCoordinator)
        let deferredSheet = deferFulfillment(splitCoordinator.observe(\.sheetCoordinatorID)) { $0 != nil }
        try await deferredSheet.fulfill()
        
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(splitCoordinator.sheetCoordinator is MediaUploadPreviewScreenCoordinator)
    }
    
    @Test("Sharing text to a room opens the room without an upload preview")
    mutating func shareTextRouteWithRoom() async throws {
        try await process(route: .event(eventID: "1", roomID: "1", via: []), expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(chatsSplitCoordinator?.sheetCoordinator == nil)
        
        let sharePayload: ShareExtensionPayload = .text(roomID: "2", text: "Important text")
        try await process(route: .share(sharePayload),
                          expectedChatsState: .roomList(detailState: .room(roomID: "2")))
        
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(chatsSplitCoordinator?.sheetCoordinator == nil, "The media upload sheet shouldn't be shown when sharing text.")
    }
    
    // MARK: Signing out
    
    @Test("Leveragers: signing out stops when the messages' keys couldn't be sent")
    mutating func signOutWithoutBackup() async throws {
        struct Offline: Error { }
        let encryption = EncryptionSDKMock()
        encryption.backupStateListenerListenerReturnValue = TaskHandleSDKMock()
        encryption.recoveryStateListenerListenerReturnValue = TaskHandleSDKMock()
        encryption.waitForBackupUploadSteadyStateProgressListenerThrowableError = Offline()
        let offlineController = SecureBackupController(encryption: encryption)
        secureBackupController.sendPendingBackupClosure = { await offlineController.sendPendingBackup() }
        
        let signedOut = deferFailure(userSessionFlowCoordinator.actionsPublisher, timeout: .seconds(1)) { $0.isLogout }
        try await confirmSignOut()
        try await signedOut.fulfill()
        #expect(secureBackupController.sendPendingBackupCallsCount == 1)
        #expect(rootCoordinator.alertInfo?.title == LeveragersL10n.signOutUnsavedTitle)
    }
    
    @Test("Leveragers: signing out goes on by itself once everything is saved")
    mutating func signOutWhenSaved() async throws {
        let signedOut = deferFulfillment(userSessionFlowCoordinator.actionsPublisher) { $0.isLogout }
        try await confirmSignOut()
        try await signedOut.fulfill()
        
        #expect(secureBackupController.sendPendingBackupCallsCount == 1)
        #expect(rootCoordinator.alertInfo == nil)
        #expect(signingOutIndicatorIDs.count == 1)
    }
    
    @Test("Leveragers: signing out with something not saved asks first, and obeys", arguments: [true, false])
    mutating func signOutWhenNotSaved(signsOutAnyway: Bool) async throws {
        secureBackupController.sendPendingBackupReturnValue = false
        
        let warning = deferFulfillment(rootCoordinator.observe(\.alertInfo?.id)) { $0 != nil }
        try await confirmSignOut()
        try await warning.fulfill()
        
        let alertInfo = try #require(rootCoordinator.alertInfo)
        #expect(alertInfo.title == LeveragersL10n.signOutUnsavedTitle)
        #expect(alertInfo.message == LeveragersL10n.signOutUnsavedMessage)
        #expect(alertInfo.primaryButton.title == LeveragersL10n.signOutUnsavedSubmit)
        #expect(alertInfo.secondaryButton?.title == LeveragersL10n.signOutUnsavedStay)
        try expectNoSigningOutIndicator()
        
        if signsOutAnyway {
            let signedOut = deferFulfillment(userSessionFlowCoordinator.actionsPublisher) { $0.isLogout }
            alertInfo.primaryButton.action?()
            try await signedOut.fulfill()
        } else {
            let signedOut = deferFailure(userSessionFlowCoordinator.actionsPublisher, timeout: .milliseconds(500)) { $0.isLogout }
            alertInfo.secondaryButton?.action?()
            try await signedOut.fulfill()
        }
        #expect(secureBackupController.sendPendingBackupCallsCount == 1, "Not a second wait.")
    }
    
    @Test("Leveragers: a room opened while signing out doesn't lose the request, nor leaves the indicator on screen")
    mutating func signOutWhileOpeningRoom() async throws {
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        secureBackupController.sendPendingBackupClosure = {
            for await _ in gate {
                break
            }
            return false
        }
        
        try await confirmSignOut()
        #expect(signingOutIndicatorIDs.count == 1)
        try await process(route: .room(roomID: "1", via: []), expectedChatsState: .roomList(detailState: .room(roomID: "1")))
        #expect(tabCoordinator?.sheetCoordinator == nil)
        #expect(rootCoordinator.alertInfo == nil)
        
        let warning = deferFulfillment(rootCoordinator.observe(\.alertInfo?.id)) { $0 != nil }
        gateContinuation.yield()
        try await warning.fulfill()
        try expectNoSigningOutIndicator()
    }
    
    // MARK: Indicators
    
    @Test("Reachability indicators follow the network and the homeserver")
    func reachabilityIndicators() async throws {
        // Given a flow in its initial state.
        try await Task.sleep(for: .milliseconds(100))
        
        // Then no reachability indicators should be shown.
        #expect(!userIndicatorController.submitIndicatorDelayCalled)
        #expect(retractReachabilityIndicatorCallsCount == 1) // The initial state removes the indicator.
        
        // When the homeserver becomes unreachable.
        homeserverReachabilitySubject.send(.unreachable)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then a server unreachable indicator should be shown.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 1)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.commonServerUnreachable)
        #expect(retractReachabilityIndicatorCallsCount == 1)
        
        // When the network also becomes unreachable.
        networkReachabilitySubject.send(.unreachable)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then the server unreachable indicator should be replaced with an offline indicator.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 2)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.commonOffline)
        #expect(retractReachabilityIndicatorCallsCount == 1)
        
        // When the homeserver becomes reachable again.
        homeserverReachabilitySubject.send(.reachable)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then there should still be an offline indicator (as we don't yet support air-gapped servers on iOS).
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 3)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.commonOffline)
        #expect(retractReachabilityIndicatorCallsCount == 1)
        
        // When the network becomes reachable again.
        networkReachabilitySubject.send(.reachable)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then the indicator should be hidden now as everything is back to normal
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 3)
        #expect(retractReachabilityIndicatorCallsCount == 2)
        
        // When the client is suspended.
        homeserverReachabilitySubject.send(.suspended)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then no unreachable indicator should be shown as the pause is intentional.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 3)
        #expect(retractReachabilityIndicatorCallsCount == 3)
    }
    
    @Test("Leveragers: on Wi-Fi, the server unreachable indicator suggests turning it off")
    func reachabilityIndicatorOnWiFi() async throws {
        // Given a flow in its initial state, on Wi-Fi.
        networkMonitor.isUsingWiFi = true
        try await Task.sleep(for: .milliseconds(100))
        
        // When the homeserver becomes unreachable.
        homeserverReachabilitySubject.send(.unreachable)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then the indicator suggests turning off Wi-Fi.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 1)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == LeveragersL10n.serverUnreachable)
    }
    
    @Test("The syncing indicator follows the session's loading state while it's reachable")
    func syncingIndicator() async throws {
        // Given a flow in its initial state.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!userIndicatorController.submitIndicatorDelayCalled)
        #expect(retractSyncingIndicatorCallsCount == 0)
        
        // When the session starts loading.
        loadingStateSubject.send(.loading)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then a syncing indicator should be shown.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == 1)
        #expect(userIndicatorController.submitIndicatorDelayReceivedArguments?.indicator.title == L10n.commonSyncing)
        
        // When the session finishes loading.
        loadingStateSubject.send(.notLoading)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then the syncing indicator should be hidden.
        #expect(retractSyncingIndicatorCallsCount == 1)
        
        // When the homeserver is unreachable and the session starts loading again.
        homeserverReachabilitySubject.send(.unreachable)
        try await Task.sleep(for: .milliseconds(100))
        let submitIndicatorCallsCount = userIndicatorController.submitIndicatorDelayCallsCount
        loadingStateSubject.send(.loading)
        try await Task.sleep(for: .milliseconds(100))
        
        // Then no syncing indicator should be shown.
        #expect(userIndicatorController.submitIndicatorDelayCallsCount == submitIndicatorCallsCount)
    }
    
    // MARK: - Helpers
    
    /// Opens the settings, taps "Sign out" and confirms.
    private func confirmSignOut() async throws {
        try await process(route: .settings, expectedUserSessionState: .settingsScreen)
        let settingsStack = try #require(tabCoordinator?.sheetCoordinator as? NavigationStackCoordinator)
        let context = try #require(settingsStack.rootCoordinator as? SettingsScreenCoordinator).viewModel.context
        context.send(viewAction: .logout)
        try #require(context.alertInfo).primaryButton.action?()
    }
    
    private func process(route: AppRoute,
                         expectedUserSessionState: UserSessionFlowCoordinator.State? = nil,
                         expectedChatsState: ChatsTabFlowCoordinatorStateMachine.State? = nil) async throws {
        // Keep the previous root coordinator alive while waiting, otherwise a newly presented
        // coordinator could be allocated at the same address and be mistaken for it below.
        let previousDetailRootCoordinator = chatsSplitCoordinator?.detailRootCoordinator
        let previousDetailRootCoordinatorID = previousDetailRootCoordinator.map { ObjectIdentifier($0) }
        
        let deferredUserSession: DeferredFulfillment<UserSessionFlowCoordinator.State>? = if let expectedUserSessionState {
            deferFulfillment(stateMachineFactory.userSessionFlowStatePublisher) { $0 == expectedUserSessionState }
        } else {
            nil
        }
        
        let deferredChatsState: DeferredFulfillment<ChatsTabFlowCoordinatorStateMachine.State>? = if let expectedChatsState {
            deferFulfillment(stateMachineFactory.chatsTabFlowStatePublisher) { $0 == expectedChatsState }
        } else {
            nil
        }
        
        userSessionFlowCoordinator.handleAppRoute(route, animated: true)
        try await deferredUserSession?.fulfill()
        try await deferredChatsState?.fulfill()
        
        // The state machines' states change before the coordinators have updated their stacks,
        // so also wait for the navigation side effects implied by the expected states.
        switch expectedUserSessionState {
        case .settingsScreen:
            let tabCoordinator = try #require(tabCoordinator)
            let deferredSheet = deferFulfillment(tabCoordinator.observe(\.sheetCoordinatorID)) { $0 != nil }
            try await deferredSheet.fulfill()
        case .tabBar:
            let tabCoordinator = try #require(tabCoordinator)
            let deferredSheet = deferFulfillment(tabCoordinator.observe(\.sheetCoordinatorID)) { $0 == nil }
            try await deferredSheet.fulfill()
        default:
            break
        }
        
        switch expectedChatsState {
        case .roomList(detailState: .some(.room)):
            let splitCoordinator = try #require(chatsSplitCoordinator)
            let deferredDetail = deferFulfillment(splitCoordinator.observe(\.detailRootCoordinatorID)) { $0 != nil && $0 != previousDetailRootCoordinatorID }
            try await deferredDetail.fulfill()
        default:
            break
        }
        
        withExtendedLifetime(previousDetailRootCoordinator) { }
    }
    
    @Test
    func unsentVoiceMessageOpensItsRoom() async throws {
        voiceMessageRecorder.recordingURL = URL(filePath: "/voice-message.m4a")
        voiceMessageRecorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDReturnValue = .failure(.failedSendingVoiceMessage)
        let draft = voiceMessageDrafts.draft(for: .init(roomID: "1", threadRootEventID: nil), mediaPlayerProvider: MediaPlayerProviderMock())
        _ = await draft.send(timelineController: TimelineControllerMock(.init()), audioConverter: AudioConverterMock(), inReplyToEventID: nil)
        
        let alertInfo = try #require(rootCoordinator.alertInfo)
        #expect(alertInfo.title == LeveragersL10n.voiceMessageUnsentTitle)
        
        let splitCoordinator = try #require(chatsSplitCoordinator)
        let deferred = deferFulfillment(splitCoordinator.observe(\.detailRootCoordinatorID)) { $0 != nil }
        alertInfo.primaryButton.action?()
        try await deferred.fulfill()
        #expect(detailNavigationStack?.rootCoordinator is RoomScreenCoordinator)
    }
    
    private var signingOutIndicatorIDs: [String] {
        userIndicatorController
            .submitIndicatorDelayReceivedInvocations
            .map(\.indicator)
            .filter { $0.title == LeveragersL10n.signOutInProgress }
            .map(\.id)
    }
    
    private func expectNoSigningOutIndicator() throws {
        let id = try #require(signingOutIndicatorIDs.last)
        #expect(userIndicatorController.retractIndicatorWithIdReceivedInvocations.contains(id))
    }
    
    /// Other services retract indicators, so this filters based on the reachability ID.
    private var retractReachabilityIndicatorCallsCount: Int {
        userIndicatorController
            .retractIndicatorWithIdReceivedInvocations
            .filter { $0 == "io.element.elementx.reachability.notification" }
            .count
    }
    
    private var retractSyncingIndicatorCallsCount: Int {
        userIndicatorController
            .retractIndicatorWithIdReceivedInvocations
            .filter { $0 == "StaleDataIndicator" }
            .count
    }
}

private extension UserSessionFlowCoordinatorAction {
    var isLogout: Bool {
        switch self {
        case .logout: true
        default: false
        }
    }
}
