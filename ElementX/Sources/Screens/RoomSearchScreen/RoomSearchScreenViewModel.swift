//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

typealias RoomSearchScreenViewModelType = StateStoreViewModelV2<RoomSearchScreenViewState, RoomSearchScreenViewAction>

/// Leveragers: searches the messages of one room.
class RoomSearchScreenViewModel: RoomSearchScreenViewModelType, RoomSearchScreenViewModelProtocol {
    /// The number of messages found in the room before waiting for the list to be scrolled.
    static let batchSize = 20
    /// The number of pages read in a row, of every room's messages, before asking whether to search further.
    static let maximumPageCount = 10
    
    private let clientProxy: ClientProxyProtocol
    private let searchService: SearchServiceProxyProtocol
    private let userIndicatorController: UserIndicatorControllerProtocol
    /// There are no more pages to read from the current search: a page failed, or the history was still loading.
    private var needsNewSearch = false
    private var searchQueryObservationTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    
    private let actionsSubject: PassthroughSubject<RoomSearchScreenViewModelAction, Never> = .init()
    var actionsPublisher: AnyPublisher<RoomSearchScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(roomID: String,
         clientProxy: ClientProxyProtocol,
         mediaProvider: MediaProviderProtocol?,
         userIndicatorController: UserIndicatorControllerProtocol,
         initialSearchQuery: String = "") {
        // Its own service, the home screen's search keeps its results.
        searchService = clientProxy.makeSearchService()
        self.clientProxy = clientProxy
        self.userIndicatorController = userIndicatorController
        
        super.init(initialViewState: .init(bindings: .init(searchQuery: initialSearchQuery)), mediaProvider: mediaProvider)
        
        let userID = clientProxy.userID
        // Published on the main actor: handled right away, they're counted before loading another page.
        searchService.resultsPublisher
            .sink { [weak self] results in
                guard let self else { return }
                // The SDK only searches every room at once.
                state.messages = !state.isSearching ? [] : results
                    .filter { $0.roomID == roomID }
                    .map { RoomSearchScreenMessage($0, isOutgoing: $0.sender.id == userID) }
            }
            .store(in: &cancellables)
        
        let searchQueryStream = context.observe(\.viewState.bindings.searchQuery).removeDuplicates()
        searchQueryObservationTask = Task { [weak self] in
            for await searchQuery in searchQueryStream {
                self?.search(searchQuery)
            }
        }
        
        clientProxy.startSearchBackfill(strategy: .foreground)
    }
    
    isolated deinit {
        searchQueryObservationTask?.cancel()
        searchTask?.cancel()
    }
    
    // MARK: - Public
    
    override func process(viewAction: RoomSearchScreenViewAction) {
        MXLog.info("View model: received view action: \(viewAction)")
        
        switch viewAction {
        case .selectMessage(let eventID):
            actionsSubject.send(.presentMessage(eventID: eventID, searchQuery: state.bindings.searchQuery))
        case .reachedBottom:
            guard state.status == .idle else { return }
            searchFurther()
        case .searchFurther:
            searchFurther()
        }
    }
    
    // MARK: - Private
    
    private func search(_ searchQuery: String) {
        searchTask?.cancel()
        needsNewSearch = false
        
        guard !searchQuery.isEmpty else {
            state.messages = []
            state.status = .idle
            return
        }
        
        state.status = .searching
        searchTask = Task { [weak self] in
            // Superseded keystrokes cancel this before it searches.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let result = await self?.searchService.setQuery(searchQuery), !Task.isCancelled else { return }
            
            if case .failure = result {
                self?.handleFailure()
                return
            }
            await self?.loadPages(until: Self.batchSize)
        }
    }
    
    private func searchFurther() {
        guard !needsNewSearch else {
            search(state.bindings.searchQuery)
            return
        }
        
        searchTask?.cancel()
        state.status = .searching
        searchTask = Task { [weak self] in
            guard let self else { return }
            await loadPages(until: state.messages.count + Self.batchSize)
        }
    }
    
    private func loadPages(until messageCount: Int) async {
        for _ in 0..<Self.maximumPageCount {
            guard !hasReachedEnd, state.messages.count < messageCount else { break }
            let result = await searchService.paginate()
            guard !Task.isCancelled else { return }
            if case .failure = result {
                handleFailure()
                return
            }
        }
        
        // Nothing found while the history loads doesn't mean that there is nothing.
        needsNewSearch = hasReachedEnd && state.messages.isEmpty && clientProxy.isSearchBackfillRunning
        state.status = if needsNewSearch {
            .paused
        } else if hasReachedEnd {
            .finished
        } else if state.messages.count >= messageCount {
            .idle
        } else {
            .paused
        }
    }
    
    private func handleFailure() {
        needsNewSearch = true
        state.status = .paused
        userIndicatorController.submitIndicator(.init(title: L10n.errorUnknown))
    }
    
    private var hasReachedEnd: Bool {
        searchService.paginationStatePublisher.value == .idle(endReached: true)
    }
}
