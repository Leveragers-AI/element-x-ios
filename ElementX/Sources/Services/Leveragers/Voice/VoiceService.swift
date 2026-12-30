//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import Combine
import SwiftUI

/// Leveragers Voice: the calls with the agents of the active account, while they are on for it (`VoiceFeature`).
///
/// The Voice server is the one published for the account's chat server (`VoiceFrontDoor`), and the account's Matrix
/// session proves who calls (`MatrixVoiceTokens`). Nothing passes from one account to another.
@MainActor
final class VoiceService {
    struct Context {
        let navigationRootCoordinator: NavigationRootCoordinator
        let window: () -> UIWindow?
        /// The active account.
        let clientProxy: () -> ClientProxyProtocol?
        let agentDirectory: () -> VoiceAgentDirectoryProtocol?
        let userIndicatorController: UserIndicatorControllerProtocol?
    }
    
    /// The account the calls are on for.
    private struct Account {
        /// Weak: replaced for the same account when its cache is cleared.
        weak var clientProxy: ClientProxyProtocol?
        let frontDoor: VoiceFrontDoor
        let tokens: VoiceAccessTokenProviding
        let deviceID: String?
        let channel: any MatrixVoiceChannel
    }
    
    /// Its Voice server.
    private struct Server {
        let configuration: VoiceServerConfiguration
        let topicsClient: VoiceTopicsClient
        let model: CallModel
        /// Whether its calls go through the chat server.
        let isLinked: Bool
    }
    
    private let frontDoorURL: URL
    private let context: Context
    private let feature: VoiceFeature
    private let callState: VoiceCallState
    private let settings: VoiceSettingsStore
    private let defaults: UserDefaults
    private let fetch: VoiceFetch
    
    private var account: Account?
    private var server: Server?
    private var reading: Task<Void, Never>?
    private var roomListCancellable: AnyCancellable?
    
    private let liveActivity = VoiceLiveActivityBridge()
    private let presentation = VoiceCallPresentation()
    private var overlayState = VoiceCallOverlayState.closed
    private var overlayCoordinator: VoiceCallOverlayCoordinator?
    private var cancellables = Set<AnyCancellable>()
    
    init(frontDoorURL: URL,
         context: Context,
         feature: VoiceFeature = .shared,
         callState: VoiceCallState = .shared,
         settings: VoiceSettingsStore = .shared,
         defaults: UserDefaults = LeveragersVoice.sharedDefaults,
         fetch: @escaping VoiceFetch = VoiceHTTP.urlSessionFetch) {
        self.frontDoorURL = frontDoorURL
        self.context = context
        self.feature = feature
        self.callState = callState
        self.settings = settings
        self.defaults = defaults
        self.fetch = fetch
        
        callState.startCallHandler = { [weak self] roomID in
            self?.startCall(roomID: roomID)
        }
        feature.isOnPublisher
            .sink { [weak self] _ in
                self?.accountDidChange()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                self?.readAddress()
            }
            .store(in: &cancellables)
    }
    
    // MARK: - The account
    
    /// Follows the active account through the live sessions: a sign-in sends no callback.
    func follow(_ userSessionManager: UserSessionManagerProtocol) {
        userSessionManager.sessionsPublisher
            .receive(on: DispatchQueue.main) // Once the account is fully added or removed.
            .sink { [weak self] _ in
                self?.followActiveAccount()
            }
            .store(in: &cancellables)
    }
    
    /// Nothing happens while the active account is the same.
    func followActiveAccount() {
        feature.follow(context.clientProxy())
        accountDidChange()
    }
    
    /// Another account is active, its session was replaced, or the calls were switched on or off for this one.
    func accountDidChange() {
        let clientProxy = feature.isOn ? context.clientProxy() : nil
        if let clientProxy, clientProxy === account?.clientProxy {
            return
        }
        
        leaveAccount()
        if let clientProxy {
            enterAccount(clientProxy)
        }
    }
    
    private func enterAccount(_ clientProxy: ClientProxyProtocol) {
        guard let chatServer = clientProxy.userIDServerName else { return }
        
        account = Account(clientProxy: clientProxy,
                          frontDoor: VoiceFrontDoor(frontDoorURL: frontDoorURL, chatServer: chatServer, store: defaults, fetch: fetch),
                          tokens: tokens(for: clientProxy.userID),
                          deviceID: clientProxy.deviceID,
                          channel: clientProxy.makeLeveragersVoiceChannel())
        use(account?.frontDoor.current)
        readAddress()
        followRoomList(of: clientProxy)
    }
    
