//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AnalyticsEvents
import Combine
import MatrixRustSDK
import SwiftUI

typealias CreateRoomScreenViewModelType = StateStoreViewModel<CreateRoomScreenViewState, CreateRoomScreenViewAction>

class CreateRoomScreenViewModel: CreateRoomScreenViewModelType, CreateRoomScreenViewModelProtocol {
    private let userSession: UserSessionProtocol
    private let mediaUploadingPreprocessor: MediaUploadingPreprocessor
    private let appMediator: AppMediatorProtocol
    private let analytics: AnalyticsServiceProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private var syncNameAndAlias = true
    /// Leveragers: how long the room's power levels are awaited before adding it to the space.
    var addToSpaceTimeout: Duration = .seconds(30)
    /// Leveragers: the pause before adding the room to the space again after a failure.
    var addToSpaceRetryDelay: Duration = .seconds(2)
    @CancellableTask private var checkAliasAvailabilityTask: Task<Void, Never>?
    @CancellableTask private var loadAgentOfferTask: Task<Void, Never>?
    
    private var actionsSubject: PassthroughSubject<CreateRoomScreenViewModelAction, Never> = .init()
    
    var actions: AnyPublisher<CreateRoomScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(isSpace: Bool,
         spaceSelectionMode: CreateRoomScreenSpaceSelectionMode,
         shouldShowCancelButton: Bool,
         userSession: UserSessionProtocol,
         appMediator: AppMediatorProtocol,
         analytics: AnalyticsServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol) {
        self.userSession = userSession
        mediaUploadingPreprocessor = MediaUploadingPreprocessor(userSettings: userSession.userSettings)
        self.analytics = analytics
        self.userIndicatorController = userIndicatorController
        self.appMediator = appMediator
        
        var selectedSpace: SpaceServiceRoom?
        let canSelectSpace: Bool
        var selectedAccessType = CreateRoomScreenAccessType.private
        switch spaceSelectionMode {
        case .editableSpacesList(let preSelectedSpace):
            canSelectSpace = true
            if let preSelectedSpace {
                selectedSpace = preSelectedSpace
                if preSelectedSpace.joinRule != .public {
                    selectedAccessType = .spaceMembers
                }
            }
        case .none:
            canSelectSpace = false
        }
        
        let bindings = CreateRoomScreenViewStateBindings(roomTopic: "",
                                                         selectedAccessType: selectedAccessType,
                                                         selectedSpace: selectedSpace)
        
        let viewState = CreateRoomScreenViewState(isSpace: isSpace,
                                                  shouldShowCancelButton: shouldShowCancelButton,
                                                  roomName: "",
                                                  serverName: userSession.clientProxy.userIDServerName ?? "",
                                                  isKnockingFeatureEnabled: userSession.userSettings.app.knockingEnabled,
                                                  canSelectSpace: canSelectSpace,
                                                  showsAccessOptions: isSpace || !userSession.userSettings.app.hasSimplifiedRoomCreation,
                                                  allowsNoSpace: isSpace || !userSession.userSettings.app.hasSimplifiedRoomCreation,
                                                  aliasLocalPart: roomAliasNameFromRoomDisplayName(roomName: ""),
                                                  isLoadingEditableSpaces: canSelectSpace,
                                                  bindings: bindings)
        
        super.init(initialViewState: userSession.userHooks.createRoomScreenHook.update(viewState),
                   mediaProvider: userSession.mediaProvider)
        
        setupBindings()
        
        if canSelectSpace {
            Task {
                state.editableSpaces = await userSession.clientProxy.spaceService.editableSpaces()
                
                if !state.showsAccessOptions, state.bindings.selectedSpace == nil {
                    state.bindings.selectedSpace = state.editableSpaces.first
                }
                state.isLoadingEditableSpaces = false
            }
        }
    }
    
    // MARK: - Public
    
