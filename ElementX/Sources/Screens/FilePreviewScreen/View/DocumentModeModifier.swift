//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import QuickLook
import SwiftUI

extension View {
    /// Leveragers: previews a media file like `timelineMediaPreview`, except a file opened on iPad, which shows beside
    /// the conversation as in Element Web's document mode, the room list hidden.
    /// - Parameter isCoveringConversation: Set to whether the preview hides the conversation, rather than showing beside it.
    func timelineMediaPreviewOrDocumentMode(viewModel: Binding<TimelineMediaPreviewViewModel?>, isCoveringConversation: Binding<Bool>) -> some View {
        modifier(DocumentModeModifier(viewModel: viewModel, isCoveringConversation: isCoveringConversation))
    }
}

private struct DocumentModeModifier: ViewModifier {
    @Binding var viewModel: TimelineMediaPreviewViewModel?
    @Binding var isCoveringConversation: Bool
    
    @Environment(\.hidesSidebar) private var hidesSidebar
    
    @State private var isFullScreen = false
    @State private var conversationWidth: CGFloat = Self.defaultConversationWidth
    @State private var dragStartWidth: CGFloat?
    
    private static let defaultConversationWidth: CGFloat = 380
    private static let minimumConversationWidth: CGFloat = 280
    private static let minimumDocumentWidth: CGFloat = 400
    private static let handleWidth: CGFloat = 12
    
    /// The preview to show beside the conversation, `nil` for a full-screen one (narrow screen, image, video, audio).
    private var documentViewModel: TimelineMediaPreviewViewModel? {
        guard AppSettings.hasDocumentMode, hidesSidebar != nil, let viewModel, viewModel.opensOnDocument else { return nil }
        return viewModel
    }
    
    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let totalWidth = geometry.size.width
            let width = clampedConversationWidth(conversationWidth, totalWidth: totalWidth)
            // Too narrow for both, the document takes the whole width as in full screen.
            let showsConversation = !isFullScreen && totalWidth >= Self.minimumConversationWidth + Self.minimumDocumentWidth
            
            // The conversation stays in place, so that the timeline keeps its scroll position.
            content
                .frame(width: documentViewModel == nil ? totalWidth : width)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Covered by the document, the conversation is left out of VoiceOver.
                .accessibilityHidden(documentViewModel != nil && !showsConversation)
                .onChange(of: viewModel != nil && (documentViewModel == nil || !showsConversation), initial: true) { isCoveringConversation = $1 }
                .overlay(alignment: .trailing) {
                    if let documentViewModel {
                        HStack(spacing: 0) {
                            if showsConversation {
                                resizeHandle(totalWidth: totalWidth, currentWidth: width)
                            }
                            DocumentModeView(context: documentViewModel.context,
                                             viewModel: documentViewModel,
                                             isFullScreen: $isFullScreen) {
                                viewModel = nil
                            }
                            // A file opened while another is shown gets its own preview, rather than
                            // the pane keeping the first one's (it is only made once per identity).
                            .id(documentViewModel.instanceID)
                        }
                        .frame(width: showsConversation ? totalWidth - width : totalWidth)
                        .transition(.move(edge: .trailing))
                    }
                }
        }
        .timelineMediaPreview(viewModel: documentViewModel == nil ? $viewModel : .constant(nil))
        .animation(.elementDefault, value: documentViewModel?.instanceID)
        .animation(.elementDefault, value: isFullScreen)
        .onChange(of: documentViewModel?.instanceID) { _, instanceID in
            isFullScreen = false
            hidesSidebar?(instanceID != nil)
        }
        .onAppear {
            // Back from a screen pushed over the room (room details…) with a document still open:
            // the room list hidden on leaving is hidden again.
            if documentViewModel != nil {
                hidesSidebar?(true)
            }
        }
        .onDisappear {
            if documentViewModel != nil {
                hidesSidebar?(false)
            }
        }
    }
    
    /// The line between the conversation and the document, dragged to share the width between them.
    private func resizeHandle(totalWidth: CGFloat, currentWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color.compound.borderInteractiveSecondary)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .frame(width: Self.handleWidth)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let startWidth = dragStartWidth ?? currentWidth
                    dragStartWidth = startWidth
                    conversationWidth = clampedConversationWidth(startWidth + value.translation.width, totalWidth: totalWidth)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                })
            .onTapGesture(count: 2) {
                conversationWidth = Self.defaultConversationWidth
            }
            .accessibilityElement()
            .accessibilityLabel(LeveragersL10n.documentModeResizeHandle)
            .accessibilityValue(Text(currentWidth, format: .number.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 40 : -40
                conversationWidth = clampedConversationWidth(currentWidth + step, totalWidth: totalWidth)
            }
    }
    
    private func clampedConversationWidth(_ width: CGFloat, totalWidth: CGFloat) -> CGFloat {
        let maximumWidth = max(Self.minimumConversationWidth, totalWidth - Self.minimumDocumentWidth - Self.handleWidth)
        return min(max(width, Self.minimumConversationWidth), maximumWidth)
    }
}