    /// A room was created or left, or its agent has joined: what can be called has changed.
    private func followRoomList(of clientProxy: ClientProxyProtocol) {
        let changes = clientProxy.staticRoomSummaryProvider.roomListPublisher
            .map { rooms in Dictionary(rooms.map { ($0.id, $0.activeMembersCount) }) { first, _ in first } }
            .removeDuplicates()
            .dropFirst()
        // Twice: the Voice server may list a room a little after its agent has joined.
        roomListCancellable = changes.debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .merge(with: changes.debounce(for: .seconds(15), scheduler: DispatchQueue.main))
            .sink { [weak self] _ in
                Task { await self?.loadRooms() }
            }
    }
    
    /// Ends the call, and forgets the account's token and rooms.
    private func leaveAccount() {
        guard account != nil else { return }
        
        let model = server?.model
        reading?.cancel()
        reading = nil
        roomListCancellable = nil
        account = nil
        server = nil
        forgetRooms()
        model?.endCall()
    }
    
    private func tokens(for userID: String) -> VoiceAccessTokenProviding {
        #if DEBUG
        if let debugBearer = VoiceDebugBearerTokenProvider() {
            MXLog.warning("Leveragers Voice: DEBUG bearer instead of the account's token.")
            return debugBearer
        }
        #endif
        return MatrixVoiceTokens { [context] in
            guard let clientProxy = context.clientProxy(), clientProxy.userID == userID else { throw CancellationError() }
            let token = try await clientProxy.leveragersVoiceToken().get()
            return .init(value: token.accessToken, lifetime: TimeInterval(token.expiresInSeconds))
        }
    }
    
    // MARK: - The Voice server
    
    /// Reads the server's address again, then its rooms.
    private func readAddress() {
        guard let account, reading == nil else { return }
        reading = Task { [weak self] in
            let configuration = await account.frontDoor.refresh()
            guard let self, !Task.isCancelled else { return }
            reading = nil
            use(configuration)
            await loadRooms()
        }
    }
    
    /// Without an address, nothing of Voice shows. A call goes on with the server it started with: see `callDidEnd`.
    private func use(_ configuration: VoiceServerConfiguration?) {
        guard let account, configuration != server?.configuration, server?.model.callPresented != true else { return }
        guard let configuration else {
            MXLog.info("Leveragers Voice: no Voice server for this account.")
            server = nil
            forgetRooms()
            return
        }
        
        let link = link(to: configuration, for: account)
        let model = CallModel(configuration: configuration, tokens: account.tokens, fetch: fetch, link: link)
        model.onCallEnded = { [weak self] ended in
            self?.callDidEnd(ended)
        }
        server = Server(configuration: configuration,
                        topicsClient: VoiceTopicsClient(configuration: configuration, tokens: account.tokens, fetch: link?.fetch ?? fetch),
                        model: model,
                        isLinked: link != nil)
        showRooms(VoiceAgentRoomsCache.load(from: defaults))
    }
    
    /// Where Voice has a Matrix account, the calls go through the chat server. The model and the rooms keep the link.
    private func link(to configuration: VoiceServerConfiguration, for account: Account) -> MatrixVoiceLink? {
        guard let voiceAccount = configuration.account, let deviceID = account.deviceID else { return nil }
        return MatrixVoiceLink(account: voiceAccount, deviceID: deviceID, server: configuration.server, channel: account.channel)
    }
    
    // MARK: - Rooms that can be called
    
    private func loadRooms() async {
        guard let topicsClient = server?.topicsClient else { return }
        
        let list: [VoiceTopic]
        do {
            list = try await topicsClient.refresh()
        } catch VoiceRequestError.forbidden {
            MXLog.info("Leveragers Voice: this account has no access to the agents.")
            list = []
        } catch {
            MXLog.warning("Leveragers Voice: rooms not fetched (\(error)).")
            return
        }
        
        guard server?.topicsClient === topicsClient else { return }
        let directory = context.agentDirectory()
        let rooms = list.map { topic in
            VoiceAgentRoom(roomID: topic.roomID,
                           name: agentName(roomID: topic.roomID, topic: topic, directory: directory),
                           agentName: topic.agentName)
        }
        VoiceAgentRoomsCache.save(rooms, to: defaults)
        showRooms(rooms)
    }
    
    private func showRooms(_ rooms: [VoiceAgentRoom]) {
        callState.callableRoomIDs = Set(rooms.map(\.roomID))
    }
    
