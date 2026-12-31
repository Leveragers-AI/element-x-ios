//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Compound
import MatrixRustSDK
import SwiftUI
import WysiwygComposer

struct ComposerToolbar: View {
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    
    @ObservedObject var context: ComposerToolbarViewModel.Context
    
    // Leveragers Voice
    private var voiceCallState = VoiceCallButtonState.hidden
    private var voiceCallButton: VoiceCallToolbarButton?
    
    @FocusState private var composerFocused: Bool
    @State private var frame: CGRect = .zero
    /// The size of the floating composer's buttons, which scale like this.
    @ScaledMetric(relativeTo: .title2) private var floatingButtonSize = 32.0
    @State private var topBarWidth: CGFloat = .zero
    
    /// Leveragers: a second tap this soon is for the button that was there before.
    static let doubleTapInterval = 0.5
    /// When the voice message took the place of the text, or the other way round.
    @State private var voiceMessageModeDate = Date.distantPast
    
    /// - When Liquid Glass is available, the buttons and composer are all 44pt x 44pt.
    /// - On iOS 18 and below, the main buttons are 30pt x 30pt and the composer is 42pt high, so some
    ///   additional padding is required to centre the buttons vertically when there's a single line of text,
    ///   but preserve their position (using bottom alignment) when there's 2 or more lines of text.
    private var buttonVerticalPadding: CGFloat {
        // Leveragers: centres the smaller buttons on a single line of the floating composer.
        LeveragersTheme.hasFloatingComposer ? 1.5 : (Compound.supportsGlass ? 0 : 6)
    }
    
    /// - When Liquid Glass is available, the buttons and composer are all 44pt x 44pt.
    /// - On iOS 18 and below, the trailing button is 36pt x 36pt and the composer is 42pt high, so some
    ///   additional padding is required to centre the button (and maintain alignment as described above).
    private var trailingButtonVerticalPadding: CGFloat {
        LeveragersTheme.hasFloatingComposer ? 1.5 : (Compound.supportsGlass ? 0 : 3)
    }
    
    init(context: ComposerToolbarViewModel.Context) {
        self.context = context
    }
    
    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                if isFloating {
                    // Across the whole capsule, above the attachment button, the text and the send button.
                    MessageComposer.header(for: context.viewState.composerMode, cancellationAction: cancelComposerMode)
                        .padding(.horizontal, 4)
                        .animation(.noAnimation, value: context.viewState.composerMode)
                }
                
