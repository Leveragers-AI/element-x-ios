//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import SwiftUI
import SwiftUIIntrospect
import WysiwygComposer

struct RoomScreen: View {
    @ObservedObject private var context: RoomScreenViewModelType.Context
    @ObservedObject private var timelineContext: TimelineViewModelType.Context
    let composerToolbar: ComposerToolbar
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.sidePanel) private var sidePanel // Leveragers
    @Environment(\.isCovered) private var isCovered // Leveragers
    @State private var isCoveredByPreview = false // Leveragers
    
    /// Leveragers: what may hide the conversation. There's no panel beside it on iPad.
    private struct Cover: Equatable {
        let isPanelOver: Bool?
        let isScreenOver: Bool
    }
    
    enum MarkAsReadSource {
        case up
        case down
    }
    
    /// Which scroll button (if any) currently has the "Mark as read" pill displayed alongside it.
    /// Set when the user long-presses one of the scroll buttons; the pill anchors to that button.
    @State private var markAsReadSource: MarkAsReadSource?
    
    private var isMessageSelectionActive: Bool {
        timelineContext.viewState.messageSelection.isActive
    }
    
    private var isPinnedItemsBannerVisible: Bool {
        context.viewState.shouldShowPinnedEventsBanner && !isMessageSelectionActive
    }
    
    private var isLiveLocationBannerVisible: Bool {
        context.viewState.isSharingLiveLocation && !isMessageSelectionActive
    }
    
    private var isKnockRequestsBannerVisible: Bool {
        context.viewState.shouldSeeKnockRequests && !isMessageSelectionActive
    }
    
    init(context: RoomScreenViewModelType.Context,
         timelineContext: TimelineViewModelType.Context,
         composerToolbar: ComposerToolbar) {
        self.context = context
        self.timelineContext = timelineContext
        self.composerToolbar = composerToolbar
    }
    
    var body: some View {
        TimelineView(timelineContext: timelineContext)
            .opensSidePanelOnSwipe(isMessageSelectionActive ? nil : sidePanel)
            .onChange(of: Cover(isPanelOver: sidePanel?.isCoveringConversation, isScreenOver: isCovered || isCoveredByPreview), initial: true) { oldValue, cover in
                // Losing its panel, the screen is leaving. Starting without one, as after a rotation, the panel doesn't cover it.
                guard cover.isPanelOver != nil || oldValue.isPanelOver == nil else { return }
                timelineContext.send(viewAction: .coveredChanged(isCovered: cover.isPanelOver == true || cover.isScreenOver))
            }
            .overlay {
                // Sits below the bottom-trailing overlay in z-order, so taps on the pill or
                // buttons still go to them; taps anywhere else dismiss the pill.
                if markAsReadSource != nil {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { dismissMarkAsReadPill() }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(alignment: .trailing, spacing: 16) {
                    HStack(spacing: 8) {
                        if markAsReadSource == .up {
                            markAsReadPill
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        jumpToReadMarkerButton
                    }
                    HStack(spacing: 8) {
                        if markAsReadSource == .down {
                            markAsReadPill
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                        TimelineScrollButton(isHidden: !timelineContext.viewState.shouldShowScrollToBottomButton,
                                             showsBadge: scrollToBottomShowsBadge,
                                             onLongPress: scrollToBottomShowsBadge ? { revealMarkAsReadPill(source: .down) } : nil) {
                            dismissMarkAsReadPill()
                            timelineContext.send(viewAction: .scrollToBottom)
                        }
                        .accessibilityIdentifier(A11yIdentifiers.roomScreen.scrollToBottom)
                    }
                }
                .padding()
                .animation(.elementDefault, value: markAsReadSource)
            }
            .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
            .topBanners([
                TopBannerLayer(verticalBanners: [
                    TopBannerItem(pinnedItemsBanner, isVisible: isPinnedItemsBannerVisible && !isVoiceOverEnabled),
                    TopBannerItem(liveLocationBanner, isVisible: isLiveLocationBannerVisible && !isVoiceOverEnabled)
                ]),
                // This can overlay on top of the stacked banners
                TopBannerLayer(knockRequestsBanner, isVisible: isKnockRequestsBannerVisible)
            ], footer: dateBadge)
            .safeAreaInset(edge: .top) {
                // When VoiceOver is enabled the scroll gestures don't trigger, so the banner never
                // hides itself and the .overlay layout above would permanently obscure the top of
                // the timeline. So whenever VoiceOver is enabled we use a safe area inset to
                // vertically stack it above the timeline instead.
                if isPinnedItemsBannerVisible || isLiveLocationBannerVisible, isVoiceOverEnabled {
                    VStack(spacing: 0) {
                        if isPinnedItemsBannerVisible {
                            pinnedItemsBanner
                        }
                        if isLiveLocationBannerVisible {
                            liveLocationBanner
                        }
                    }
                }
            }
            // Leveragers: on iOS 26 a bar, so the timeline scrolls under the floating composer with a blurred edge.
            .backportSafeAreaBar(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    RoomScreenFooterView(details: context.viewState.footerDetails,
                                         mediaProvider: context.mediaProvider) { action in
                        context.send(viewAction: .footerViewAction(action))
                    }
                    
                    composer
                        .staysBelowCallPill() // Leveragers Voice
                        .padding(.top, 8)
                        .environmentObject(timelineContext)
                        .environment(\.timelineContext, timelineContext)
                        // Make sure the reply header honours the hideTimelineMedia setting too.
                        .environment(\.shouldAutomaticallyLoadImages, !timelineContext.viewState.hideTimelineMedia)
                        .collapsedInPlace(isMessageSelectionActive)
                    
                    if isMessageSelectionActive {
                        TimelineMessageSelectionActionBar(context: timelineContext)
                    }
                }
                .modifier(LowFloatingComposerModifier())
            }
            .particleEffect(timelineContext.viewState.particleEffect)
            .navigationBarBackButtonHidden(isMessageSelectionActive || sidePanel != nil)
            .toolbarRole(RoomHeaderView.toolbarRole)
            .fixesTitleViewOnCancelledPop()
            .navigationTitle(L10n.screenRoomTitle) // Hidden but used for back button text.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // Fix the toolbar's background. Leveragers: on iOS 26 the timeline shows through, with a blurred edge.
            .toolbarBackground(Compound.supportsGlass ? .automatic : .visible, for: .navigationBar)
            .overlay { loadingIndicator }
            .alert(item: $context.alertInfo)
            .timelineMediaPreviewOrDocumentMode(viewModel: $context.mediaPreviewViewModel, isCoveringConversation: $isCoveredByPreview) // Leveragers: document mode on iPad.
            .onChange(of: pillSourceButtonIsVisible) { _, isVisible in
                if !isVisible {
                    dismissMarkAsReadPill()
                }
            }
            .stepLines(timelineContext.viewState.stepLines) // Leveragers
            .track(screen: .Room)
            .sentryTrace("\(Self.self)")
    }
    
    private var liveLocationBanner: some View {
        LiveLocationSharingBannerView {
            context.send(viewAction: .tappedOpenLiveLocation)
        } onStop: {
            context.send(viewAction: .tappedStopLiveLocation)
        }
    }
    
    private var pinnedItemsBanner: some View {
        PinnedItemsBannerView(state: context.viewState.pinnedEventsBannerState,
                              onMainButtonTap: { context.send(viewAction: .tappedPinnedEventsBanner) },
                              onViewAllButtonTap: { context.send(viewAction: .viewAllPins) })
    }
    
    private var knockRequestsBanner: some View {
        KnockRequestsBannerView(requests: context.viewState.displayedKnockRequests,
                                onDismiss: dismissKnockRequestsBanner,
                                onAccept: context.viewState.canAcceptKnocks ? acceptKnockRequest : nil,
                                onViewAll: onViewAllKnockRequests,
                                mediaProvider: context.mediaProvider)
            .padding(.top, 16)
    }
    
    @ViewBuilder
    private var dateBadge: some View {
        if !isVoiceOverEnabled {
            FloatingDateBadge(dateText: timelineContext.floatingDate?.formattedDateSeparator()) {
                timelineContext.send(viewAction: .scrollToFirstItemForCurrentDate)
            }
        }
    }
    
    private func dismissKnockRequestsBanner() {
        context.send(viewAction: .dismissKnockRequests)
    }
    
    private func acceptKnockRequest(eventID: String) {
        context.send(viewAction: .acceptKnock(eventID: eventID))
    }
    
    private func onViewAllKnockRequests() {
        context.send(viewAction: .viewKnockRequests)
    }
    
    @ViewBuilder
    private var jumpToReadMarkerButton: some View {
        if timelineContext.viewState.shouldShowJumpToReadMarker {
            TimelineScrollButton(direction: .up,
                                 showsBadge: true) {
                revealMarkAsReadPill(source: .up)
            } callback: {
                dismissMarkAsReadPill()
                timelineContext.send(viewAction: .scrollToReadMarker)
            }
        }
    }
    
    private var markAsReadPill: some View {
        Button {
            timelineContext.send(viewAction: .markAllAsRead)
            dismissMarkAsReadPill()
        } label: {
            markAsReadPillLabel
        }
    }
    
    @ViewBuilder
    private var markAsReadPillLabel: some View {
        // Font scales with Dynamic Type via the Compound token; padding is a fixed point value
        // so the pill grows with the text instead of growing twice over.
        let label = Label {
            Text(L10n.screenRoomlistMarkAsRead)
        } icon: {
            CompoundIcon(\.markAsRead, size: .medium, relativeTo: .compound.bodyLG)
        }
        .font(.compound.bodyLG)
        .foregroundStyle(.compound.textPrimary)
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        if #available(iOS 26, *) {
            label.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            label.background(.regularMaterial, in: Capsule())
        }
    }
    
    private func revealMarkAsReadPill(source: MarkAsReadSource) {
        markAsReadSource = source
    }
    
    private func dismissMarkAsReadPill() {
        markAsReadSource = nil
    }
    
    /// Whether the scroll button that the pill is anchored to is still being rendered.
    /// Used to dismiss an orphaned pill when the source button gets hidden — without
    /// this, the pill can render alongside an invisible button. Returns `true` when no
    /// pill is shown so the `onChange` doesn't fire spuriously when the source clears.
    private var pillSourceButtonIsVisible: Bool {
        switch markAsReadSource {
        case .up: timelineContext.viewState.shouldShowJumpToReadMarker
        case .down: timelineContext.viewState.shouldShowScrollToBottomButton
        case .none: true
        }
    }
    
    /// Hide the new-messages dot when the jump-to-read-marker feature is disabled.
    private var scrollToBottomShowsBadge: Bool {
        timelineContext.viewState.jumpToReadMarkerEnabled
            && timelineContext.viewState.bindings.hasNewMessagesAtBottom
    }
    
    @ViewBuilder
    private var composer: some View {
        if context.viewState.hasSuccessor {
            tombstonedDialogue
        } else if let roomAgent = context.viewState.roomAgent, roomAgent.isComposerClosed {
            RoomAgentComposerClosedView(arrival: roomAgent) // Leveragers
        } else if context.viewState.canSendMessage, !ProcessInfo.isRunningAccessibilityTests {
            // We are not sure why but when wrapped in the room screen the composer toolbar breaks the accessibility tests
            composerToolbar
                // Leveragers Voice
                .voiceCall(context.viewState.voiceCallButton, agentName: context.viewState.roomTitle) {
                    context.send(viewAction: .voiceCall)
                }
        } else {
            ComposerDisabledView()
        }
    }
    
    private var tombstonedDialogue: some View {
        VStack(spacing: 16) {
            Text(L10n.screenRoomTimelineTombstonedRoomMessage)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
            
            Button {
                context.send(viewAction: .displaySuccessorRoom)
            } label: {
                Text(L10n.screenRoomTimelineTombstonedRoomAction)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.compound(.primary, size: .medium))
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .highlight(gradient: .compound.info, borderColor: .compound.borderInfoSubtle)
    }
    
    @ViewBuilder
    private var loadingIndicator: some View {
        if timelineContext.viewState.showLoading {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.compound.textPrimary)
                .padding(16)
                .background(.ultraThickMaterial)
                .cornerRadius(8)
        }
    }
    
    private var hasTrailingToolbarItems: Bool {
        isMessageSelectionActive || context.viewState.shouldShowCallButton || context.viewState.roomThreadListEnabled
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let sidePanel, !isMessageSelectionActive {
            ToolbarItem(placement: .topBarLeading) {
                NavigationSidePanelButton(sidePanel: sidePanel)
            }
        }
        
        // .principal + .primaryAction works better than .navigation leading + trailing
        // as the latter disables interaction in the action button for rooms with long names
        ToolbarItem(placement: .principal) {
            RoomHeaderView(roomName: context.viewState.roomTitle,
                           roomAvatar: context.viewState.roomAvatar,
                           dmRecipientDetails: context.viewState.dmRecipientDetails,
                           roomHistorySharingState: context.viewState.roomHistorySharingState,
                           mediaProvider: context.mediaProvider,
                           balancesBackButton: !hasTrailingToolbarItems) {
                context.send(viewAction: .displayRoomDetails)
            }
            .disabled(isMessageSelectionActive) // The room details would cover the selection.
        }
        
        if isMessageSelectionActive {
            TimelineMessageSelectionToolbar {
                timelineContext.send(viewAction: .clearMessageSelection)
            }
        } else {
            roomActions
        }
    }
    
    @ToolbarContentBuilder
    private var roomActions: some ToolbarContent {
        if !ProcessInfo.processInfo.isiOSAppOnMac || context.viewState.isNativeCallingEnabled {
            if context.viewState.shouldShowCallButton {
                RoomCallControlsToolbar(viewState: context.viewState) { isVoiceCall in
                    context.send(viewAction: .displayCall(isVoiceCall: isVoiceCall))
                }
            }
        }
        
        if context.viewState.roomThreadListEnabled {
            if #available(iOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            
            ToolbarItem(placement: .primaryAction) {
                Button {
                    context.send(viewAction: .displayThreadList)
                } label: {
                    CompoundIcon(\.threads)
                }
            }
        }
    }
}