/// The document beside the conversation: its name, buttons for full screen, details (save, share…) and closing, then the file.
private struct DocumentModeView: View {
    @ObservedObject var context: TimelineMediaPreviewViewModel.Context
    let viewModel: TimelineMediaPreviewViewModel
    @Binding var isFullScreen: Bool
    let onClose: () -> Void
    
    private var mediaItem: TimelineMediaPreviewItem.Media? {
        context.viewState.currentItem.mediaItem
    }
    
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            DocumentModePane(viewModel: viewModel)
        }
        .background(Color.compound.bgCanvasDefault)
    }
    
    private var header: some View {
        HStack(spacing: 16) {
            Text(mediaItem?.filename ?? L10n.commonLoadingMore)
                .font(.compound.bodyLGSemibold)
                .foregroundStyle(.compound.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            Button { isFullScreen.toggle() } label: {
                CompoundIcon(isFullScreen ? \.collapse : \.expand)
            }
            .accessibilityLabel(isFullScreen ? LeveragersL10n.documentModeExitFullScreen : LeveragersL10n.documentModeFullScreen)
            
            if let mediaItem {
                Button { context.send(viewAction: .showItemDetails(mediaItem)) } label: {
                    CompoundIcon(\.info)
                }
                .accessibilityLabel(L10n.a11yViewDetails)
            }
            
            Button(action: onClose) {
                CompoundIcon(\.close)
            }
            .accessibilityLabel(L10n.actionClose)
        }
        .buttonStyle(.compound(.tertiary, size: .toolbarIcon))
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }
}

/// The media preview embedded rather than presented over the screen.
private struct DocumentModePane: UIViewControllerRepresentable {
    let viewModel: TimelineMediaPreviewViewModel
    
    func makeUIViewController(context: Context) -> ContainerController {
        ContainerController(viewModel: viewModel)
    }
    
    func updateUIViewController(_ uiViewController: ContainerController, context: Context) { }
    
    final class ContainerController: UIViewController, QLPreviewControllerDelegate {
        private let previewController: TimelineMediaPreviewController
        
        init(viewModel: TimelineMediaPreviewViewModel) {
            previewController = TimelineMediaPreviewController(context: viewModel.context)
            super.init(nibName: nil, bundle: nil)
        }
        
        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override func viewDidLoad() {
            super.viewDidLoad()
            
            previewController.delegate = self
            addChild(previewController)
            view.addSubview(previewController.view)
            previewController.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                previewController.view.topAnchor.constraint(equalTo: view.topAnchor),
                previewController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                previewController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                previewController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
            ])
            previewController.didMove(toParent: self)
        }
        
        func previewController(_ controller: QLPreviewController, editingModeFor previewItem: QLPreviewItem) -> QLPreviewItemEditingMode {
            .disabled
        }
    }
}