                topBar
            }
            .modifier(FloatingComposerModifier(isActive: isFloating))
            
            if context.composerFormattingEnabled {
                if verticalSizeClass != .compact,
                   context.composerExpanded {
                    suggestionView
                        .padding(.leading, -5)
                        .padding(.trailing, -8)
                }
                bottomBar
            }
        }
        // Leveragers: a narrower floating composer, with room on both sides.
        .padding(.horizontal, isFloating ? 24 : 12)
        .padding(.bottom, context.composerFormattingEnabled ? 8 : (LeveragersTheme.hasTranslucentRoomBars ? 0 : 12))
        .background {
            if context.composerFormattingEnabled {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(Color.compound.borderInteractiveSecondary, lineWidth: 0.5)
                    .ignoresSafeArea()
            }
        }
        .readFrame($frame)
        .safeAreaInset(edge: .top) {
            if !context.viewState.isRoomEncrypted {
                Label {
                    Text(L10n.commonNotEncrypted)
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                } icon: {
                    CompoundIcon(\.lockOff, size: .xSmall, relativeTo: .compound.bodyMD)
                        .foregroundStyle(.compound.iconInfoPrimary)
                }
                .padding(4.0)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if verticalSizeClass != .compact, !context.composerExpanded {
                    suggestionView
                        .offset(y: -frame.height)
                }
            }
        }
        .disabled(!context.viewState.canSend)
        .alert(item: $context.alertInfo)
    }
    
    /// Leveragers Voice: adds the button calling the room's agent after the voice message button.
    func voiceCall(_ state: VoiceCallButtonState, agentName: String, action: @escaping () -> Void) -> Self {
        var copy = self
        copy.voiceCallState = state
        copy.voiceCallButton = VoiceCallToolbarButton(agentName: agentName, action: action)
        return copy
    }
    
    private var suggestionView: some View {
        CompletionSuggestionView(mediaProvider: context.mediaProvider,
                                 items: context.viewState.suggestions,
                                 showBackgroundShadow: !context.composerExpanded) { suggestion in
            context.send(viewAction: .selectedSuggestion(suggestion))
        }
    }
    
    private var topBar: some View {
        topBarLayout {
            mainTopBarContent
            
            if !context.composerFormattingEnabled {
                if context.viewState.showSendButton {
                    HStack(spacing: voiceButtonsSpacing) {
                        voiceMessagePauseButton
                        if showsVoiceMessageButtonWhileWriting {
                            voiceMessageRecordingButton(mode: .idle)
                        }
                        sendButton
                    }
                    .scaledPadding(.vertical, trailingButtonVerticalPadding, relativeTo: .compound.headingLG)
                } else {
                    voiceButtons
                        .scaledPadding(.vertical, trailingButtonVerticalPadding, relativeTo: .compound.headingLG)
                }
            }
        }
        .animation(.linear(duration: 0.15), value: context.viewState.composerMode)
        // Leveragers: larger buttons would leave no room for the voice message itself.
        .dynamicTypeSize(...(context.viewState.isVoiceMessageModeActivated ? .xxLarge : .accessibility5))
        .onChange(of: context.viewState.isVoiceMessageModeActivated) { voiceMessageModeDate = .now }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { topBarWidth = $0 }
    }
    
    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 4) {
            closeRTEButton
            
            FormattingToolbar(formatItems: context.formatItems) { action in
                context.send(viewAction: .composerAction(action: action.composerAction))
            }
            .padding(.horizontal, 5)
            
            sendButton
        }
    }
    
    private var isFloating: Bool {
        LeveragersTheme.hasFloatingComposer && !context.composerFormattingEnabled
    }
    
    private let topBarSpacing = 12.0
    private let voiceButtonsSpacing = 8.0
    
    /// Leveragers: the text takes the whole width above the buttons while replying or editing, and from its second line.
    private var isTextAboveButtons: Bool {
        guard isFloating else { return false }
        
        return switch context.viewState.composerMode {
        case .reply, .edit: true
        case .default: isTextWrappingBetweenButtons
        case .recordVoiceMessage, .previewVoiceMessage: false
        }
    }
    
    private var isTextWrappingBetweenButtons: Bool {
        // Always measured between the buttons, wherever the text is now. Otherwise a text that fits on
        // one line only above the buttons would keep moving up and down.
        let buttonsWidth = floatingButtonSize + writingButtonsWidth
        let width = topBarWidth - buttonsWidth - 2 * (topBarSpacing + MessageComposer.floatingHorizontalPadding)
        return context.plainComposerText.needsSeveralLines(width: width)
    }
    
    /// Leveragers: the voice message button stays next to the send button, except while editing as recording drops the edit.
    private var showsVoiceMessageButtonWhileWriting: Bool {
        guard isFloating, voiceCallState != .duringCall else { return false }
        
        return switch context.viewState.composerMode {
        case .default, .reply: true
        case .edit, .recordVoiceMessage, .previewVoiceMessage: false
        }
    }
    
    private var writingButtonsWidth: CGFloat {
        showsVoiceMessageButtonWhileWriting ? floatingButtonSize * 2 + voiceButtonsSpacing : floatingButtonSize
    }
    
    private var trailingButtonsWidth: CGFloat {
        if context.viewState.showSendButton {
            return writingButtonsWidth
        }
        
        return switch voiceCallState {
        case .hidden: floatingButtonSize
        case .available: floatingButtonSize * 2 + voiceButtonsSpacing
        case .duringCall: 0
        }
    }
    
    private func cancelComposerMode() {
        switch context.viewState.composerMode {
        case .edit:
            context.send(viewAction: .cancelEdit)
        case .reply:
            context.send(viewAction: .cancelReply)
        default:
            break
        }
    }
    
    private var topBarLayout: some Layout {
        HStackLayout(alignment: .bottom, spacing: topBarSpacing)
    }
    
    private var mainTopBarContent: some View {
        ZStack(alignment: .bottom) {
            topBarLayout {
                if !context.composerFormattingEnabled {
                    RoomAttachmentPicker(context: context)
                        .scaledPadding(.vertical, buttonVerticalPadding, relativeTo: .compound.headingLG)
                }
                messageComposer
                    // Moved above the buttons by its padding, as another container would take the keyboard away.
                    .padding(.leading, isTextAboveButtons ? 8 - floatingButtonSize - topBarSpacing : 0)
                    .padding(.trailing, isTextAboveButtons ? 8 - trailingButtonsWidth - topBarSpacing : 0)
                    .padding(.bottom, isTextAboveButtons ? floatingButtonSize + 6 : 0)
                    // The text waiting behind a voice message doesn't make the composer higher.
                    .frame(height: isFloating && context.viewState.isVoiceMessageModeActivated ? 32 : nil, alignment: .top)
            }
            .opacity(context.viewState.isVoiceMessageModeActivated ? 0 : 1)
            
            if context.viewState.isVoiceMessageModeActivated {
                voiceMessageContent
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    
    private var closeRTEButton: some View {
        Button {
            context.composerFormattingEnabled = false
            context.composerExpanded = false
        } label: {
            CompoundIcon(\.close,
                         size: Compound.supportsGlass ? .medium : .small,
                         relativeTo: .compound.headingLG)
        }
        .buttonStyle(ComposerToolbarButtonStyle())
        .accessibilityLabel(L10n.richTextEditorCloseFormattingOptions)
        .accessibilityIdentifier(A11yIdentifiers.roomScreen.composerToolbar.closeFormattingOptions)
    }
    
    private var sendButton: some View {
        SendButton(mode: context.viewState.sendButtonMode,
                   isCompact: isFloating,
                   usesActionColors: true, // Leveragers: as the call button, in dark mode too.
                   action: sendMessage)
            .accessibilityLabel(context.viewState.sendButtonAccessibilityLabel)
            .disabled(context.viewState.sendButtonDisabled)
            .animation(.linear(duration: 0.1).disabledDuringTests(), value: context.viewState.sendButtonDisabled)
            .keyboardShortcut(.return, modifiers: [.command])
            .accessibilityIdentifier(A11yIdentifiers.roomScreen.sendButton)
    }
    
    private var messageComposer: some View {
        MessageComposer(plainComposerText: $context.plainComposerText,
                        presendCallback: $context.presendCallback,
                        selectedRange: $context.selectedRange,
                        composerView: composerView,
                        mode: context.viewState.composerMode,
                        placeholder: placeholder,
                        composerFormattingEnabled: context.composerFormattingEnabled,
                        showResizeGrabber: context.composerFormattingEnabled,
                        isExpanded: $context.composerExpanded,
                        showsHeader: !isFloating) {
            sendMessage()
        } editAction: {
            context.send(viewAction: .editLastMessage)
        } pasteAction: { providers in
            context.send(viewAction: .handlePasteOrDrop(providers: providers))
        } cancellationAction: {
            cancelComposerMode()
        } onAppearAction: {
            context.send(viewAction: .composerAppeared)
        }
        .onDisappear {
            context.send(viewAction: .composerDisappeared)
        }
        .environmentObject(context)
        .focused($composerFocused)
        .accessibilityIdentifier(A11yIdentifiers.roomScreen.messageComposer)
        .onTapGesture {
            guard !composerFocused else { return }
            composerFocused = true
        }
        .onChange(of: context.composerFocused) { _, newValue in
            guard composerFocused != newValue else { return }
            
            composerFocused = newValue
        }
        .onChange(of: composerFocused) { _, newValue in
            context.composerFocused = newValue
        }
        .onChange(of: context.plainComposerText) {
            context.send(viewAction: .plainComposerTextChanged)
        }
        .onChange(of: context.composerFormattingEnabled) {
            context.send(viewAction: .didToggleFormattingOptions)
        }
        .onChange(of: context.selectedRange) {
            context.send(viewAction: .selectedTextChanged)
        }
        .onAppear {
            composerFocused = context.composerFocused
        }
    }
    
    private func sendMessage() {
        guard Date.now.timeIntervalSince(voiceMessageModeDate) > Self.doubleTapInterval else { return }
        
        // Allow the inner TextField do apply any final processing before
        // sending e.g. accepting current autocorrection.
        // Fixes https://github.com/element-hq/element-x-ios/issues/3216
        context.presendCallback?()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            context.send(viewAction: .sendMessage)
        }
    }
    
    private var placeholder: String {
        switch context.viewState.composerMode {
        case .reply(_, _, let isThread):
            return isThread ? L10n.actionReplyInThread : composerPlaceholder
        default:
            return composerPlaceholder
        }
    }
    
    private var composerPlaceholder: String {
        L10n.richTextEditorComposerPlaceholder
    }
    
    private var composerView: WysiwygComposerView {
        WysiwygComposerView(placeholder: placeholder,
                            placeholderColor: .compound.textSecondary,
                            viewModel: context.viewState.wysiwygViewModel,
                            itemProviderHelper: ItemProviderHelper(),
                            keyCommands: context.viewState.keyCommands) { provider in
            context.send(viewAction: .handlePasteOrDrop(providers: [provider]))
        }
    }
    
    private class ItemProviderHelper: WysiwygItemProviderHelper {
        func isPasteSupported(for itemProvider: NSItemProvider) -> Bool {
            itemProvider.isSupportedForPasteOrDrop
        }
    }
    
    // MARK: - Voice message
    
    @ViewBuilder
    private var voiceMessageContent: some View {
        // Display the voice message composer above to keep the focus and keep the keyboard open if it's already open.
        switch context.viewState.composerMode {
        case .recordVoiceMessage(let state):
            topBarLayout {
                voiceMessageTrashButton
                    .scaledPadding(.vertical, buttonVerticalPadding, relativeTo: .compound.headingLG)
                VoiceMessageRecordingComposer(recorderState: state)
                    .modifier(VoiceMessageRowModifier(verticalPadding: buttonVerticalPadding))
                    .modifier(VoiceMessageComposerStyleModifier(context: context))
            }
        case .previewVoiceMessage(let state, let levels, let phase):
            topBarLayout {
                if phase == .sending {
                    ProgressView()
                        .scaledFrame(size: 32, relativeTo: .compound.headingLG)
                        .scaledPadding(.vertical, buttonVerticalPadding, relativeTo: .compound.headingLG)
                        .accessibilityLabel(LeveragersL10n.voiceMessageSending)
                } else {
                    voiceMessageTrashButton
                        .scaledPadding(.vertical, buttonVerticalPadding, relativeTo: .compound.headingLG)
                }
                voiceMessagePreviewComposer(audioPlayerState: state, levels: levels, hasFailed: phase == .failed)
                    .modifier(VoiceMessageRowModifier(verticalPadding: buttonVerticalPadding))
                    .modifier(VoiceMessageComposerStyleModifier(context: context))
            }
            .disabled(phase == .sending)
        default:
            EmptyView()
        }
    }
    
    @ViewBuilder
    private var voiceButtons: some View {
        switch voiceCallState {
        case .hidden:
            voiceMessageRecordingButton(mode: .idle)
        case .available:
            HStack(spacing: voiceButtonsSpacing) {
                voiceMessageRecordingButton(mode: .idle)
                voiceCallButton
            }
        case .duringCall:
            // The call's pill holds its controls, and no voice message can be recorded.
            EmptyView()
        }
    }
    
    /// Leveragers: pauses the voice message, then resumes it.
    @ViewBuilder
    private var voiceMessagePauseButton: some View {
        switch context.viewState.composerMode {
        case .recordVoiceMessage:
            voiceMessageRecordingButton(mode: .recording)
        case .previewVoiceMessage(let state, _, .paused):
            voiceMessageRecordingButton(mode: .paused)
                .disabled(state.duration >= AudioRecorder.maximumRecordingTime)
        default:
            EmptyView()
        }
    }
    
    private func voiceMessageRecordingButton(mode: VoiceMessageRecordingButtonMode) -> some View {
        VoiceMessageRecordingButton(mode: mode) {
            context.send(viewAction: .voiceMessage(.startRecording))
        } stopRecording: {
            context.send(viewAction: .voiceMessage(.stopRecording))
        } resumeRecording: {
            context.send(viewAction: .voiceMessage(.resumeRecording))
        }
        .unavailableDuringVoiceCall(mode != .recording) // Leveragers Voice
    }
    
    private var voiceMessageTrashButton: some View {
        VoiceMessageTrashButton {
            context.send(viewAction: .voiceMessage(.deleteRecording))
        }
        .accessibilityLabel(L10n.a11yDelete)
    }
    
    private func voiceMessagePreviewComposer(audioPlayerState: AudioPlayerState, levels: [Float], hasFailed: Bool) -> some View {
        VoiceMessagePreviewComposer(playerState: audioPlayerState, levels: levels, hasFailed: hasFailed) {
            context.send(viewAction: .voiceMessage(.startPlayback))
        } onPause: {
            context.send(viewAction: .voiceMessage(.pausePlayback))
        } onSeek: { progress in
            context.send(viewAction: .voiceMessage(.seekPlayback(progress: progress)))
        } onScrubbing: { isScrubbing in
            context.send(viewAction: .voiceMessage(.scrubPlayback(scrubbing: isScrubbing)))
        }
        .unavailableDuringVoiceCall() // Leveragers Voice
    }
}

struct ComposerToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26, *) {
            configuration.label
                .modifier(GlassStyle())
        } else {
            configuration.label
                .modifier(FlatStyle(isPressed: configuration.isPressed))
        }
    }
    
    @available(iOS 26, *)
    private struct GlassStyle: ViewModifier {
        @Environment(\.isEnabled) private var isEnabled
        
        func body(content: Content) -> some View {
            if LeveragersTheme.hasFloatingComposer {
                // A quiet circle inside the floating composer, the capsule carries the depth.
                label(content: content)
                    .background(.compound.bgSubtleSecondary, in: .circle)
            } else if isEnabled {
                label(content: content)
                    .snapshotableGlassEffect(.regular.interactive(),
                                             snapshotBackground: .compound.bgSubtleSecondary,
                                             in: .circle)
            } else {
                label(content: content)
                    .background(.compound.bgSubtlePrimary, in: .circle)
            }
        }
        
        func label(content: Content) -> some View {
            content
                .foregroundStyle(isEnabled ? .compound.iconPrimary : .compound.iconDisabled)
                .scaledPadding(LeveragersTheme.hasFloatingComposer ? 6 : 10, relativeTo: .compound.headingLG)
        }
    }
    
    private struct FlatStyle: ViewModifier {
        @Environment(\.isEnabled) private var isEnabled
        
        let isPressed: Bool
        
        func body(content: Content) -> some View {
            content
                .foregroundStyle(.compound.iconOnSolidPrimary)
                .scaledPadding(5, relativeTo: .compound.headingLG)
                .background(backgroundColor(isPressed: isPressed), in: .circle)
        }
        
        private func backgroundColor(isPressed: Bool) -> Color {
            guard isEnabled else { return .compound.bgActionPrimaryDisabled }
            return isPressed ? .compound.bgActionPrimaryPressed : .compound.bgActionPrimaryRest
        }
    }
}