// MARK: - Previews

struct RoomScreen_Previews: PreviewProvider, TestablePreview {
    static let viewModels = makeViewModels()
    static let readOnlyViewModels = makeViewModels(canSendMessage: false)
    static let tombstonedViewModels = makeViewModels(hasSuccessor: true)
    static let selectingViewModels = makeViewModels(hasPinnedEvents: true, isSelecting: true)
    static let composerViewModel = ComposerToolbarViewModel.mock()
    
    static var previews: some View {
        ElementNavigationStack {
            RoomScreen(context: viewModels.room.context,
                       timelineContext: viewModels.timeline.context,
                       composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
        .previewDisplayName("Normal")
        
        ElementNavigationStack {
            RoomScreen(context: readOnlyViewModels.room.context,
                       timelineContext: readOnlyViewModels.timeline.context,
                       composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
        .previewDisplayName("Read-only")
        .snapshotPreferences(expect: readOnlyViewModels.room.context.$viewState.map { !$0.canSendMessage })
        
        ElementNavigationStack {
            RoomScreen(context: tombstonedViewModels.room.context,
                       timelineContext: tombstonedViewModels.timeline.context,
                       composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
        .previewDisplayName("Tombstoned")
        .snapshotPreferences(expect: tombstonedViewModels.room.context.$viewState.map(\.hasSuccessor))
        
        ElementNavigationStack {
            RoomScreen(context: selectingViewModels.room.context,
                       timelineContext: selectingViewModels.timeline.context,
                       composerToolbar: ComposerToolbar(context: composerViewModel.context))
        }
        .previewDisplayName("Selecting")
        .snapshotPreferences(expect: selectingViewModels.timeline.context.$viewState.map(\.messageSelection.isActive))
    }
    
    static func makeViewModels(canSendMessage: Bool = true, hasSuccessor: Bool = false, hasPinnedEvents: Bool = false, isSelecting: Bool = false) -> ViewModels {
        let roomProxyMock = JoinedRoomProxyMock(.init(id: "stable_id",
                                                      name: "Preview room",
                                                      hasOngoingCall: true,
                                                      pinnedEventIDs: hasPinnedEvents ? ["$pinned"] : [],
                                                      successor: hasSuccessor ? .init(roomId: UUID().uuidString, reason: nil) : nil,
                                                      powerLevelsConfiguration: .init(canUserSendMessage: canSendMessage)))
        let roomViewModel = RoomScreenViewModel.mock(roomProxyMock: roomProxyMock)
        
        let timelineController = TimelineControllerMock(.init())
        let timelineViewModel = TimelineViewModel(roomProxy: roomProxyMock,
                                                  timelineController: timelineController,
                                                  userSession: UserSessionMock(.init()),
                                                  mediaPlayerProvider: MediaPlayerProviderMock(),
                                                  userIndicatorController: UserIndicatorControllerMock(),
                                                  appMediator: AppMediatorMock(.init()),
                                                  analyticsService: AnalyticsServiceMock(.init()),
                                                  emojiProvider: EmojiProvider(userSettings: .mock()),
                                                  linkMetadataProvider: LinkMetadataProvider(userSession: UserSessionMock(.init())),
                                                  timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        
        if isSelecting {
            let eventIDs = timelineController.timelineItems.compactMap { ($0 as? EventBasedTimelineItemProtocol)?.id.eventID }
            timelineViewModel.state.messageSelection.isActive = true
            timelineViewModel.state.messageSelection.selectedEventIDs = Set(eventIDs.prefix(2))
        }
        
        return .init(room: roomViewModel, timeline: timelineViewModel)
    }
    
    struct ViewModels {
        let room: RoomScreenViewModelProtocol
        let timeline: TimelineViewModelProtocol
    }
}

/// Leveragers: lets the floating composer sit low, over the home indicator area, like the room view of Grok.
/// Bars always keep their content above the home indicator, so the composer is moved down into it,
/// except while the keyboard is shown.
struct LowFloatingComposerModifier: ViewModifier {
    @State private var isKeyboardVisible = false
    @State private var homeIndicatorHeight: CGFloat = 0
    
    /// The gap kept between the composer and the bottom of the screen, the same as the home screen search field.
    private let bottomMargin: CGFloat = 29
    /// The gap kept between the composer and the keyboard.
    private let keyboardMargin: CGFloat = 10
    
    func body(content: Content) -> some View {
        if #available(iOS 26, *), LeveragersTheme.hasTranslucentRoomBars {
            content
                .padding(.bottom, isKeyboardVisible ? keyboardMargin : -max(0, homeIndicatorHeight - bottomMargin))
                .introspect(.window, on: .supportedVersions) { window in
                    if homeIndicatorHeight != window.safeAreaInsets.bottom {
                        homeIndicatorHeight = window.safeAreaInsets.bottom
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    isKeyboardVisible = true
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    isKeyboardVisible = false
                }
        } else {
            content
        }
    }
}
