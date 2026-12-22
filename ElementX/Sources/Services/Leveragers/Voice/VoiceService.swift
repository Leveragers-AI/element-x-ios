//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import AuthenticationServices
import Combine
import SwiftUI

@MainActor
final class VoiceService {
    private(set) static var shared: VoiceService?
    private static var isStarting = false
    
    static let signInEmailKey = "voice.signInEmail"
    
    struct Context {
        let navigationRootCoordinator: NavigationRootCoordinator
        let window: () -> UIWindow?
        let agentDirectory: () -> VoiceAgentDirectoryProtocol?
        let accountEmail: () -> VoiceAccountEmail
        let userIndicatorController: UserIndicatorControllerProtocol?
    }
    
    private static var foregroundRetry: AnyCancellable?
    
    static func start(frontDoorURL: URL, context: Context) {
        guard VoiceFeature.shared.isOn, !isStarting else { return }
        foregroundRetry = nil
        if let shared {
            shared.activate()
            return
        }
        let defaults = LeveragersVoice.sharedDefaults
        let frontDoor = VoiceFrontDoor(frontDoorURL: frontDoorURL, store: defaults)
        
        if !hasDebugFrontDoor, let configuration = frontDoor.current {
            create(configuration: configuration, defaults: defaults, context: context)
            Task { await frontDoor.refresh() }
            return
        }
        
        isStarting = true
        Task {
            defer { isStarting = false }
            let configuration = await frontDoor.refresh()
            guard VoiceFeature.shared.isOn else { return }
            guard let configuration else {
                MXLog.info("Leveragers Voice: no Voice server published or reachable, Voice stays off for now.")
                foregroundRetry = NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
                    .first()
                    .sink { _ in
                        foregroundRetry = nil
                        start(frontDoorURL: frontDoorURL, context: context)
                    }
                return
            }
            create(configuration: configuration, defaults: defaults, context: context)
        }
    }
    
    private static func create(configuration: VoiceServerConfiguration, defaults: UserDefaults, context: Context) {
        let service = VoiceService(configuration: configuration, defaults: defaults, context: context)
        shared = service
        service.activate()
    }
    
    private static var hasDebugFrontDoor: Bool {
        #if DEBUG
        let value = UserDefaults.standard.string(forKey: VoiceFrontDoor.debugOverrideKey)
            ?? ProcessInfo.processInfo.environment["VOICE_DEBUG_FRONT_DOOR_URL"]
        return !(value ?? "").isEmpty
        #else
        return false
        #endif
    }
    
    let model: CallModel
    
    private let configuration: VoiceServerConfiguration
    private let defaults: UserDefaults
    private let context: Context
    private let auth: VoiceAuth?
    private let topicsClient: VoiceTopicsClient
    private let callState: VoiceCallState
    private let settingsStore: VoiceSettingsStore
    private let liveActivity: VoiceLiveActivityBridge
    private let presentation = VoiceCallPresentation()
    private var isActive = false
    
    private var topics: [VoiceTopic] = []
    private var overlayState = VoiceCallOverlayState.closed
    private var overlayCoordinator: VoiceCallOverlayCoordinator?
    private var signInCoordinator: VoiceSignInScreenCoordinator?
    private var signInCompletion: (onSignedIn: () -> Void, onCancel: () -> Void)?
    private var signInCancellable: AnyCancellable?
    private var foregroundCancellable: AnyCancellable?
    
    private init(configuration: VoiceServerConfiguration,
                 defaults: UserDefaults,
                 context: Context,
                 callState: VoiceCallState = .shared,
                 settingsStore: VoiceSettingsStore = .shared) {
        self.configuration = configuration
        self.defaults = defaults
        self.context = context
        self.callState = callState
        self.settingsStore = settingsStore
        
        let window = context.window
        let auth = VoiceAuth(configuration: configuration,
                             keychainAccessGroup: InfoPlistReader.main.keychainAccessGroupIdentifier,
                             presentationAnchor: { window() ?? ASPresentationAnchor() })
        var tokens: VoiceAccessTokenProviding = auth
        var signInAuth: VoiceAuth? = auth
        #if DEBUG
        if let debugBearer = VoiceDebugBearerTokenProvider() {
            MXLog.warning("Leveragers Voice: DEBUG bearer instead of the Voice sign-in.")
            tokens = debugBearer
            signInAuth = nil
        }
        #endif
        self.auth = signInAuth
        
        topicsClient = VoiceTopicsClient(configuration: configuration, tokens: tokens)
        model = CallModel(configuration: configuration, tokens: tokens)
        liveActivity = VoiceLiveActivityBridge(model: model)
    }
    