/// Leveragers: gives the voice message the height of the buttons next to it, so everything is centred on the same line.
private struct VoiceMessageRowModifier: ViewModifier {
    let verticalPadding: CGFloat
    
    @ScaledMetric(relativeTo: .title2) private var buttonSize = 32.0
    
    func body(content: Content) -> some View {
        content.frame(minHeight: LeveragersTheme.hasFloatingComposer ? buttonSize + 2 * verticalPadding : nil)
    }
}

/// Wraps the voice message composer in the same box as the text composer, with the reply header when replying.
private struct VoiceMessageComposerStyleModifier: ViewModifier {
    let context: ComposerToolbarViewModel.Context
    
    func body(content: Content) -> some View {
        content
            .messageComposerStyle(header: header, contentIncludesPadding: true)
    }
    
    private var header: MessageComposerReplyHeader? {
        context.viewState.voiceMessageReply.map { reply in
            MessageComposerReplyHeader(replyDetails: reply.replyDetails) {
                context.send(viewAction: .cancelReply)
            }
        }
    }
}

// MARK: - Previews

struct ComposerToolbar_Previews: PreviewProvider, TestablePreview {
    static let timelineViewModel = TimelineViewModel.mock
    
    static let viewModel = ComposerToolbarViewModel.mock()
    static let editingViewModel = ComposerToolbarViewModel.mock(message: "Hello, Wrold!", mockMode: .editing)
    static let multiLineViewModel = ComposerToolbarViewModel.mock(message: "Hello, World! This is a loooong message that wraps onto multiple lines.")
    static let voiceMessageRecordingViewModel = ComposerToolbarViewModel.mock(mockMode: .recordVoiceMessage)
    static let voiceMessagePreviewViewModel = ComposerToolbarViewModel.mock(mockMode: .previewVoiceMessage(.paused))
    static let voiceMessageUploadingViewModel = ComposerToolbarViewModel.mock(mockMode: .previewVoiceMessage(.sending))
    static let voiceMessageFailedViewModel = ComposerToolbarViewModel.mock(mockMode: .previewVoiceMessage(.failed))
    static let replyLoadingViewModel = ComposerToolbarViewModel.mock(mockMode: .reply(isLoading: true))
    static let replyLoadedViewModel = ComposerToolbarViewModel.mock(mockMode: .reply(isLoading: false))
    static let voiceMessageReplyViewModel = ComposerToolbarViewModel.mock(mockMode: .previewVoiceMessage(.paused, isReplying: true))
    