    override func process(viewAction: CreateRoomScreenViewAction) {
        switch viewAction {
        case .dismiss:
            actionsSubject.send(.dismiss)
        case .createRoom:
            Task { await createRoom() }
        case .createRoomWithNewAgent:
            guard state.agentOffer?.canCreate == true else { return }
            state.bindings.agentChoice = .new
            Task {
                await createRoom()
                // Still here after a failure: the main agent answers again, as the screen shows no choice.
                state.bindings.agentChoice = state.agentOffer.map { .agent(name: $0.main.name) }
            }
        case .displayCameraPicker:
            guard appMediator.isCameraAvailable else {
                MXLog.info("Camera unavailable, not presenting the picker.")
                userIndicatorController.submitIndicator(UserIndicator(title: L10n.errorCameraUnavailable))
                return
            }
            actionsSubject.send(.displayCameraPicker)
        case .displayMediaPicker:
            actionsSubject.send(.displayMediaPicker)
        case .displayFilePicker:
            actionsSubject.send(.displayFilePicker)
        case .removeImage:
            state.avatarMediaInfo = nil
        case .updateAliasLocalPart(let aliasLocalPart):
            state.aliasLocalPart = aliasLocalPart.lowercased()
            // If this has been called this means that the user wants a custom address not necessarily reflecting the name
            // So we disable the two from syncing.
            syncNameAndAlias = false
        case .updateRoomName(let name):
            // Reset the syncing if the name is fully cancelled
            if name.isEmpty {
                syncNameAndAlias = true
            }
            state.roomName = name
            if syncNameAndAlias {
                state.aliasLocalPart = roomAliasNameFromRoomDisplayName(roomName: name)
            }
        }
    }
    
    func updateAvatar(fileURL: URL) {
        showLoadingIndicator()
        Task { [weak self] in
            guard let self else { return }
            do {
                guard case let .success(maxUploadSize) = await userSession.clientProxy.maxMediaUploadSize else {
                    MXLog.error("Failed to get max upload size")
                    state.bindings.alertInfo = .init(id: .unknown)
                    return
                }
                let mediaInfo = try await mediaUploadingPreprocessor.processMedia(at: fileURL, maxUploadSize: maxUploadSize).get()
                
                switch mediaInfo {
                case .image:
                    state.avatarMediaInfo = mediaInfo
                default:
                    break
                }
            } catch {
                state.bindings.alertInfo = .init(id: .failedProcessingMedia)
            }
            hideLoadingIndicator()
        }
    }
    
    // MARK: - Private
    
    private func setupBindings() {
        // Reset the state related to public rooms if the user choses the room to be empty
        context.$viewState
            .dropFirst()
            .map(\.roomAccessType)
            .filter(\.isVisibilityPrivate)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                state.aliasErrors = []
                state.aliasLocalPart = roomAliasNameFromRoomDisplayName(roomName: state.roomName)
                syncNameAndAlias = true
            }
            .store(in: &cancellables)
        
        context.$viewState
            .map(\.aliasLocalPart)
            .removeDuplicates()
            .debounce(for: 1, scheduler: DispatchQueue.main)
            .sink { [weak self] aliasLocalPart in
                guard let self else {
                    return
                }
                
                guard !state.roomAccessType.isVisibilityPrivate,
                      let canonicalAlias = String.makeCanonicalAlias(aliasLocalPart: aliasLocalPart,
                                                                     serverName: state.serverName) else {
                    // While is empty or private room we don't change or display the error
                    return
                }
                
                if !isRoomAliasFormatValid(alias: canonicalAlias) {
                    state.aliasErrors.insert(.invalidSymbols)
                    // If the alias is invalid we don't need to check for availability
                    state.aliasErrors.remove(.alreadyExists)
                    checkAliasAvailabilityTask = nil
                    return
                }
                
                state.aliasErrors.remove(.invalidSymbols)
                
                checkAliasAvailabilityTask = Task { [weak self] in
                    guard let self else {
                        return
                    }
                    
                    if case .success(false) = await self.userSession.clientProxy.isAliasAvailable(canonicalAlias) {
                        guard !Task.isCancelled else { return }
                        state.aliasErrors.insert(.alreadyExists)
                    } else {
                        guard !Task.isCancelled else { return }
                        state.aliasErrors.remove(.alreadyExists)
                    }
                }
            }
            .store(in: &cancellables)
        
