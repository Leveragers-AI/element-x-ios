//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import SwiftUI

/// Leveragers: the messages matching the search of the simplified home screen, meant for its scroll view.
struct HomeScreenMessageSearchResults: View {
    let context: SearchScreenViewModel.Context
    
    @State private var isPresentingHistoryLimitSheet = false
    
    var body: some View {
        content
            .sheet(isPresented: $isPresentingHistoryLimitSheet) {
                SearchScreenHistoryLimitSheet()
            }
    }
    
    @ViewBuilder
    private var content: some View {
        if !context.viewState.messages.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(context.viewState.messages) { message in
                    SearchScreenMessageCell(message: message, context: context, isSelected: false)
                        .onAppear {
                            if message == context.viewState.messages.last {
                                context.send(viewAction: .reachedBottom)
                            }
                        }
                }
            }
        } else if context.viewState.isLoadingMessages || context.viewState.isSearchPending || !context.viewState.isSearching {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(40)
        } else if context.viewState.isLoadingHistory {
            // Not that there is nothing: the first search comes before the history is there.
            Text(LeveragersL10n.roomSearchNothingYet)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(40)
        } else {
            SearchScreenMessagesNoResultsView(query: context.searchQuery) { isPresentingHistoryLimitSheet = true }
        }
    }
}

// MARK: - Previews

struct HomeScreenMessageSearchResults_Previews: PreviewProvider, TestablePreview {
    static let resultsViewModel = makeViewModel(results: [
        .init(roomID: "!sales:example.com", eventID: "$1", sender: .init(id: "@atlas:example.com", displayName: "Atlas"),
              content: .message(.text(.init(body: "The quote is ready, the total is on the second page."))), timestamp: .mock),
        .init(roomID: "!office:example.com", eventID: "$2", sender: .init(id: "@alice:example.com", displayName: "Alice"),
              content: .message(.file(.init(filename: "Quote.pdf", caption: nil, source: nil, fileSize: 300_000, thumbnailSource: nil, contentType: .pdf))), timestamp: .mock)
    ])
    static let noResultsViewModel = makeViewModel(results: [])
    
    static var previews: some View {
        ScrollView {
            HomeScreenMessageSearchResults(context: resultsViewModel.context)
        }
        .previewDisplayName("Results")
        
        ScrollView {
            HomeScreenMessageSearchResults(context: noResultsViewModel.context)
        }
        .snapshotPreferences(expect: noResultsViewModel.context.observe(\.viewState.isSearchPending).map { !$0 })
        .previewDisplayName("No results")
    }
    
    private static func makeViewModel(results: [SearchServiceResult]) -> SearchScreenViewModel {
        let searchService = SearchServiceProxyMock()
        searchService.underlyingResultsPublisher = CurrentValueSubject<[SearchServiceResult], Never>(results).asCurrentValuePublisher()
        searchService.underlyingPaginationStatePublisher = CurrentValueSubject(.idle(endReached: true)).asCurrentValuePublisher()
        searchService.setQueryReturnValue = .success(())
        searchService.paginateReturnValue = .success(())
        
        let clientProxy = ClientProxyMock(.init(userID: "@alice:example.com"))
        clientProxy.searchService = searchService
        clientProxy.roomSummaryForIdentifierClosure = { .mock(id: $0, name: $0 == "!sales:example.com" ? "Sales" : "Office") }
        
        return SearchScreenViewModel(roomSummaryProvider: RoomSummaryProviderMock(.init(state: .loaded([]))),
                                     userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                     userIndicatorController: UserIndicatorControllerMock(),
                                     initialSearchQuery: "quote",
                                     initialSearchMode: .messages)
    }
}