    static let suggestionsViewModel = ComposerToolbarViewModel.mock(hasSuggestions: true)
    static let disabledViewModel = ComposerToolbarViewModel.mock(canSend: false)
    
    static var previews: some View {
        VStack(spacing: 8) {
            ComposerToolbar(context: viewModel.context)
            ComposerToolbar(context: editingViewModel.context)
            ComposerToolbar(context: multiLineViewModel.context)
                .padding(.bottom)
            
            ComposerToolbar(context: voiceMessageRecordingViewModel.context)
            ComposerToolbar(context: voiceMessagePreviewViewModel.context)
            ComposerToolbar(context: voiceMessageUploadingViewModel.context)
            ComposerToolbar(context: voiceMessageFailedViewModel.context)
                .padding(.bottom)
            
            ComposerToolbar(context: disabledViewModel.context)
        }
        
        // Putting them in a VStack allows the completion suggestion preview to work properly in tests
        VStack(spacing: 8) {
            ComposerToolbar(context: suggestionsViewModel.context)
        }
        .previewDisplayName("With Suggestions")
        
        VStack(spacing: 8) {
            ComposerToolbar(context: replyLoadingViewModel.context)
            ComposerToolbar(context: replyLoadedViewModel.context)
            ComposerToolbar(context: voiceMessageReplyViewModel.context)
        }
        .environmentObject(timelineViewModel.context)
        .previewDisplayName("Reply")
    }
}

/// Leveragers: draws the composer as a single white capsule floating above the timeline.
/// The layout stays the same when inactive so the text field keeps its focus when toggling formatting.
struct FloatingComposerModifier: ViewModifier {
    let isActive: Bool
    
    // Fully rounded at the height of a single line, like the search field of the home screen.
    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            // The same glass as the system search field of the home screen, for a consistent bottom bar.
            content
                .padding(isActive ? 5 : 0)
                .glassEffect(isActive ? .regular : .identity, in: shape)
        } else {
            content
                .padding(isActive ? 5 : 0)
                .background {
                    shape
                        .fill(Color.white)
                        .overlay(shape.stroke(Color.compound.borderInteractiveSecondary, lineWidth: 0.5))
                        .shadow(color: Color.compound.textPrimary.opacity(0.08), radius: 18, y: 6)
                        .opacity(isActive ? 1 : 0)
                }
        }
    }
}
