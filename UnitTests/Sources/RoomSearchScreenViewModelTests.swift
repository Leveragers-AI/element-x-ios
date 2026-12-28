//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing

struct RoomSearchScreenViewModelTests {
    private let clientProxy = ClientProxyMock(.init(userID: "@alice:example.com"))
    private let searchService = SearchServiceProxyMock()
    private let userIndicatorController = UserIndicatorControllerMock()
    private let resultsSubject = CurrentValueSubject<[SearchServiceResult], Never>([])
    private let paginationStateSubject = CurrentValueSubject<SearchServicePaginationState, Never>(.idle(endReached: false))
    private let viewModel: RoomSearchScreenViewModel
    
    private var context: RoomSearchScreenViewModel.Context {
        viewModel.context
    }
    
    init() {
        searchService.resultsPublisher = resultsSubject.asCurrentValuePublisher()
        searchService.paginationStatePublisher = paginationStateSubject.asCurrentValuePublisher()
        searchService.setQueryReturnValue = .success(())
        clientProxy.makeSearchServiceReturnValue = searchService
        viewModel = RoomSearchScreenViewModel(roomID: "!room", clientProxy: clientProxy, mediaProvider: nil, userIndicatorController: userIndicatorController)
    }
    
    @Test("Only the room's messages are listed, once every page has been read")
    func search() async throws {
        #expect(context.viewState.status == .idle)
        #expect(clientProxy.startSearchBackfillStrategyCalled)
        setPages([[.mock("$other", in: "!other")], [.mock("$1"), .mock("$other2", in: "!other")], [.mock("$2")]])
        
        try await search("quote", until: .finished)
        
        #expect(searchService.setQueryReceivedQuery == "quote")
        #expect(context.viewState.messages.map(\.id) == ["$1", "$2"])
    }
    
    @Test("A word common in other rooms pauses the search, which goes on when asked to")
    func searchFurther() async throws {
        let otherPages = (0..<RoomSearchScreenViewModel.maximumPageCount).map { [SearchServiceResult.mock("$other\($0)", in: "!other")] }
        setPages(otherPages + [[.mock("$1")]])
        
        try await search("quote", until: .paused)
        #expect(context.viewState.messages.isEmpty)
        #expect(searchService.paginateCallsCount == RoomSearchScreenViewModel.maximumPageCount)
        
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == .finished }
        context.send(viewAction: .searchFurther)
        try await deferred.fulfill()
        #expect(context.viewState.messages.map(\.id) == ["$1"])
    }
    
    @Test("With enough messages, the search waits for the list to be scrolled to its end")
    func reachedBottom() async throws {
        setPages([(0..<RoomSearchScreenViewModel.batchSize).map { .mock("$\($0)") }, [.mock("$last")]])
        
        try await search("quote", until: .idle)
        #expect(context.viewState.messages.count == RoomSearchScreenViewModel.batchSize)
        #expect(searchService.paginateCallsCount == 1)
        
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == .finished }
        context.send(viewAction: .reachedBottom)
        try await deferred.fulfill()
        #expect(context.viewState.messages.last?.id == "$last")
    }
    
    @Test("A page that fails to load doesn't end the search, which starts over when asked to")
    func failedPage() async throws {
        searchService.paginateReturnValue = .failure(.sdkError(TestError.failed))
        try await search("quote", until: .paused)
        #expect(userIndicatorController.submitIndicatorDelayCalled)
        
        setPages([[.mock("$1")]])
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == .finished }
        context.send(viewAction: .searchFurther)
        try await deferred.fulfill()
        #expect(searchService.setQueryCallsCount == 2)
        #expect(context.viewState.messages.map(\.id) == ["$1"])
    }
    
    @Test("Nothing found while the history loads isn't the end of the search")
    func loadingHistory() async throws {
        clientProxy.isSearchBackfillRunning = true
        setPages([])
        try await search("quote", until: .paused)
        
        clientProxy.isSearchBackfillRunning = false
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == .finished }
        context.send(viewAction: .searchFurther)
        try await deferred.fulfill()
        #expect(searchService.setQueryCallsCount == 2)
    }
    
    @Test("Clearing the field clears the results")
    func clearQuery() async throws {
        setPages([[.mock("$1")]])
        try await search("quote", until: .finished)
        #expect(!context.viewState.messages.isEmpty)
        
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == .idle }
        context.searchQuery = ""
        try await deferred.fulfill()
        #expect(context.viewState.messages.isEmpty)
    }
    
    @Test("Selecting a message asks to present it, with the query to come back to")
    func selectMessage() async throws {
        setPages([[.mock("$1")]])
        try await search("quote", until: .finished)
        
        let deferred = deferFulfillment(viewModel.actionsPublisher) { action in
            switch action {
            case .presentMessage(let eventID, let searchQuery): eventID == "$1" && searchQuery == "quote"
            }
        }
        context.send(viewAction: .selectMessage(eventID: "$1"))
        try await deferred.fulfill()
    }
    
    // MARK: - Helpers
    
    private enum TestError: Error {
        case failed
    }
    
    private func search(_ query: String, until status: RoomSearchScreenStatus) async throws {
        // The status is idle both before the search and once enough messages are found.
        let deferredStart = deferFulfillment(context.observe(\.viewState.status)) { $0 == .searching }
        context.searchQuery = query
        try await deferredStart.fulfill()
        let deferred = deferFulfillment(context.observe(\.viewState.status)) { $0 == status }
        try await deferred.fulfill()
    }
    
    /// Each page is appended when it's asked for, like the SDK does.
    private func setPages(_ pages: [[SearchServiceResult]]) {
        var remainingPages = pages
        searchService.paginateClosure = { [resultsSubject, paginationStateSubject] in
            guard !remainingPages.isEmpty else {
                paginationStateSubject.send(.idle(endReached: true))
                return .success(())
            }
            resultsSubject.send(resultsSubject.value + remainingPages.removeFirst())
            return .success(())
        }
    }
}

private extension SearchServiceResult {
    static func mock(_ eventID: String, in roomID: String = "!room") -> SearchServiceResult {
        .init(roomID: roomID, eventID: eventID, sender: .init(id: "@atlas:example.com"), content: .message(.text(.init(body: "The quote is ready"))), timestamp: .mock)
    }
}
