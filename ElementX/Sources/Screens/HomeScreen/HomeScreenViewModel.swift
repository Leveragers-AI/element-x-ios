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

typealias HomeScreenViewModelType = StateStoreViewModel<HomeScreenViewState, HomeScreenViewAction>

class HomeScreenViewModel: HomeScreenViewModelType, HomeScreenViewModelProtocol {
    private let userSession: UserSessionProtocol
    private let availableSessionsPublisher: CurrentValuePublisher<[UserSessionDetails], Never>
    private let spaceFilterSubject: CurrentValueSubject<SpaceServiceFilter?, Never>
    /// Leveragers: the sections created in Element Web, refreshed when the screen appears and when rooms are added or removed.
    private var webRoomListSections: WebRoomListSections
    private var webRoomListSectionsLoadDate: Date?
    private var isLoadingWebRoomListSections = false
    /// A load asked for while another one was running: `true` for the new rooms only, `false` for every room.
    private var pendingWebRoomListSectionsLoad: Bool?
    /// Whether the sections were read with the rooms known, so that the list can be grouped without the wrong sections.
    private var hasKnownWebRoomListSections: Bool
    private var hasStoppedWaitingForWebRoomListSections = false
    private var webRoomListSectionsWaitTask: Task<Void, Never>?
    /// Leveragers: the rooms listed before a search, shown again as soon as it closes, until the full list is back.
    private var roomListSearchTransition = RoomListSearchTransition.none
    /// Leveragers: Element X's search screen, whose results show in the room list as there is no search tab.
    private var messageSearchViewModel: SearchScreenViewModel?
    private let analyticsService: AnalyticsServiceProtocol
    private let userSettings: UserSettings
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private let roomSummaryProvider: RoomSummaryProviderProtocol?
    private let agentsAtWork: AgentsAtWork
    
    private var actionsSubject: PassthroughSubject<HomeScreenViewModelAction, Never> = .init()
    var actions: AnyPublisher<HomeScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    // swiftlint:disable:next function_body_length
    init(userSession: UserSessionProtocol,
         availableSessionsPublisher: CurrentValuePublisher<[UserSessionDetails], Never>,
         selectedRoomPublisher: CurrentValuePublisher<String?, Never>,
         analyticsService: AnalyticsServiceProtocol,
         bugReportService: BugReportServiceProtocol,
         userIndicatorController: UserIndicatorControllerProtocol) {
        self.userSession = userSession
        self.availableSessionsPublisher = availableSessionsPublisher
        self.analyticsService = analyticsService
        userSettings = userSession.userSettings
        self.userIndicatorController = userIndicatorController
        
        spaceFilterSubject = CurrentValueSubject<SpaceServiceFilter?, Never>(nil)
        
        roomSummaryProvider = userSession.clientProxy.roomSummaryProvider
        let stepLineSwitch = StepLineSwitch.shared(for: userSession)
        agentsAtWork = AgentsAtWork { await stepLineSwitch.mainAgent() }
        
        let storedWebRoomListSections = userSettings.account.webRoomListSectionsData.flatMap { try? JSONDecoder().decode(WebRoomListSections.self, from: $0) }
        webRoomListSections = storedWebRoomListSections ?? .empty
        hasKnownWebRoomListSections = storedWebRoomListSections != nil
        
        super.init(initialViewState: .init(userProfile: userSession.clientProxy.userProfilePublisher.value,
                                           bindings: .init(filtersState: .init(userSettings: userSession.userSettings))),
                   mediaProvider: userSession.mediaProvider)
        
        configureHomeScreenLayout()
        
        userSession.clientProxy.userProfilePublisher
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.userProfile, on: self)
            .store(in: &cancellables)
        
        availableSessionsPublisher
            .weakAssign(to: \.state.availableSessions, on: self)
            .store(in: &cancellables)
        
