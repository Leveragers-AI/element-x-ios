//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import SwiftUI

struct RoomSearchScreen: View {
    @Bindable var context: RoomSearchScreenViewModel.Context
    
    @FocusState private var isSearchFieldFocused: Bool
    @State private var hasAppeared = false
    @State private var isPresentingHistoryLimitSheet = false
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if context.viewState.isSearching {
                    messages
                    footer
                } else {
                    TitleAndIcon(title: L10n.screenSearchEmptyStateTitle,
                                 subtitle: LeveragersL10n.roomSearchEmptyStateMessage,
                                 icon: \.search,
                                 iconStyle: .defaultSolid)
                        .padding(40)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        .navigationTitle(LeveragersL10n.roomSearchTitle)
        .navigationBarTitleDisplayMode(.inline)
        // Not `.searchable`: once active it hides the back button and the title.
        .backportSafeAreaBar(edge: .top) { searchField }
        .makesRoomForCallPill()
        .onAppear {
            // A search picked up again shows its results rather than the keyboard.
            if !hasAppeared, !context.viewState.isSearching {
                isSearchFieldFocused = true
            }
            hasAppeared = true
        }
        .sheet(isPresented: $isPresentingHistoryLimitSheet) {
            SearchScreenHistoryLimitSheet()
        }
    }
    
    private var searchField: some View {
        HStack(spacing: 8) {
            CompoundIcon(\.search, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
                .accessibilityHidden(true)
            
            TextField(L10n.actionSearch, text: $context.searchQuery)
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .focused($isSearchFieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityIdentifier(A11yIdentifiers.roomSearchScreen.searchField)
            
            if context.viewState.isSearching {
                Button {
                    context.searchQuery = ""
                    isSearchFieldFocused = true
                } label: {
                    CompoundIcon(\.close, size: .small, relativeTo: .compound.bodyLG)
                        .foregroundStyle(.compound.iconSecondary)
                }
                .accessibilityLabel(L10n.actionClear)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.compound.bgSubtleSecondary, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
    
    private var messages: some View {
        ForEach(context.viewState.messages) { message in
            RoomSearchScreenMessageCell(message: message, mediaProvider: context.mediaProvider) {
                context.send(viewAction: .selectMessage(eventID: message.id))
            }
            .onAppear {
                if message == context.viewState.messages.last {
                    context.send(viewAction: .reachedBottom)
                }
            }
        }
    }
    
    @ViewBuilder
    private var footer: some View {
        switch context.viewState.status {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView()
                .padding(40)
        case .paused:
            VStack(spacing: 16) {
                if context.viewState.messages.isEmpty {
                    Text(LeveragersL10n.roomSearchNothingYet)
                        .font(.compound.bodyMD)
                        .foregroundStyle(.compound.textSecondary)
                        .multilineTextAlignment(.center)
                }
                
                Button(LeveragersL10n.roomSearchFurther) { context.send(viewAction: .searchFurther) }
                    .buttonStyle(.compound(.secondary, size: .medium))
            }
            .padding(24)
        case .finished:
            if context.viewState.messages.isEmpty {
                SearchScreenMessagesNoResultsView(query: context.searchQuery) { isPresentingHistoryLimitSheet = true }
            }
        }
    }
}

private struct RoomSearchScreenMessageCell: View {
    let message: RoomSearchScreenMessage
    let mediaProvider: MediaProviderProtocol?
    let action: () -> Void
    
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                if dynamicTypeSize < .accessibility3 {
                    LoadableAvatarImage(url: message.sender.avatarURL,
                                        name: message.sender.displayName,
                                        contentID: message.sender.id,
                                        avatarSize: .user(on: .chats),
                                        mediaProvider: mediaProvider)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .accessibilityHidden(true)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(message.message.senderName)
                            .font(.compound.bodyLGSemibold)
                            .foregroundStyle(.compound.textPrimary)
                            .lineLimit(1)
                        
                        Spacer()
                        
                        Text(message.message.timestamp.formattedMinimal())
                            .font(.compound.bodySM)
                            .foregroundStyle(.compound.textSecondary)
                    }
                    
                    if let mediaPreview = message.message.mediaPreview {
                        SearchScreenMediaPreviewView(preview: mediaPreview, mediaProvider: mediaProvider)
                    } else if let body = message.message.messageBody {
                        Text(body)
                            .font(.compound.bodyMD)
                            .foregroundStyle(.compound.textSecondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .rowDivider()
    }
}

// MARK: - Previews

struct RoomSearchScreen_Previews: PreviewProvider, TestablePreview {
    static let emptyViewModel = makeViewModel(searchQuery: "")
    static let resultsViewModel = makeViewModel(results: [
        .init(roomID: "!room:example.com", eventID: "$1", sender: .init(id: "@atlas:example.com", displayName: "Atlas"),
              content: .message(.text(.init(body: "The quote is ready, the total is on the second page."))), timestamp: .mock),
        .init(roomID: "!room:example.com", eventID: "$2", sender: .init(id: "@alice:example.com", displayName: "Alice"),
              content: .message(.file(.init(filename: "Quote.pdf", caption: nil, source: nil, fileSize: 300_000, thumbnailSource: nil, contentType: .pdf))), timestamp: .mock)
    ])
    static let noResultsViewModel = makeViewModel()
    static let pausedViewModel = makeViewModel(paginationState: .idle(endReached: false))
    
    static var previews: some View {
        preview(emptyViewModel, status: .idle).previewDisplayName("Empty")
        preview(resultsViewModel, status: .finished).previewDisplayName("Results")
        preview(noResultsViewModel, status: .finished).previewDisplayName("No results")
        preview(pausedViewModel, status: .paused).previewDisplayName("Paused")
    }
    
    private static func preview(_ viewModel: RoomSearchScreenViewModel, status: RoomSearchScreenStatus) -> some View {
        ElementNavigationStack {
            RoomSearchScreen(context: viewModel.context)
        }
        .snapshotPreferences(expect: viewModel.context.observe(\.viewState.status).map { $0 == status })
    }
    
    private static func makeViewModel(searchQuery: String = "quote",
                                      results: [SearchServiceResult] = [],
                                      paginationState: SearchServicePaginationState = .idle(endReached: true)) -> RoomSearchScreenViewModel {
        let searchService = SearchServiceProxyMock()
        searchService.underlyingResultsPublisher = CurrentValueSubject<[SearchServiceResult], Never>(results).asCurrentValuePublisher()
        searchService.underlyingPaginationStatePublisher = CurrentValueSubject(paginationState).asCurrentValuePublisher()
        searchService.setQueryReturnValue = .success(())
        searchService.paginateReturnValue = .success(())
        
        let clientProxy = ClientProxyMock(.init(userID: "@alice:example.com"))
        clientProxy.makeSearchServiceReturnValue = searchService
        
        return RoomSearchScreenViewModel(roomID: "!room:example.com",
                                         clientProxy: clientProxy,
                                         mediaProvider: MediaProviderMock(.init()),
                                         userIndicatorController: UserIndicatorControllerMock(),
                                         initialSearchQuery: searchQuery)
    }
}