        context.$viewState
            .map { AccessOptions(availableAccessTypes: $0.availableAccessTypes, selectedSpaceID: $0.bindings.selectedSpace?.id) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] accessOptions in
                self?.updateSelectedAccessType(availableAccessTypes: accessOptions.availableAccessTypes)
            }
            .store(in: &cancellables)
        
        context.$viewState
            .map(\.bindings.selectedSpace?.id)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] spaceID in
                self?.loadAgentOffer(spaceID: spaceID)
            }
            .store(in: &cancellables)
    }
    
    /// Leveragers: reads who can answer in a room of the selected space. Without a list the screen stays as it is.
    private func loadAgentOffer(spaceID: String?) {
        state.agentOffer = nil
        state.bindings.agentChoice = nil
        guard !state.isSpace, let spaceID else {
            loadAgentOfferTask = nil
            return
        }
        
        loadAgentOfferTask = Task { [weak self, clientProxy = userSession.clientProxy] in
            guard let offer = await clientProxy.agentOffer(inSpace: spaceID), !Task.isCancelled else { return }
            self?.state.agentOffer = offer
            self?.state.bindings.agentChoice = .agent(name: offer.main.name)
            
            let avatarURLs = await clientProxy.leveragersMemberAvatars(roomID: spaceID)
            guard !Task.isCancelled else { return }
            self?.state.agentOffer = offer.withAvatars(avatarURLs)
        }
    }
    
    private func updateSelectedAccessType(availableAccessTypes: [CreateRoomScreenAccessType]) {
        if !state.showsAccessOptions {
            // Leveragers: open to the members of the space, or invite only without one.
            state.bindings.selectedAccessType = state.bindings.selectedSpace == nil ? .private : .spaceMembers
        } else if !availableAccessTypes.contains(state.bindings.selectedAccessType) {
            state.bindings.selectedAccessType = .private
        }
    }
    
    private func createRoom() async {
        guard state.hasSpaceIfRequired else {
            MXLog.error("Not creating a room without a space.")
            return
        }
        
        defer {
            hideLoadingIndicator()
        }
        showLoadingIndicator()
        
        // Better to double check the errors also when trying to create the room
        if !state.roomAccessType.isVisibilityPrivate {
            guard let canonicalAlias = String.makeCanonicalAlias(aliasLocalPart: state.aliasLocalPart,
                                                                 serverName: state.serverName),
                isRoomAliasFormatValid(alias: canonicalAlias) else {
                state.aliasErrors = [.invalidSymbols]
                return
            }
            
            switch await userSession.clientProxy.isAliasAvailable(canonicalAlias) {
            case .success(true):
                break
            case .success(false):
                state.aliasErrors = [.alreadyExists]
                return
            case .failure:
                state.bindings.alertInfo = AlertInfo(id: .unknown)
                return
            }
        }
        
        let avatarURL: URL?
        if let media = state.avatarMediaInfo {
            switch await userSession.clientProxy.uploadMedia(media) {
            case .success(let url):
                avatarURL = URL(string: url)
            case .failure(let error):
                switch error {
                case .failedUploadingMedia(let errorKind):
                    switch errorKind {
                    case .tooLarge:
                        state.bindings.alertInfo = AlertInfo(id: .fileTooLarge)
                    default:
                        state.bindings.alertInfo = AlertInfo(id: .failedUploadingMedia)
                    }
                case .invalidMedia:
                    state.bindings.alertInfo = AlertInfo(id: .mediaFileError)
                default:
                    state.bindings.alertInfo = AlertInfo(id: .unknown)
                }
                
                return
            }
        } else {
            avatarURL = nil
        }
        
        // Leveragers: kept as they are now, the screen may change while the room is being created.
        let agentRequest = makeAgentRequest()
        let roomName = agentRequest?.isUnnamed == true ? LeveragersL10n.roomAgentUnnamedRoom : state.roomName
        
        // Leveragers: the topic isn't shown with the list of agents.
        let topic = state.bindings.roomTopic.isBlank || agentRequest != nil ? nil : state.bindings.roomTopic
        let aliasLocalPart = state.roomAccessType.isVisibilityPrivate ? nil : state.aliasLocalPart
        
        // The invite users screen is shown next so we don't need to invite anyone right now.
        let parameters: CreateRoomParameters = if state.isSpace {
            .space(name: state.roomName,
                   topic: topic,
                   accessType: state.roomAccessType,
                   avatarURL: avatarURL,
                   aliasLocalPart: aliasLocalPart)
        } else {
            .room(name: roomName,
                  topic: topic,
                  accessType: state.roomAccessType,
                  avatarURL: avatarURL,
                  aliasLocalPart: aliasLocalPart)
        }
        
        switch await userSession.clientProxy.createRoom(userSession.userHooks.createRoomScreenHook.update(parameters)) {
        case .success(let roomID):
            guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
                state.bindings.alertInfo = AlertInfo(id: .failedCreatingRoom,
                                                     title: L10n.commonError,
                                                     message: L10n.screenStartChatErrorStartingChat)
                return
            }
            analytics.trackCreatedRoom(isDM: false, joinRule: .init(accessType: state.roomAccessType))
            
            var spaceRoomListProxy: SpaceRoomListProxyProtocol?
            if state.isSpace {
                switch await userSession.clientProxy.spaceService.spaceRoomList(spaceID: roomID) {
                case .success(let value):
                    spaceRoomListProxy = value
                case .failure:
                    MXLog.error("Failed to get space room list for newly created space with id: \(roomID)")
                    userIndicatorController.submitIndicator(.init(title: L10n.errorUnknown))
                }
            }
            
            if let spaceID = state.bindings.selectedSpace?.id, await !addRoomToSpace(roomProxy: roomProxy, spaceID: spaceID, agentRequest: agentRequest) {
                // Leveragers: a room outside of every space is out of reach, so it's left rather than kept.
                await leaveRoomNotAddedToSpace(roomProxy: roomProxy, spaceID: spaceID)
                return
            }
            
            if agentRequest != nil {
                actionsSubject.send(.createdRoomWithAgent(roomID: roomID))
            } else {
                actionsSubject.send(.createdRoom(roomProxy, spaceRoomListProxy))
            }
        case .failure:
            state.bindings.alertInfo = AlertInfo(id: .failedCreatingRoom,
                                                 title: L10n.commonError,
                                                 message: L10n.screenStartChatErrorStartingChat)
        }
    }
    
    private func makeAgentRequest() -> AgentRequest? {
        guard state.bindings.selectedSpace != nil, let offer = state.agentOffer, let choice = state.bindings.agentChoice else { return nil }
        return AgentRequest(offer: offer, choice: choice, isUnnamed: state.roomName.isBlank)
    }
    
    /// Adds the room to the space, trying again after a failure, and returns whether it worked.
    private func addRoomToSpace(roomProxy: JoinedRoomProxyProtocol, spaceID: String, agentRequest: AgentRequest?) async -> Bool {
        if let agentRequest {
            return await addRoomToSpace(roomID: roomProxy.id, spaceID: spaceID, agentRequest: agentRequest)
        }
        
        roomProxy.subscribeToRoomInfoUpdates()
        let runner = ExpiringTaskRunner { @MainActor in
            // Necessary to build the room cache so that the space can be added as a parent.
            _ = await roomProxy.infoPublisher.values.first { @Sendable in $0.powerLevels != nil }
        }
        
        do {
            try await runner.run(timeout: addToSpaceTimeout)
        } catch {
            // Leveragers: the power levels may still arrive while trying, so the attempts go ahead.
            MXLog.error("Timed out waiting for power levels to load for room with id: \(roomProxy.id)")
        }
        
        return await retryingAddToSpace(roomID: roomProxy.id, spaceID: spaceID) { [userSession] in
            await userSession.clientProxy.spaceService.addChild(roomProxy.id, to: spaceID).isSuccess
        }
    }
    
    /// Leveragers: adds the room to the space with the chosen agent, writing the events that `addChild` would.
    ///
    /// Our server sends an agent in as soon as it sees the first one, so the choice has to be in it from the start:
    /// the SDK can't write it, and calling it afterwards would erase it.
    private func addRoomToSpace(roomID: String, spaceID: String, agentRequest: AgentRequest) async -> Bool {
        let clientProxy = userSession.clientProxy
        guard let serverName = clientProxy.userIDServerName,
              let childContent = RoomAgentRequest.childContent(choice: agentRequest.choice, isUnnamed: agentRequest.isUnnamed, serverName: serverName),
              let parentContent = RoomAgentRequest.parentContent(serverName: serverName),
              await retryingAddToSpace(roomID: roomID, spaceID: spaceID, {
                  await clientProxy.leveragersSendStateEvent(roomID: spaceID,
                                                             eventType: RoomAgentRequest.spaceChildEventType,
                                                             stateKey: roomID,
                                                             contentJSON: childContent).isSuccess
              }) else { return false }
        let request = RoomAgentRequest(spaceID: spaceID, choice: agentRequest.choice, knownSince: Date())
        
        guard await retryingAddToSpace(roomID: roomID, spaceID: spaceID, {
            await clientProxy.leveragersSendStateEvent(roomID: roomID,
                                                       eventType: RoomAgentRequest.spaceParentEventType,
                                                       stateKey: spaceID,
                                                       contentJSON: parentContent).isSuccess
        }) else { return false }
        
        clientProxy.roomAgentStore[roomID] = .request(request, agentRequest.offer)
        return true
    }
    
    private func retryingAddToSpace(roomID: String, spaceID: String, _ body: () async -> Bool) async -> Bool {
        for attempt in 1...Self.addToSpaceAttempts {
            if await body() {
                return true
            }
            MXLog.error("Failed to add the created room with id: \(roomID) to the space with id: \(spaceID), attempt \(attempt)")
            if attempt < Self.addToSpaceAttempts {
                try? await Task.sleep(for: addToSpaceRetryDelay)
            }
        }
        return false
    }
    
    private static let addToSpaceAttempts = 3
    
    /// Leveragers: leaves a room that couldn't be added to its space, and says so.
    ///
    /// The SDK writes the space's side first (`m.space.child`), then the room's: a failure on the second leaves
    /// the room listed in the space. It's taken out of the space before leaving, rather than leaving every member
    /// of the space a room nobody is in. Failing to leave too (most likely a lost connection, as for the attempts
    /// above) gets its own message, as the room then still exists.
    private func leaveRoomNotAddedToSpace(roomProxy: JoinedRoomProxyProtocol, spaceID: String) async {
        if case .failure = await userSession.clientProxy.spaceService.removeChild(roomProxy.id, from: spaceID) {
            MXLog.info("Couldn't take the room with id: \(roomProxy.id) out of the space with id: \(spaceID), most likely as it wasn't in it")
        }
        
        var hasLeft = false
        for attempt in 1...Self.addToSpaceAttempts {
            if case .success = await roomProxy.leaveRoom() {
                hasLeft = true
                break
            }
            MXLog.error("Failed to leave the room with id: \(roomProxy.id) outside of any space, attempt \(attempt)")
            if attempt < Self.addToSpaceAttempts {
                try? await Task.sleep(for: addToSpaceRetryDelay)
            }
        }
        
        state.bindings.alertInfo = AlertInfo(id: .failedAddingRoomToSpace,
                                             title: L10n.commonError,
                                             message: hasLeft ? LeveragersL10n.createRoomErrorAddingToSpace : LeveragersL10n.createRoomErrorLeavingRoomOutsideSpace)
    }
    
    // MARK: Loading indicator
    
    private static let loadingIndicatorIdentifier = "\(CreateRoomScreenViewModel.self)-Loading"
    
    private func showLoadingIndicator() {
        userIndicatorController.submitIndicator(UserIndicator(id: Self.loadingIndicatorIdentifier,
                                                              type: .modal(progress: .indeterminate, interactiveDismissDisabled: true, allowsInteraction: false),
                                                              title: L10n.commonLoading,
                                                              persistent: true))
    }
    
    private func hideLoadingIndicator() {
        userIndicatorController.retractIndicatorWithId(Self.loadingIndicatorIdentifier)
    }
}

/// Leveragers: who was chosen to answer in the room being created.
private struct AgentRequest {
    let offer: AgentOffer
    let choice: AgentChoice
    let isUnnamed: Bool
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self {
            true
        } else {
            false
        }
    }
}

/// What decides the selected access type: the options on offer, and the space for a simplified room creation.
private struct AccessOptions: Equatable {
    let availableAccessTypes: [CreateRoomScreenAccessType]
    let selectedSpaceID: String?
}

private extension AnalyticsEvent.CreatedRoom.JoinRule {
    init(accessType: CreateRoomAccessType) {
        self = switch accessType {
        case .public: .Public
        case .spaceMembers: .Restricted
        case .askToJoinWithSpaceMembers: .KnockRestricted
        case .askToJoin: .Knock
        case .private: .Invite
        }
    }
}