        // Leveragers: no "Set up recovery" banner while recovery is set up silently (SilentRecoverySetup.swift).
        SilentRecoverySetup.securityStateForBanner(of: userSession)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] securityState in
                guard let self else { return }
                
                // Leveragers: nothing is asked. Turned off, recovery is set up silently.
                guard !userSettings.app.hidesRecoveryKey else {
                    if securityState.recoveryState == .incomplete {
                        MXLog.warning("Leveragers: this device doesn't hold all the secrets of the account's recovery.")
                    }
                    return
                }
                
                switch securityState.recoveryState {
                case .disabled:
                    if !state.securityBannerMode.isDismissed {
                        state.securityBannerMode = .show(.setUpRecovery)
                    }
                case .incomplete:
                    state.securityBannerMode = .show(.recoveryOutOfSync)
                default:
                    state.securityBannerMode = .none
                }
            }
            .store(in: &cancellables)
        
        userSession.sessionSecurityStatePublisher
            .receive(on: DispatchQueue.main)
            .filter { state in
                state.verificationState != .unknown
                    && state.recoveryState != .settingUp
                    && state.recoveryState != .unknown
            }
            .sink { [weak self] state in
                guard let self else { return }
                
                self.analyticsService.updateUserProperties(AnalyticsEvent.newVerificationStateUserProperty(verificationState: state.verificationState, recoveryState: state.recoveryState))
                self.analyticsService.trackSessionSecurityState(state)
            }
            .store(in: &cancellables)
        
        userSession.clientProxy.spaceService.spaceFilterPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] filters in
                guard let self else { return }
                
                updateSpaceFilters(with: filters)
                
                if let selectedSpaceFilter = spaceFilterSubject.value,
                   !filters.contains(selectedSpaceFilter) {
                    // Clear the spaces filter if the space has been left.
                    spaceFilterSubject.send(nil)
                }
            }
            .store(in: &cancellables)
        
        selectedRoomPublisher
            .weakAssign(to: \.state.selectedRoomID, on: self)
            .store(in: &cancellables)
        
        userSettings.account.showAllRoomListActivityPublisher
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.updateRooms()
            }
            .store(in: &cancellables)
        
        userSettings.account.seenInvitesPublisher
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.updateRooms()
            }
            .store(in: &cancellables)
        
        setupInvitesSubscription()
        setupAgentsAtWork()
        
        userSettings.app.hasSeenNewSoundBannerPublisher
            .sink { [weak self] hasSeenNewSoundBanner in
                self?.state.shouldShowNewSoundBanner = !hasSeenNewSoundBanner
            }
            .store(in: &cancellables)
        
        availableSessionsPublisher
            .combineLatest(userSettings.app.hasSeenMultiAccountGestureBannerPublisher)
            .map { sessions, hasSeenMultiAccountGestureBanner in sessions.count > 1 && !hasSeenMultiAccountGestureBanner }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.shouldShowMultiAccountGestureBanner, on: self)
            .store(in: &cancellables)
        
        userSession.clientProxy.hideInviteAvatarsPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.hideInviteAvatars, on: self)
            .store(in: &cancellables)
        
        spaceFilterSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] spaceFilter in
                self?.selectSpaceFilter(spaceFilter)
            }
            .store(in: &cancellables)
        
        bugReportService.lastCrashEventIDSubject
            .compactMap { $0 }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.presentCrashedLastRunAlert()
            }
            .store(in: &cancellables)
        
        Task {
            state.reportRoomEnabled = await userSession.clientProxy.isReportRoomSupported
        }
        
        let isSearchFieldFocused = context.$viewState.map(\.bindings.isSearchFieldFocused)
        let searchQuery = context.$viewState.map(\.bindings.searchQuery)
        let activeFilters = context.$viewState.map(\.bindings.filtersState.activeFilters)
        isSearchFieldFocused
            .combineLatest(searchQuery, activeFilters, spaceFilterSubject)
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] isSearchFieldFocused, _, _, _ in
                guard let self else { return }
                // isSearchFieldFocused` is sometimes turning to true after cancelling the search. So to be extra sure we are updating the values correctly we read them directly in the next run loop, and we add a small delay if the value has changed
                let delay = isSearchFieldFocused == self.context.viewState.bindings.isSearchFieldFocused ? 0.0 : 0.05
                if !isSearchFieldFocused, case .searching(let roomsBeforeSearch) = self.roomListSearchTransition {
                    // Otherwise the search results, or an empty list, show until the room list is filtered again.
                    self.roomListSearchTransition = .leaving(roomsBeforeSearch: roomsBeforeSearch, hasRequestedFullList: false)
                    self.updateRooms()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self.updateFilter()
                }
            }
            .store(in: &cancellables)
        
        setupRoomListSubscriptions()
        setupWebRoomListSectionsSubscription()
        setupMessageSearchSubscription()
        
        updateRooms()
        
        if let roomSummaryProvider {
            updateRoomListMode(with: roomSummaryProvider.statePublisher.value,
                               hasRooms: !roomSummaryProvider.roomListPublisher.value.isEmpty)
        }
        
        // Fall back to the skeletons if the cached rooms take too long to publish.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, state.roomListMode == .awaitingCachedRooms else { return }
            state.roomListMode = .skeletons
        }
    }
    
    // MARK: - Public
    
    // swiftlint:disable:next function_body_length
    override func process(viewAction: HomeScreenViewAction) {
        switch viewAction {
        case .selectRoom(let roomIdentifier):
            actionsSubject.send(.presentRoom(roomIdentifier: roomIdentifier))
        case .detachRoom(let roomIdentifier):
            actionsSubject.send(.detachRoom(roomIdentifier: roomIdentifier))
        case .showRoomDetails(let roomIdentifier):
            actionsSubject.send(.presentRoomDetails(roomIdentifier: roomIdentifier))
        case .leaveRoom(let roomIdentifier):
            startLeaveRoomProcess(roomID: roomIdentifier)
        case .confirmLeaveRoom(let roomIdentifier):
            Task { await leaveRoom(roomID: roomIdentifier) }
        case .reportRoom(let roomIdentifier):
            actionsSubject.send(.presentReportRoom(roomIdentifier: roomIdentifier))
        case .avatarAction(.showSettings):
            actionsSubject.send(.presentSettingsScreen)
        case .avatarAction(.switchAccount(let userID)):
            userSettings.app.hasSeenMultiAccountGestureBanner = true
            actionsSubject.send(.switchAccount(userID: userID))
        case .setupRecovery, .confirmRecoveryKey:
            actionsSubject.send(.presentRecoveryKeyScreen)
        case .resetEncryption:
            guard AppSettings.offersIdentityReset else { return }
            actionsSubject.send(.presentEncryptionResetScreen)
        case .skipRecoveryKeyConfirmation:
            state.securityBannerMode = .dismissed
        case .dismissNewSoundBanner:
            userSettings.app.hasSeenNewSoundBanner = true
        case .dismissMultiAccountGestureBanner:
            userSettings.app.hasSeenMultiAccountGestureBanner = true
        case .screenAppeared:
            // Use a task otherwise the presentation isn't animated.
            Task { presentMultiAccountAnnouncementIfNeeded() }
            if userSettings.app.hasSimplifiedHomeScreen {
                Task { await loadWebRoomListSections() }
            }
        case .multiAccountAnnouncementAppeared:
            MXLog.info("The multi-account announcement has been seen.")
            userSettings.app.hasSeenMultiAccountAnnouncement = true
        case .dismissMultiAccountAnnouncement:
            state.bindings.isPresentingMultiAccountAnnouncement = false
        case .addAccount:
            state.bindings.isPresentingMultiAccountAnnouncement = false
            actionsSubject.send(.addAccount)
        case .updateVisibleItemRange(let range):
            roomSummaryProvider?.updateVisibleRange(range)
        case .toggleSection(let kind):
            toggleSection(kind)
        case .startChat:
            actionsSubject.send(.presentStartChatScreen)
        case .selectSpaceFilter(let spaceFilter):
            userSettings.app.homeScreenSpaceID = spaceFilter.id
            spaceFilterSubject.send(spaceFilter)
        case .spaceFilters:
            if spaceFilterSubject.value != nil {
                spaceFilterSubject.send(nil)
            } else {
                state.bindings.spaceFiltersViewModel = ChatsSpaceFiltersScreenViewModel(spaceService: userSession.clientProxy.spaceService,
                                                                                        mediaProvider: userSession.mediaProvider)
                
                state.bindings.spaceFiltersViewModel?.actionsPublisher.sink { [weak self] action in
                    guard let self else { return }
                    
                    switch action {
                    case .confirm(let spaceServiceFilter):
                        spaceFilterSubject.send(spaceServiceFilter)
                        state.bindings.spaceFiltersViewModel = nil
                    case .cancel:
                        state.bindings.spaceFiltersViewModel = nil
                    }
                }
                .store(in: &cancellables)
            }
        case .markRoomAsUnread(let roomIdentifier):
            Task {
                guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomIdentifier) else {
                    MXLog.error("Failed retrieving room for identifier: \(roomIdentifier)")
                    return
                }
                
                switch await roomProxy.flagAsUnread(true) {
                case .success:
                    analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuUnreadToggle)
                case .failure(let error):
                    MXLog.error("Failed marking room \(roomIdentifier) as unread with error: \(error)")
                }
            }
        case .markRoomAsRead(let roomIdentifier):
            Task {
                guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomIdentifier) else {
                    MXLog.error("Failed retrieving room for identifier: \(roomIdentifier)")
                    return
                }
                
                switch await roomProxy.flagAsUnread(false) {
                case .success:
                    analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuUnreadToggle)
                    
                    if case .failure(let error) = await roomProxy.markAsRead(receiptType: userSettings.account.sharePresence ? .read : .readPrivate) {
                        MXLog.error("Failed marking room \(roomIdentifier) as read with error: \(error)")
                    }
                case .failure(let error):
                    MXLog.error("Failed flagging room \(roomIdentifier) as read with error: \(error)")
                }
            }
        case .markRoomAsFavourite(let roomIdentifier, let isFavourite):
            Task {
                await markRoomAsFavourite(roomIdentifier, isFavourite: isFavourite)
            }
        case .acceptInvite(let roomIdentifier):
            Task {
                await acceptInvite(roomID: roomIdentifier)
            }
        case .declineInvite(let roomIdentifier):
            Task { await showDeclineInviteConfirmationAlert(roomID: roomIdentifier) }
        }
    }
    
    private func presentCrashedLastRunAlert() {
        guard userSettings.account.bugReportRageshakeConfiguration.publisher.value.isEnabled else { return }
        
        // Delay setting the alert otherwise it automatically gets dismissed. Same as the force logout one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            state.bindings.alertInfo = AlertInfo(id: UUID(),
                                                 title: L10n.crashDetectionDialogContent(InfoPlistReader.main.bundleDisplayName),
                                                 primaryButton: .init(title: L10n.actionNo, action: nil),
                                                 secondaryButton: .init(title: L10n.actionYes) { [weak self] in
                                                     self?.actionsSubject.send(.presentFeedbackScreen)
                                                 })
        }
    }
    
    // MARK: - Private
    
    private func updateFilter() {
        if state.shouldHideRoomList {
            roomSummaryProvider?.setFilter(.excludeAll)
        } else if state.bindings.isSearchFieldFocused {
            if userSettings.app.hasSimplifiedHomeScreen {
                switch roomListSearchTransition {
                case .none:
                    roomListSearchTransition = .searching(roomsBeforeSearch: roomSummaryProvider?.roomListPublisher.value ?? [])
                case .leaving(let roomsBeforeSearch, _):
                    roomListSearchTransition = .searching(roomsBeforeSearch: roomsBeforeSearch)
                case .searching:
                    break
                }
            }
            roomSummaryProvider?.setFilter(.search(query: state.bindings.searchQuery))
        } else if let spaceFilter = spaceFilterSubject.value, !userSettings.app.hasSimplifiedHomeScreen {
            roomSummaryProvider?.setFilter(.rooms(roomsIDs: spaceFilter.descendants,
                                                  filters: state.bindings.filtersState.activeFilters.set))
        } else {
            roomSummaryProvider?.setFilter(.all(filters: state.bindings.filtersState.activeFilters.set))
        }
        
        if case .leaving(let roomsBeforeSearch, false) = roomListSearchTransition {
            roomListSearchTransition = .leaving(roomsBeforeSearch: roomsBeforeSearch, hasRequestedFullList: true)
            // Don't hold on to the old rooms if the room list doesn't publish.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, case .leaving = roomListSearchTransition else { return }
                roomListSearchTransition = .none
                updateRooms()
            }
        }
    }
    
    private func setupMessageSearchSubscription() {
        guard userSettings.app.hasSimplifiedHomeScreen else { return }
        
        context.$viewState
            .map(\.bindings)
            .removeDuplicates { $0.isSearchFieldFocused == $1.isSearchFieldFocused && $0.searchQuery == $1.searchQuery && $0.searchMode == $1.searchMode }
            // The view state publishes before it changes.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateMessageSearch()
            }
            .store(in: &cancellables)
    }
    
    private func updateMessageSearch() {
        guard state.bindings.isSearchFieldFocused else {
            messageSearchViewModel?.context.searchQuery = ""
            if state.bindings.searchMode != .rooms {
                state.bindings.searchMode = .rooms
            }
            return
        }
        
        let messageSearchViewModel = messageSearchViewModel ?? makeMessageSearchViewModel()
        if state.bindings.searchMode == .messages {
            messageSearchViewModel.context.searchQuery = state.bindings.searchQuery
        }
    }
    
    // Made when a search opens rather than on launch: it starts loading the history to search through.
    private func makeMessageSearchViewModel() -> SearchScreenViewModel {
        let viewModel = SearchScreenViewModel(roomSummaryProvider: userSession.clientProxy.globalSearchSummaryProvider,
                                              userSession: userSession,
                                              userIndicatorController: userIndicatorController,
                                              initialSearchMode: .messages)
        viewModel.actionsPublisher
            .sink { [weak self] action in
                guard case .presentRoom(let roomID, .some(let eventID)) = action else { return }
                self?.actionsSubject.send(.presentEvent(eventID: eventID, roomID: roomID))
            }
            .store(in: &cancellables)
        
        messageSearchViewModel = viewModel
        state.messageSearch = viewModel.context
        return viewModel
    }
    
    private func setupRoomListSubscriptions() {
        guard let roomSummaryProvider else {
            MXLog.error("Room summary provider unavailable")
            return
        }
        
        // Combined so that the mode and the rooms are always updated from the same pair of
        // values: the state can report loaded before the first summaries have published and
        // flipping to .rooms then would flash an empty list.
        roomSummaryProvider.statePublisher
            .combineLatest(roomSummaryProvider.roomListPublisher)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state, rooms in
                guard let self else { return }
                
                if case .leaving(_, true) = roomListSearchTransition {
                    roomListSearchTransition = .none
                }
                updateRooms()
                updateRoomListMode(with: state, hasRooms: !rooms.isEmpty)
            }
            .store(in: &cancellables)
    }
    
    private func setupInvitesSubscription() {
        // The main room list is filtered and paginated so the invites are looked up in the static one.
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .combineLatest(userSettings.app.prominentInvitesFilterEnabledPublisher, spaceFilterSubject)
            .map { rooms, isEnabled, spaceFilter -> Bool? in
                guard isEnabled else { return nil }
                return rooms
                    .filter { $0.joinRequestType?.isInvite == true }
                    .contains { spaceFilter?.descendants.contains($0.id) ?? true }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .weakAssign(to: \.state.bindings.filtersState.hasInvites, on: self)
            .store(in: &cancellables)
    }
    
    private func updateRoomListMode(with roomSummaryProviderState: RoomSummaryProviderState, hasRooms: Bool) {
        let isFiltering = state.bindings.filtersState.isFiltering || state.selectedSpaceFilter != nil || state.bindings.isSearchFieldFocused
        
        var roomListMode: HomeScreenRoomListMode = if !roomSummaryProviderState.isLoaded {
            .skeletons // Still loading.
        } else if roomSummaryProviderState.totalNumberOfRooms == 0 {
            .empty // Loaded, there are no rooms at all.
        } else if hasRooms || isFiltering {
            .rooms // Loaded and the summaries have published (or filtered down to nothing).
        } else if state.roomListMode == .skeletons || state.roomListMode == .awaitingCachedRooms {
            state.roomListMode // Loaded but nothing published yet, flipping to .rooms would flash an empty list.
        } else {
            .rooms
        }
        
        if roomListMode == .rooms, !isFiltering, isWaitingForWebRoomListSections {
            roomListMode = .skeletons
        }
        
        guard roomListMode != state.roomListMode else {
            return
        }
        
        if roomListMode == .rooms, state.roomListMode == .skeletons || state.roomListMode == .awaitingCachedRooms {
            analyticsService.signpost.finishTransaction(.cachedRoomList)
        }
        
        state.roomListMode = roomListMode
        
        MXLog.info("Received room summary provider update, setting view room list mode to \"\(state.roomListMode)\"")
        // Delay user profile detail loading until after the initial room list loads
        if roomListMode == .rooms {
            Task {
                await self.userSession.clientProxy.loadUserProfileIfNeeded()
            }
        }
    }
    
    /// Leveragers: every room is followed, whatever the search or the filters show.
    private func setupAgentsAtWork() {
        userSession.clientProxy.staticRoomSummaryProvider.roomListPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.agentsAtWork.update(with: $0) }
            .store(in: &cancellables)
        
        agentsAtWork.namesPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateRooms() }
            .store(in: &cancellables)
    }
    
    private func updateRooms() {
        guard let roomSummaryProvider else {
            MXLog.error("Room summary provider unavailable")
            return
        }
        
        var rooms = [HomeScreenRoom]()
        let seenInvites = userSettings.account.seenInvites
        
        let summaries = if case .leaving(let roomsBeforeSearch, _) = roomListSearchTransition {
            roomsBeforeSearch
        } else {
            roomSummaryProvider.roomListPublisher.value
        }
        
        for summary in summaries {
            var room = HomeScreenRoom(summary: summary,
                                      showAllActivity: userSettings.account.showAllRoomListActivity,
                                      seenInvites: seenInvites)
            room.workingAgentName = agentsAtWork.namesPublisher.value[summary.id]
            rooms.append(room)
        }
        
        if userSettings.app.hasSimplifiedHomeScreen {
            // A search looks through every space, to find any room or conversation.
            let spaceFilter = state.bindings.isSearchFieldFocused ? nil : spaceFilterSubject.value
            let sections = HomeScreenRoomSection.sections(from: rooms, in: spaceFilter, webSections: webRoomListSections)
            state.roomSections = sections
            state.rooms = sections.flatMap(\.rooms)
            // A search shows every result.
            let collapsedKeys = state.bindings.isSearchFieldFocused ? [] : userSettings.account.collapsedRoomListSections
            state.collapsedSections = Set(sections.map(\.kind).filter { collapsedKeys.contains(collapseKey(for: $0)) })
        } else {
            state.rooms = rooms
        }
    }
    
    /// Leveragers: collapses or expands a section, remembered on this device for the space shown.
    private func toggleSection(_ kind: HomeScreenRoomSection.Kind) {
        let key = collapseKey(for: kind)
        var collapsedKeys = userSettings.account.collapsedRoomListSections
        if collapsedKeys.remove(key) == nil {
            collapsedKeys.insert(key)
        }
        userSettings.account.collapsedRoomListSections = collapsedKeys
        
        if state.collapsedSections.remove(kind) == nil {
            state.collapsedSections.insert(kind)
        }
    }
    
    private func collapseKey(for kind: HomeScreenRoomSection.Kind) -> String {
        let spaceID = spaceFilterSubject.value?.room.id ?? "home"
        return "\(spaceID)|\(HomeScreenRoomSection(kind: kind, rooms: []).tag)"
    }
    
    private func updateSpaceFilters(with filters: [SpaceServiceFilter]) {
        if userSettings.app.hasSimplifiedHomeScreen {
            state.shouldShowSpaceFilters = false
            updateSpaceMenu(with: filters)
        } else {
            state.shouldShowSpaceFilters = !filters.isEmpty
        }
    }
    
    private func selectSpaceFilter(_ spaceFilter: SpaceServiceFilter?) {
        state.selectedSpaceFilter = spaceFilter
        // The sectioned list filters by space itself.
        if userSettings.app.hasSimplifiedHomeScreen {
            updateRooms()
        }
    }
    
    /// Leveragers: the simplified home screen has no filters nor search tab, so it keeps the room list search.
    private func configureHomeScreenLayout() {
        let isSimplified = userSettings.app.hasSimplifiedHomeScreen
        state.isRoomListSearchEnabled = isSimplified || !userSettings.app.globalSearchEnabled
        state.areFiltersEnabled = !isSimplified
        state.hasSimplifiedHeader = isSimplified
    }
    
    /// Leveragers: on the first launch, the rooms wait for Element Web's sections rather than showing up in the wrong ones.
    private var isWaitingForWebRoomListSections: Bool {
        guard userSettings.app.hasSimplifiedHomeScreen, !hasKnownWebRoomListSections, !hasStoppedWaitingForWebRoomListSections else {
            return false
        }
        
        stopWaitingForWebRoomListSectionsLater()
        return true
    }
    
    // A slow or failing homeserver mustn't hide the rooms for long.
    private func stopWaitingForWebRoomListSectionsLater() {
        guard webRoomListSectionsWaitTask == nil else { return }
        webRoomListSectionsWaitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, !Task.isCancelled else { return }
            hasStoppedWaitingForWebRoomListSections = true
            refreshRoomListMode()
        }
    }
    
    private func refreshRoomListMode() {
        guard let roomSummaryProvider else { return }
        updateRoomListMode(with: roomSummaryProvider.statePublisher.value,
                           hasRooms: !roomSummaryProvider.roomListPublisher.value.isEmpty)
    }
    
    /// Reads the sections again once the rooms settle: Element Web's settings arrive with the first sync, and a new room needs its section.
    private func setupWebRoomListSectionsSubscription() {
        guard userSettings.app.hasSimplifiedHomeScreen, let roomSummaryProvider else { return }
        
        roomSummaryProvider.roomListPublisher
            .map { Set($0.map(\.id)) }
            .removeDuplicates()
            .filter { !$0.isEmpty }
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.loadWebRoomListSections(newRoomsOnly: true) }
            }
            .store(in: &cancellables)
    }
    
    /// Loads the sections created in Element Web. For every room at most once a minute, as it asks the homeserver
    /// for each room's tags, otherwise for the rooms whose tags haven't been read yet.
    private func loadWebRoomListSections(newRoomsOnly: Bool = false) async {
        if !newRoomsOnly, let webRoomListSectionsLoadDate, Date.now.timeIntervalSince(webRoomListSectionsLoadDate) < 60 {
            return
        }
        guard !isLoadingWebRoomListSections else {
            // Loading every room covers the new ones too.
            pendingWebRoomListSectionsLoad = (pendingWebRoomListSectionsLoad ?? true) && newRoomsOnly
            return
        }
        if !newRoomsOnly {
            webRoomListSectionsLoadDate = .now
        }
        isLoadingWebRoomListSections = true
        defer {
            isLoadingWebRoomListSections = false
            if let pendingWebRoomListSectionsLoad {
                self.pendingWebRoomListSectionsLoad = nil
                Task { await loadWebRoomListSections(newRoomsOnly: pendingWebRoomListSectionsLoad) }
            }
        }
        
        // Before the first sync, neither the rooms nor Element Web's settings are known yet.
        let hasRooms = !(roomSummaryProvider?.roomListPublisher.value.isEmpty ?? true)
        
        let knownRoomIDs = newRoomsOnly ? Set(webRoomListSections.roomTags.keys) : []
        guard case var .success(sections) = await userSession.clientProxy.webRoomListSections(skipping: knownRoomIDs) else {
            // Try again the next time the screen appears.
            webRoomListSectionsLoadDate = nil
            return
        }
        
        if newRoomsOnly {
            // The rooms read before keep their tags.
            sections.roomTags.merge(webRoomListSections.roomTags) { new, _ in new }
        }
        
        if !sections.unreadableRoomIDs.isEmpty {
            // Rooms whose tags couldn't be read stay in the section they were in,
            // and they are asked for again the next time the screen appears.
            for roomID in sections.unreadableRoomIDs {
                sections.roomTags[roomID] = webRoomListSections.roomTags[roomID]
            }
            webRoomListSectionsLoadDate = nil
        }
        
        if hasRooms {
            userSettings.account.webRoomListSectionsData = try? JSONEncoder().encode(sections)
        }
        
        if sections != webRoomListSections {
            MXLog.info("Loaded \(sections.customSectionNames.count) Element Web sections for \(sections.roomTags.count) rooms, \(sections.unreadableRoomIDs.count) unreadable.")
            webRoomListSections = sections
            updateRooms()
        }
        
        if hasRooms, !hasKnownWebRoomListSections {
            hasKnownWebRoomListSections = true
            refreshRoomListMode()
        }
    }
    
    /// Offers the top level spaces in the title menu and selects one like Element Web does:
    /// the last one picked, or the first one.
    private func updateSpaceMenu(with filters: [SpaceServiceFilter]) {
        let topLevelFilters = filters.filter { $0.level == 0 }
        state.spaceMenuFilters = topLevelFilters
        
        // Re-send the selected space too, so that its descendants stay up to date. `SpaceServiceFilter`
        // equality only compares the space, so also compare its rooms: the SDK fills them in as the
        // space's state syncs, and they change when a room is added to or removed from the space.
        let selectedID = spaceFilterSubject.value?.id ?? userSettings.app.homeScreenSpaceID
        let filter = topLevelFilters.first { $0.id == selectedID } ?? topLevelFilters.first
        if let filter, filter != spaceFilterSubject.value || filter.descendants != spaceFilterSubject.value?.descendants {
            spaceFilterSubject.send(filter)
        }
    }
    
    private func markRoomAsFavourite(_ roomID: String, isFavourite: Bool) async {
        guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            MXLog.error("Failed retrieving room for identifier: \(roomID)")
            return
        }
        
        switch await roomProxy.flagAsFavourite(isFavourite) {
        case .success:
            analyticsService.trackInteraction(name: .MobileRoomListRoomContextMenuFavouriteToggle)
        case .failure(let error):
            MXLog.error("Failed marking room \(roomID) as favourite: \(isFavourite) with error: \(error)")
        }
    }
    
    private static let leaveRoomLoadingID = "LeaveRoomLoading"
    
    private func startLeaveRoomProcess(roomID: String) {
        Task { [self] in
            defer {
                userIndicatorController.retractIndicatorWithId(Self.leaveRoomLoadingID)
            }
            userIndicatorController.submitIndicator(UserIndicator(id: Self.leaveRoomLoadingID, type: .modal, title: L10n.commonLoading, persistent: true))
            
            guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
                state.bindings.alertInfo = AlertInfo(id: UUID(), title: L10n.errorUnknown)
                return
            }
            
            guard roomProxy.infoPublisher.value.joinedMembersCount > 1 else {
                state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomID,
                                                                       isDM: roomProxy.infoPublisher.value.isDM,
                                                                       state: roomProxy.infoPublisher.value.isPrivate ?? true ? .empty : .public)
                return
            }
            
            if !roomProxy.infoPublisher.value.isDM {
                if case let .success(ownMember) = await roomProxy.getMember(userID: roomProxy.ownUserID),
                   ownMember.role.isOwner {
                    // Manually check that the room's members are up to date before continuing.
                    await roomProxy.updateMembers()
                    var isLastOwner = true
                    for member in roomProxy.membersPublisher.value where member.userID != roomProxy.ownUserID && member.membership == .join {
                        if member.role.isOwner {
                            isLastOwner = false
                            break
                        }
                    }
                    
                    if isLastOwner {
                        state.bindings.alertInfo = .init(id: UUID(),
                                                         title: L10n.leaveRoomAlertSelectNewOwnerTitle,
                                                         message: L10n.leaveRoomAlertSelectNewOwnerSubtitle,
                                                         primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                                         secondaryButton: .init(title: L10n.leaveRoomAlertSelectNewOwnerAction, role: .destructive) { [weak self] in
                                                             self?.actionsSubject.send(.transferOwnership(roomIdentifier: roomID))
                                                         })
                        return
                    }
                }
            }
            
            state.bindings.leaveRoomAlertItem = LeaveRoomAlertItem(roomID: roomID, isDM: roomProxy.infoPublisher.value.isDM, state: roomProxy.infoPublisher.value.isPrivate ?? true ? .private : .public)
        }
    }
    
    private func leaveRoom(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(Self.leaveRoomLoadingID)
        }
        userIndicatorController.submitIndicator(UserIndicator(id: Self.leaveRoomLoadingID, type: .modal, title: L10n.commonLeavingRoom, persistent: true))
        
        guard case let .joined(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID),
              case .success = await roomProxy.leaveRoom() else {
            state.bindings.alertInfo = AlertInfo(id: UUID(), title: L10n.errorUnknown)
            return
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: UUID().uuidString,
                                                              type: .toast,
                                                              title: L10n.commonCurrentUserLeftRoom,
                                                              icon: \.check))
        actionsSubject.send(.roomLeft(roomIdentifier: roomID))
    }
    
    // MARK: Multi-account announcement
    
    private func presentMultiAccountAnnouncementIfNeeded() {
        // Never announce it to someone who already uses several accounts, even once they've removed some.
        if availableSessionsPublisher.value.count > 1, !userSettings.app.hasSeenMultiAccountAnnouncement {
            MXLog.info("Several accounts are signed in, marking the multi-account announcement as seen.")
            userSettings.app.hasSeenMultiAccountAnnouncement = true
        }
        
        // An unverified session gets the identity confirmation cover first, the room list appears again once it's dismissed.
        guard userSettings.app.multiAccountEnabled,
              !userSettings.app.hasSeenMultiAccountAnnouncement,
              userSession.sessionSecurityStatePublisher.value.verificationState == .verified,
              !state.bindings.isPresentingMultiAccountAnnouncement else {
            return
        }
        
        MXLog.info("Presenting the multi-account announcement.")
        state.bindings.isPresentingMultiAccountAnnouncement = true
    }
    
    // MARK: Invites
    
    private func acceptInvite(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(roomID)
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: roomID, type: .modal, title: L10n.commonLoading, persistent: true))
        
        guard case let .invited(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            displayError()
            return
        }
        
        switch await userSession.clientProxy.joinRoom(roomID, via: []) {
        case .success:
            await finishAcceptInvite(roomProxy: roomProxy)
        case .failure(let error):
            switch error {
            case .invalidInvite:
                displayError(title: L10n.dialogTitleError, message: L10n.errorInvalidInvite)
            default:
                displayError()
            }
        }
    }
    
    private func finishAcceptInvite(roomProxy: InvitedRoomProxyProtocol) async {
        if roomProxy.info.isSpace {
            let spaceService = userSession.clientProxy.spaceService
            
            switch await spaceService.spaceRoomList(spaceID: roomProxy.id) {
            case .success(let spaceRoomListProxy):
                actionsSubject.send(.presentSpace(spaceRoomListProxy))
            case .failure(let error):
                MXLog.error("Failed to get the space room list after accepting invite: \(error)")
                displayError()
                return
            }
        } else {
            actionsSubject.send(.presentRoom(roomIdentifier: roomProxy.id))
        }
        
        analyticsService.trackJoinedRoom(isDM: roomProxy.info.isDirect,
                                         isSpace: roomProxy.info.isSpace,
                                         activeMemberCount: UInt(roomProxy.info.activeMembersCount))
        userSettings.account.seenInvites.remove(roomProxy.id)
    }
    
    private func showDeclineInviteConfirmationAlert(roomID: String) async {
        guard let room = state.rooms.first(where: { $0.id == roomID }) else {
            displayError()
            return
        }
        
        let roomPlaceholder = room.isDirect ? (room.inviter?.displayName ?? room.name) : room.name
        let title = room.isDirect ? L10n.screenInvitesDeclineDirectChatTitle : L10n.screenInvitesDeclineChatTitle
        let message = room.isDirect ? L10n.screenInvitesDeclineDirectChatMessage(roomPlaceholder) : L10n.screenInvitesDeclineChatMessage(roomPlaceholder)
        
        if AppSettings.allowsBlockingAndReporting, await userSession.clientProxy.isReportRoomSupported, let userID = room.inviter?.id {
            state.bindings.alertInfo = .init(id: UUID(),
                                             title: title,
                                             message: message,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionDeclineAndBlock, role: .destructive) { [weak self] in self?.declineAndBlockInvite(userID: userID, roomID: roomID) },
                                             verticalButtons: [.init(title: L10n.actionDecline) { [weak self] in Task { await self?.declineInvite(roomID: room.id) } }])
        } else {
            state.bindings.alertInfo = .init(id: UUID(),
                                             title: title,
                                             message: message,
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel, action: nil),
                                             secondaryButton: .init(title: L10n.actionDecline, role: .destructive) { [weak self] in Task { await self?.declineInvite(roomID: room.id) } })
        }
    }
    
    private func declineAndBlockInvite(userID: String, roomID: String) {
        actionsSubject.send(.presentDeclineAndBlock(userID: userID, roomID: roomID))
    }
    
    private func declineInvite(roomID: String) async {
        defer {
            userIndicatorController.retractIndicatorWithId(roomID)
        }
        
        userIndicatorController.submitIndicator(UserIndicator(id: roomID, type: .modal, title: L10n.commonLoading, persistent: true))
        
        guard case let .invited(roomProxy) = await userSession.clientProxy.roomForIdentifier(roomID) else {
            displayError()
            return
        }
        
        let result = await roomProxy.rejectInvitation()
        
        switch result {
        case .success:
            userSession.notificationService.removeDeliveredMessageNotifications(for: roomID) // Normally handled by the room flow, but that's never presented in this case.
            userSettings.account.seenInvites.remove(roomID)
        case .failure:
            displayError()
        }
    }
    
    private func displayError(title: String? = nil, message: String? = nil) {
        state.bindings.alertInfo = .init(id: UUID(),
                                         title: title ?? L10n.commonError,
                                         message: message ?? L10n.errorUnknown)
    }
}

/// Leveragers: where the home screen is in a room list search.
private enum RoomListSearchTransition {
    case none
    case searching(roomsBeforeSearch: [RoomSummary])
    /// The search closed: the rooms from before it are shown until the room list publishes without its filter.
    case leaving(roomsBeforeSearch: [RoomSummary], hasRequestedFullList: Bool)
}