    // MARK: - Setup
    
    private func activate() {
        guard !isActive else { return }
        isActive = true
        callState.startCallHandler = { [weak self] roomID in
            self?.startCall(roomID: roomID)
        }
        model.onCallEnded = { [weak self] ended in
            self?.callDidEnd(ended)
        }
        model.onSignInRequired = { [weak self] in
            self?.signInRequiredDuringCall()
        }
        showRooms(VoiceAgentRoomsCache.load(from: defaults))
        updateAccountRows()
        
        Task { await refreshTopics(force: false) }
        foregroundCancellable = NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                Task { await self?.refreshTopics(force: false) }
            }
    }
    
    static func stop() {
        foregroundRetry = nil
        if let shared {
            shared.deactivate()
        } else {
            KeychainVoiceTokenStore(accessGroup: InfoPlistReader.main.keychainAccessGroupIdentifier).clear()
            forgetPerson(in: LeveragersVoice.sharedDefaults)
        }
    }
    
    private func deactivate() {
        guard isActive else { return }
        signOut(forgettingPerson: true)
        isActive = false
        foregroundCancellable = nil
        callState.startCallHandler = nil
        settingsStore.signInHandler = nil
        settingsStore.signOutHandler = nil
        if signInCoordinator != nil {
            context.navigationRootCoordinator.setSheetCoordinator(nil)
        }
    }
    
    private static func forgetPerson(in defaults: UserDefaults) {
        defaults.removeObject(forKey: signInEmailKey)
        VoiceSettingsStore.shared.forgetVoice()
        VoiceAgentRoomsCache.clear(defaults)
    }
    
    func userSessionDidChange() {
        Task { await refreshTopics(force: true) }
    }
    
    private var isSignedIn: Bool {
        auth?.isSignedIn ?? true
    }
    
    // MARK: - Rooms that can be called
    
    func refreshTopics(force: Bool) async {
        guard isActive else { return }
        guard isSignedIn else {
            updateAccountRows()
            return
        }
        
        do {
            let list = try await topicsClient.topics(forceRefresh: force)
            apply(list)
        } catch VoiceRequestError.forbidden {
            MXLog.info("Leveragers Voice: this account has no access to the agents.")
            apply([])
        } catch {
            MXLog.warning("Leveragers Voice: rooms not fetched (\(error)).")
            updateAccountRows()
        }
    }
    
    private func apply(_ list: [VoiceTopic]) {
        guard isActive else { return }
        topics = list
        let directory = context.agentDirectory()
        let rooms = list.map { topic in
            VoiceAgentRoom(roomID: topic.roomID,
                           name: agentName(roomID: topic.roomID, topic: topic, directory: directory),
                           agentName: topic.agentName)
        }
        VoiceAgentRoomsCache.save(rooms, to: defaults)
        showRooms(rooms)
        updateAccountRows()
    }
    
    private func showRooms(_ rooms: [VoiceAgentRoom]) {
        callState.callableRoomIDs = Set(rooms.map(\.roomID))
    }
    
    private func agentName(roomID: String, topic: VoiceTopic?, directory: VoiceAgentDirectoryProtocol?) -> String {
        if let identity = directory?.agent(inRoomID: roomID, agentName: topic?.agentName) {
            return identity.name
        }
        if let agentName = topic?.agentName, !agentName.isEmpty {
            return agentName
        }
        if let name = topic?.name, !name.isEmpty {
            return name
        }
        return VoiceAgentRoomsCache.load(from: defaults).first { $0.roomID == roomID }?.name ?? ""
    }
    
    private func updateAccountRows() {
        guard isActive else { return }
        guard let auth else {
            settingsStore.signInHandler = nil
            settingsStore.signOutHandler = nil
            return
        }
        
        if auth.isSignedIn {
            settingsStore.signInHandler = nil
            settingsStore.signOutHandler = { [weak self] in self?.signOut() }
        } else {
            settingsStore.signOutHandler = nil
            settingsStore.signInHandler = { [weak self] in
                self?.presentSignIn(roomID: nil,
                                    onSignedIn: { [weak self] in
                                        self?.context.userIndicatorController?.submitIndicator(UserIndicator(title: LeveragersL10n.voiceSignInDone,
                                                                                                             icon: \.check))
                                    },
                                    onCancel: { })
            }
        }
    }
    
    // MARK: - The call
    
    func startCall(roomID: String) {
        if model.callPresented {
            if model.roomID == roomID {
                showCall()
            } else {
                context.userIndicatorController?.submitIndicator(UserIndicator(title: LeveragersL10n.voiceCallButtonBusy(presentation.agentName),
                                                                               icon: \.voiceCallSolid))
            }
            return
        }
        
        guard signInCoordinator == nil else { return }
        
        if isSignedIn {
            openCall(roomID: roomID)
        } else {
            presentSignIn(roomID: roomID,
                          onSignedIn: { [weak self] in self?.openCall(roomID: roomID) },
                          onCancel: { })
        }
    }
    
    func showCall() {
        handleOverlay(.open)
    }
    
    func agentDisplay(roomID: String) -> (name: String, avatar: UIImage?)? {
        guard model.callPresented, model.roomID == roomID else { return nil }
        return (presentation.agentName, presentation.agentAvatar)
    }
    
    private func openCall(roomID: String) {
        guard !model.callPresented else { return }
        
        let directory = context.agentDirectory()
        let topic = topics.first { $0.roomID == roomID }
        let name = agentName(roomID: roomID, topic: topic, directory: directory)
        let avatarURL = directory?.agent(inRoomID: roomID, agentName: topic?.agentName)?.avatarURL
        
        NotificationCenter.default.post(name: .leveragersVoiceCallWillOpen, object: nil)
        
        presentation.reset(agentName: name)
        model.startCall(roomID: roomID, agentName: name, voice: settingsStore.voice)
        guard model.callPresented else {
            MXLog.error("Leveragers Voice: the call didn't open.")
            return
        }
        
        callState.callOpened(roomID: roomID)
        handleOverlay(.open)
        
        let cachedAvatar = avatarURL.flatMap { directory?.cachedAvatar($0) }
        presentation.agentAvatar = cachedAvatar
        liveActivity.callStarted(agentName: name, avatar: cachedAvatar)
        
        guard cachedAvatar == nil, let avatarURL, let directory else { return }
        Task { [weak self] in
            let avatar = await directory.loadAvatar(avatarURL)
            guard let self, let avatar, model.callPresented, model.roomID == roomID else { return }
            presentation.agentAvatar = avatar
        }
    }
    
    private func callDidEnd(_ ended: CallModel.CallEnded) {
        MXLog.info("Leveragers Voice: call ended (\(ended.reason)).")
        callState.callClosed()
        liveActivity.callEnded()
        handleOverlay(.close)
    }
    
    // MARK: - Overlay
    
    private func handleOverlay(_ event: VoiceCallOverlayState.Event) {
        guard let next = overlayState.handling(event) else { return }
        let previous = overlayState
        overlayState = next
        let rootCoordinator = context.navigationRootCoordinator
        
        if next == .fullScreen {
            dismissElementSheets { }
        }
        
        switch next {
        case .fullScreen where previous == .closed:
            let coordinator = VoiceCallOverlayCoordinator(model: model,
                                                          presentation: presentation,
                                                          onMinimize: { [weak self] in self?.handleOverlay(.minimize) },
                                                          onExpand: { [weak self] in self?.handleOverlay(.expand) },
                                                          onHangUp: { [weak self] in self?.model.endCall() })
            overlayCoordinator = coordinator
            rootCoordinator.setOverlayCoordinator(coordinator, presentationMode: .fullScreen, animated: true) { [weak self] in
                self?.overlayWasRemoved()
            }
        case .fullScreen:
            withAnimation(.elementDefault) { presentation.isMinimized = false }
            rootCoordinator.setOverlayPresentationMode(.fullScreen)
        case .minimized:
            withAnimation(.elementDefault) { presentation.isMinimized = true }
            rootCoordinator.setOverlayPresentationMode(.minimized)
        case .closed:
            overlayCoordinator = nil
            if rootCoordinator.overlayCoordinator is VoiceCallOverlayCoordinator {
                rootCoordinator.setOverlayCoordinator(nil)
            }
        }
    }
    
    private func overlayWasRemoved() {
        guard overlayState != .closed else { return }
        MXLog.warning("Leveragers Voice: the call's overlay was replaced, hanging up.")
        overlayState = .closed
        overlayCoordinator = nil
        model.endCall()
    }
    
    // MARK: - Element's sheets
    
    private func dismissElementSheets(then completion: @escaping () -> Void) {
        guard let root = context.window()?.rootViewController,
              let presented = root.presentedViewController,
              !presented.isBeingDismissed else {
            completion()
            return
        }
        MXLog.info("Leveragers Voice: dismissing Element's sheets first.")
        root.dismiss(animated: true, completion: completion)
    }
    
    // MARK: - Sign-in
    
    private func signInRequiredDuringCall() {
        presentSignIn(roomID: model.roomID,
                      onSignedIn: { [weak self] in self?.model.retryAfterSignIn() },
                      onCancel: { [weak self] in self?.model.endCall() })
    }
    
    private func presentSignIn(roomID: String?, onSignedIn: @escaping () -> Void, onCancel: @escaping () -> Void) {
        guard signInCoordinator == nil else { return }
        
        let account = context.accountEmail()
        let remembered = defaults.string(forKey: Self.signInEmailKey) ?? auth?.signedInEmail
        let coordinator = VoiceSignInScreenCoordinator(parameters: .init(reason: signInReason(roomID: roomID),
                                                                         agentAvatar: roomID == model.roomID ? presentation.agentAvatar : nil,
                                                                         loadAgentAvatar: { [weak self] in
                                                                             await self?.loadAgentAvatar(roomID: roomID)
                                                                         },
                                                                         accountDomain: account.domain,
                                                                         knownEmail: VoiceSignInEmail.knownEmail(remembered: remembered,
                                                                                                                 lastSignInEmail: account.lastSignInEmail,
                                                                                                                 accountDomain: account.domain),
                                                                         signIn: { [weak self] email in
                                                                             await self?.signIn(email: email) ?? .cancelled
                                                                         }))
        signInCancellable = coordinator.actions
            .sink { [weak self] action in
                guard let self else { return }
                switch action {
                case .signedIn:
                    let completion = signInCompletion
                    signInCompletion = nil
                    context.navigationRootCoordinator.setSheetCoordinator(nil)
                    completion?.onSignedIn()
                case .cancelled:
                    context.navigationRootCoordinator.setSheetCoordinator(nil)
                }
            }
        
        signInCoordinator = coordinator
        signInCompletion = (onSignedIn, onCancel)
        dismissElementSheets { [weak self] in
            self?.showSignIn(coordinator)
        }
    }
    
    private func signInReason(roomID: String?) -> VoiceSignInReason {
        guard let roomID else { return .settings }
        let name = agentName(roomID: roomID, topic: topics.first { $0.roomID == roomID }, directory: context.agentDirectory())
        guard !name.isEmpty else { return .settings }
        return model.callPresented ? .resumeCall(agentName: name) : .call(agentName: name)
    }
    
    private func loadAgentAvatar(roomID: String?) async -> UIImage? {
        let agentName = topics.first { $0.roomID == roomID }?.agentName
        guard let roomID, let directory = context.agentDirectory(),
              let url = directory.agent(inRoomID: roomID, agentName: agentName)?.avatarURL else { return nil }
        if let avatar = directory.cachedAvatar(url) {
            return avatar
        }
        return await directory.loadAvatar(url)
    }
    
    private func showSignIn(_ coordinator: VoiceSignInScreenCoordinator) {
        guard signInCoordinator === coordinator else { return }
        let rootCoordinator = context.navigationRootCoordinator
        
        rootCoordinator.setSheetCoordinator(coordinator) { [weak self] in
            guard let self else { return }
            signInCoordinator = nil
            signInCancellable = nil
            let completion = signInCompletion
            signInCompletion = nil
            completion?.onCancel()
        }
        
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, signInCoordinator === coordinator, rootCoordinator.sheetCoordinator === coordinator,
                  context.window()?.rootViewController?.presentedViewController == nil else { return }
            MXLog.error("Leveragers Voice: the sign-in sheet didn't show, dropped.")
            rootCoordinator.setSheetCoordinator(nil)
        }
    }
    
    private func signIn(email: String) async -> VoiceSignInOutcome {
        guard let auth else { return .signedIn }
        
        do {
            try await auth.signIn(email: email)
        } catch let error as VoiceAuthError {
            return error == .cancelled ? .cancelled : .failed(message: error.message)
        } catch {
            return .failed(message: VoiceAuthError.invalidResponse.message)
        }
        
        defaults.set(email, forKey: Self.signInEmailKey)
        updateAccountRows()
        Task { await refreshTopics(force: true) }
        return .signedIn
    }
    
    private func signOut(forgettingPerson: Bool = false) {
        if model.callPresented {
            model.endCall()
        }
        
        topicsClient.invalidate()
        topics = []
        VoiceAgentRoomsCache.clear(defaults)
        if forgettingPerson {
            Self.forgetPerson(in: defaults)
        }
        showRooms([])
        
        Task {
            await auth?.signOut()
            updateAccountRows()
        }
    }
}

struct VoiceAccountEmail {
    let domain: String?
    let lastSignInEmail: String?
}