    private func forgetRooms() {
        VoiceAgentRoomsCache.clear(defaults)
        showRooms([])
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
    
    // MARK: - The call
    
    func startCall(roomID: String) {
        guard let model = server?.model else { return }
        guard model.callPresented else {
            openCall(roomID: roomID)
            return
        }
        
        if model.roomID == roomID {
            showCall()
        } else {
            context.userIndicatorController?.submitIndicator(UserIndicator(title: LeveragersL10n.voiceCallButtonBusy(presentation.agentName),
                                                                           icon: \.voiceCallSolid))
        }
    }
    
    func showCall() {
        handleOverlay(.open)
    }
    
    private func openCall(roomID: String) {
        // The call of the account that was just left may still be closing.
        guard let server, !callState.isCallOpen else { return }
        
        let model = server.model
        let directory = context.agentDirectory()
        let topic = server.topicsClient.cached?.first { $0.roomID == roomID }
        let name = agentName(roomID: roomID, topic: topic, directory: directory)
        let avatarURL = directory?.agent(inRoomID: roomID, agentName: topic?.agentName)?.avatarURL
        
        NotificationCenter.default.post(name: .leveragersVoiceCallWillOpen, object: nil)
        
        presentation.reset(agentName: name)
        model.startCall(roomID: roomID, agentName: name, voice: settings.voice)
        guard model.callPresented else {
            MXLog.error("Leveragers Voice: the call didn't open.")
            return
        }
        
        callState.callOpened(roomID: roomID, needsSync: server.isLinked)
        if server.isLinked {
            followConnection(of: model)
        }
        handleOverlay(.open)
        
        let cachedAvatar = avatarURL.flatMap { directory?.cachedAvatar($0) }
        presentation.agentAvatar = cachedAvatar
        liveActivity.callStarted(model: model, agentName: name, avatar: cachedAvatar)
        
        guard cachedAvatar == nil, let avatarURL, let directory else { return }
        Task { [weak self] in
            let avatar = await directory.loadAvatar(avatarURL)
            guard let self, let avatar, model.callPresented, model.roomID == roomID else { return }
            presentation.agentAvatar = avatar
        }
    }
    
    private func followConnection(of model: CallModel) {
        guard model.callPresented else { return }
        withObservationTracking {
            _ = model.callPresented
            callState.callConnectionChanged(needsSync: model.connection != .disconnected)
        } onChange: { [weak self, weak model] in
            Task { @MainActor [weak self, weak model] in
                guard let self, let model else { return }
                followConnection(of: model)
            }
        }
    }
    
    private func callDidEnd(_ ended: CallModel.CallEnded) {
        MXLog.info("Leveragers Voice: call ended (\(ended.reason)).")
        callState.callClosed()
        liveActivity.callEnded()
        handleOverlay(.close)
        
        use(account?.frontDoor.current)
        Task { await loadRooms() }
    }
    
    // MARK: - Overlay
    
    private func handleOverlay(_ event: VoiceCallOverlayState.Event) {
        guard let next = overlayState.handling(event) else { return }
        let previous = overlayState
        overlayState = next
        let rootCoordinator = context.navigationRootCoordinator
        
        if next == .fullScreen {
            dismissElementSheets()
        }
        
        switch next {
        case .fullScreen where previous == .closed:
            guard let model = server?.model else { return }
            let coordinator = VoiceCallOverlayCoordinator(model: model,
                                                          presentation: presentation,
                                                          onMinimize: { [weak self] in self?.handleOverlay(.minimize) },
                                                          onExpand: { [weak self] in self?.handleOverlay(.expand) },
                                                          onHangUp: { [weak model] in model?.endCall() })
            overlayCoordinator = coordinator
            rootCoordinator.setOverlayCoordinator(coordinator, presentationMode: .fullScreen, animated: true) { [weak self, weak model] in
                self?.overlayWasRemoved(model: model)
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
    
    private func overlayWasRemoved(model: CallModel?) {
        guard overlayState != .closed else { return }
        MXLog.warning("Leveragers Voice: the call's overlay was replaced, hanging up.")
        overlayState = .closed
        overlayCoordinator = nil
        model?.endCall()
    }
    
    // MARK: - Element's sheets
    
    private func dismissElementSheets() {
        guard let root = context.window()?.rootViewController,
              let presented = root.presentedViewController,
              !presented.isBeingDismissed else { return }
        MXLog.info("Leveragers Voice: dismissing Element's sheets first.")
        root.dismiss(animated: true)
    }
}
