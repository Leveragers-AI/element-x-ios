//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import Sentry
import SwiftUI

struct HomeScreenContent: View {
    @Environment(\.sidePanel) private var sidePanel
    
    @ObservedObject var context: HomeScreenViewModel.Context
    let scrollViewAdapter: ScrollViewAdapter
    
    @State private var topSectionHeight: CGFloat = 0
    @State private var isSearchPresented = false
    
    var body: some View {
        roomList
            .sentryTrace("\(Self.self)")
    }
    
    private var roomList: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if Compound.supportsGlass, sidePanel != nil, !context.isSearchFieldFocused {
                        HomeScreenBrand()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                    
                    switch context.viewState.roomListMode {
                    case .awaitingCachedRooms, .skeletons:
                        LazyVStack(spacing: 0) {
                            ForEach(context.viewState.visibleRooms) { room in
                                HomeScreenRoomCell(room: room, isSelected: false, mediaProvider: context.mediaProvider, action: context.send)
                                    .redacted(reason: .placeholder)
                                    .shimmer() // Putting this directly on the LazyVStack creates an accordion animation on iOS 16.
                            }
                        }
                        .disabled(true)
                        // Laid out but hidden while awaiting so the rooms replace it without a growing animation.
                        .opacity(context.viewState.roomListMode == .awaitingCachedRooms ? 0 : 1)
                        .accessibilityRepresentation {
                            Text(L10n.commonLoading)
                        }
                    case .empty:
                        HomeScreenEmptyStateLayout(minHeight: geometry.size.height) {
                            topSection
                            
                            HomeScreenEmptyStateView(context: context)
                                .layoutPriority(1)
                        }
                    case .rooms:
                        LazyVStack(spacing: 0) {
                            Section {
                                if context.viewState.shouldShowSearchModePicker, context.searchMode == .messages, let messageSearch = context.viewState.messageSearch {
                                    HomeScreenMessageSearchResults(context: messageSearch)
                                } else if context.viewState.bindings.isSearchFieldFocused, context.viewState.visibleRooms.isEmpty {
                                    searchEmptyState
                                } else if context.viewState.shouldShowEmptyFilterState {
                                    RoomListFiltersEmptyStateView(state: context.filtersState)
                                        .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - topSectionHeight))
                                } else if !context.viewState.roomSections.isEmpty {
                                    sectionedRoomList
                                } else {
                                    HomeScreenRoomList(context: context, rooms: context.viewState.visibleRooms)
                                        .accessibilityAddTraits(.updatesFrequently)
                                }
                            } header: {
                                topSection
                            }
                        }
                        .roomListSearchable(isEnabled: context.viewState.isRoomListSearchEnabled,
                                            isAtBottom: context.viewState.hasSimplifiedHeader,
                                            isPresented: sidePanel != nil ? $isSearchPresented : nil,
                                            isSearchFieldFocused: $context.isSearchFieldFocused,
                                            searchQuery: $context.searchQuery)
                    }
                }
            }
            .scrollIndicators(sidePanel != nil ? .hidden : .automatic) // It would sit right against the conversation's edge.
            .overlay(alignment: .top) {
                if Compound.supportsGlass, sidePanel != nil {
                    // Without a navigation bar, the rooms would show through the time and the battery.
                    LinearGradient(stops: [.init(color: .compound.bgCanvasDefault, location: 0.7),
                                           .init(color: .compound.bgCanvasDefault.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: geometry.safeAreaInsets.top + 8)
                        .offset(y: -geometry.safeAreaInsets.top)
                        .allowsHitTesting(false)
                }
            }
            .introspect(.scrollView, on: .supportedVersions) { scrollView in
                guard scrollView != scrollViewAdapter.scrollView else { return }
                scrollViewAdapter.scrollView = scrollView
            }
            .onReceive(scrollViewAdapter.didScroll) { _ in
                sendVisibleRange()
            }
            .onReceive(scrollViewAdapter.isScrolling) { _ in
                updateVisibleRange()
            }
            .backportSafeAreaBar(edge: .top, spacing: 0) { searchModePicker }
            .onChange(of: context.searchQuery) {
                updateVisibleRange()
            }
            .onChange(of: context.isSearchFieldFocused) { _, isSearching in
                // Only once the search has ended, the field would bring its text back before.
                if sidePanel != nil, !isSearching {
                    context.searchQuery = ""
                }
            }
            .onChange(of: sidePanel?.isOpen) { _, isOpen in
                if isOpen == false {
                    endSearchInSidePanel()
                }
            }
            .onChange(of: context.searchMode) {
                // The picker stays in reach while scrolling, the other results start from their top.
                guard let scrollView = scrollViewAdapter.scrollView else { return }
                scrollView.setContentOffset(.init(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
            }
            .onChange(of: context.viewState.visibleRooms) {
                updateVisibleRange()
                
                // We have been seeing a lot of issues around the room list not updating properly after
                // rooms shifting around:
                // * Tapping on the room list doesn't always take you to the right room  - https://github.com/element-hq/element-x-ios/issues/2386
                // * Big blank gaps in the room list - https://github.com/element-hq/element-x-ios/issues/3026
                //
                // We initially thought it's caused by the filters header or the geometry reader but
                // the problem is still reproducible without those.
                //
                // As a last attempt we will manually force it to update by shifting the
                // inner scroll view by a point every time the room list is updated
                DispatchQueue.main.async {
                    guard !scrollViewAdapter.isScrolling.value, let scrollView = scrollViewAdapter.scrollView else {
                        return
                    }
                    
                    let oldOffset = scrollView.contentOffset
                    var newOffset = scrollView.contentOffset
                    newOffset.y += 1
                    
                    scrollView.setContentOffset(newOffset, animated: false)
                    scrollView.setContentOffset(oldOffset, animated: false)
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .scrollDisabled(context.viewState.roomListMode == .skeletons || context.viewState.roomListMode == .awaitingCachedRooms)
            .scrollBounceBehavior(context.viewState.roomListMode == .empty ? .basedOnSize : .automatic)
            .animation(.elementDefault, value: context.viewState.roomListMode)
            .animation(.none, value: context.viewState.visibleRooms)
        }
    }
    
    /// Leveragers: the panel opens again on the whole list, or on the found messages, to open the next one.
    private func endSearchInSidePanel() {
        if context.searchMode == .messages, !context.searchQuery.isEmpty {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        } else {
            // Takes the keyboard away too. Doing both leaves the search field stuck half closed.
            isSearchPresented = false
        }
    }
    
    /// Leveragers: like Element X's search screen, which has its own tab.
    @ViewBuilder
    private var searchModePicker: some View {
        if context.viewState.shouldShowSearchModePicker {
            Picker(L10n.actionSearch, selection: $context.searchMode) {
                ForEach(SearchScreenMode.allCases) { mode in
                    // The same word as the room list's section.
                    Text(mode == .rooms ? L10n.screenRoomlistFilterRooms : mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
    
    /// Leveragers: like Element X's search screen, an invitation to search, then a message when nothing matches.
    @ViewBuilder
    private var searchEmptyState: some View {
        if context.viewState.bindings.searchQuery.isEmpty {
            TitleAndIcon(title: L10n.screenSearchEmptyStateTitle,
                         subtitle: LeveragersL10n.searchEmptyStateMessage,
                         icon: \.search,
                         iconStyle: .defaultSolid)
                .frame(maxWidth: .infinity)
                .padding(40)
        } else {
            TitleAndIcon(title: L10n.commonNoResults,
                         subtitle: L10n.screenSearchNoResultsMessage(context.viewState.bindings.searchQuery),
                         icon: \.search,
                         iconStyle: .defaultSolid)
                .frame(maxWidth: .infinity)
                .padding(40)
        }
    }
    
    private var sectionedRoomList: some View {
        ForEach(context.viewState.roomSections) { section in
            let isCollapsed = context.viewState.collapsedSections.contains(section.kind)
            
            HomeScreenSectionHeader(section: section, isCollapsed: isCollapsed) {
                context.send(viewAction: .toggleSection(section.kind))
            }
            
            if !isCollapsed {
                HomeScreenRoomList(context: context, rooms: section.rooms)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }
    
    @ViewBuilder
    private var topSection: some View {
        // An empty VStack causes glitches within the room list
        if context.viewState.shouldShowFilters || context.viewState.shouldShowBanner {
            VStack(spacing: 0) {
                if context.viewState.shouldShowFilters {
                    RoomListFiltersView(state: $context.filtersState)
                }
                
                Group {
                    if case let .show(state) = context.viewState.securityBannerMode {
                        HomeScreenRecoveryKeyConfirmationBanner(state: state, context: context)
                    } else if context.viewState.shouldShowNewSoundBanner {
                        HomeScreenNewSoundBanner { context.send(viewAction: .dismissNewSoundBanner) }
                    } else if context.viewState.shouldShowMultiAccountGestureBanner {
                        HomeScreenMultiAccountGestureBanner { context.send(viewAction: .dismissMultiAccountGestureBanner) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .background(Color.compound.bgCanvasDefault)
            .readHeight($topSectionHeight)
        }
    }
    
    /// Often times the scroll view's content size isn't correct yet when this method is called e.g. when cancelling a search
    /// Dispatch it with a delay to allow the UI to update and the computations to be correct
    /// Once we move to iOS 17 we should remove all of this and use scroll anchors instead
    /// Update: We're on iOS 26 now and the scroll achors still don't work properly.
    private func updateVisibleRange() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { delayedUpdateVisibleRange() }
    }
    
    private func delayedUpdateVisibleRange() {
        guard scrollViewAdapter.isScrolling.value == false else {
            // Scrolling reports live through didScroll
            return
        }
        sendVisibleRange()
    }
    
    private func sendVisibleRange() {
        guard let scrollView = scrollViewAdapter.scrollView,
              context.searchQuery.isEmpty == true, // Ignore while filtering
              !context.viewState.visibleRooms.isEmpty else {
            return
        }
        
        guard scrollView.contentSize.height > scrollView.bounds.height else {
            // This list never scrolls, publish the range manually.
            context.send(viewAction: .updateVisibleItemRange(0..<context.viewState.visibleRooms.count))
            return
        }
        
        let adjustedContentSize = max(scrollView.contentSize.height - scrollView.contentInset.top - scrollView.contentInset.bottom, scrollView.bounds.height)
        let cellHeight = adjustedContentSize / Double(context.viewState.visibleRooms.count)
        
        let firstIndex = Int(max(0.0, scrollView.contentOffset.y + scrollView.contentInset.top) / cellHeight)
        let lastIndex = Int(max(0.0, scrollView.contentOffset.y + scrollView.bounds.height) / cellHeight)
        
        // This will be deduped and throttled on the view model layer
        context.send(viewAction: .updateVisibleItemRange(firstIndex..<lastIndex))
    }
}

private extension View {
    @ViewBuilder
    func roomListSearchable(isEnabled: Bool, isAtBottom: Bool, isPresented: Binding<Bool>?, isSearchFieldFocused: Binding<Bool>, searchQuery: Binding<String>) -> some View {
        if isEnabled {
            isSearching(isSearchFieldFocused)
                .searchable(text: searchQuery, isPresented: isPresented, placement: searchFieldPlacement(isAtBottom: isAtBottom))
                .compoundSearchField()
                .disableAutocorrection(true)
        } else {
            self
        }
    }
    
    @ViewBuilder
    private func searchable(text: Binding<String>, isPresented: Binding<Bool>?, placement: SearchFieldPlacement) -> some View {
        if let isPresented {
            searchable(text: text, isPresented: isPresented, placement: placement)
        } else {
            searchable(text: text, placement: placement)
        }
    }
    
    /// Leveragers: on iOS 26 the search field floats at the bottom of the screen, within reach of the thumb.
    private func searchFieldPlacement(isAtBottom: Bool) -> SearchFieldPlacement {
        if #available(iOS 26, *), isAtBottom {
            .toolbar
        } else {
            .navigationBarDrawer(displayMode: .always)
        }
    }
}
