//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the home of compact layouts, a panel under the conversation, which slides aside like a card.
@Observable final class NavigationSidePanel {
    /// Open from the start: without a conversation the panel is all there is to use.
    fileprivate(set) var isOpen = true
    /// Whether the panel takes the whole screen, as there is no conversation to go back to.
    fileprivate(set) var isFullWidth = true
    /// Whether the current layout has the panel, as the wider ones show the rooms beside the conversation.
    var isAvailable = true
    /// Whether another room than the displayed one has something new.
    var showsUnreadDot = false
    
    var isCoveringConversation: Bool {
        isOpen && isAvailable
    }
    
    fileprivate var dragTranslation: CGFloat?
    
    /// Opens the panel beside the conversation.
    func open() {
        settle(isOpen: true)
    }
    
    /// Opens the panel over the whole screen, once the conversation is gone.
    func openFullWidth() {
        settle(isOpen: true, isFullWidth: true)
    }
    
    func close() {
        settle(isOpen: false, isFullWidth: isFullWidth)
    }
    
    /// Follows a drag to its end, as far as its speed would take it.
    func endDrag(translation: CGFloat, velocity: CGFloat) {
        let predictedTranslation = translation + velocity * 0.2
        settle(isOpen: isOpen ? predictedTranslation >= -120 : predictedTranslation > 120)
    }
    
    private func settle(isOpen: Bool, isFullWidth: Bool = false) {
        guard isOpen != self.isOpen || isFullWidth != self.isFullWidth || dragTranslation != nil else { return }
        
        if !self.isOpen, dragTranslation == nil {
            self.isFullWidth = isFullWidth // Still hidden, its rows don't have to be seen resizing.
        }
        
        withAnimation(UIAccessibility.isReduceMotionEnabled ? .none : .snappy(duration: 0.3)) {
            self.isOpen = isOpen
            self.isFullWidth = isFullWidth
            dragTranslation = nil
        } completion: {
            if !self.isOpen {
                self.isFullWidth = false // Ready to open beside the conversation.
            }
        }
    }
}

extension EnvironmentValues {
    /// The panel that the current screen is in, or can open instead of going back, if any.
    @Entry var sidePanel: NavigationSidePanel?
    /// Whether the current view is the panel's content.
    @Entry var isInSidePanel = false
}

/// Shows the panel beside the content, which is pushed towards the trailing edge and stays partly visible.
struct NavigationSidePanelContainer<Panel: View, Content: View>: View {
    let sidePanel: NavigationSidePanel
    @ViewBuilder let panel: Panel
    @ViewBuilder let content: Content
    
    @State private var containerWidth: CGFloat = 0
    @State private var topSafeArea: CGFloat = 0
    
    private var panelWidth: CGFloat {
        min(containerWidth * 0.86, 380)
    }
    
    /// Full width, the content goes a little further to take its shadow off the screen.
    private var openOffset: CGFloat {
        sidePanel.isFullWidth ? containerWidth + 24 : panelWidth
    }
    
    /// Whether the panel is open with a conversation to go back to.
    private var isBesideConversation: Bool {
        sidePanel.isOpen && !sidePanel.isFullWidth
    }
    
    private var offset: CGFloat {
        let base = sidePanel.isOpen ? openOffset : 0
        return min(max(base + (sidePanel.dragTranslation ?? 0), 0), openOffset)
    }
    
    private var progress: CGFloat {
        openOffset > 0 ? offset / openOffset : 0
    }
    
    /// The corners follow the screen's, which are square on devices with a home button.
    private var cardShape: UnevenRoundedRectangle {
        let radius = (topSafeArea > 30 ? 48.0 : 22.0) * min(progress * 5, 1)
        return UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
    }
    
    var body: some View {
        content
            // The panel's keyboard doesn't push the conversation.
            .ignoresSafeArea(sidePanel.isOpen ? .all : .container)
            .accessibilityHidden(sidePanel.isOpen)
            .overlay { veil }
            .clipShape(cardShape)
            .background {
                cardShape
                    .fill(.compound.bgCanvasDefault)
                    .shadow(color: .black.opacity(0.16 * progress), radius: 18, x: -2)
            }
            .overlay {
                cardShape
                    .strokeBorder(.compound.borderDisabled, lineWidth: 0.5)
                    .opacity(progress)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea(sidePanel.isOpen ? .all : .container)
            .offset(x: offset)
            .background(alignment: .leading) {
                panel
                    .environment(\.isInSidePanel, true)
                    .environment(\.sidePanel, sidePanel)
                    .frame(width: sidePanel.isFullWidth ? containerWidth : panelWidth)
                    .offset(x: (progress - 1) * 40)
                    .opacity(progress > 0 ? 1 : 0) // Otherwise seen through the conversation's keyboard.
                    .accessibilityHidden(!sidePanel.isOpen)
                    .accessibilityAction(.escape) {
                        if !sidePanel.isFullWidth {
                            sidePanel.close()
                        }
                    }
            }
            .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
            .gesture(NavigationSidePanelGesture(sidePanel: sidePanel, opens: false))
            .onGeometryChange(for: CGSize.self) { .init(width: $0.size.width, height: $0.safeAreaInsets.top) } action: { size in
                containerWidth = size.width
                topSafeArea = size.height
            }
            .onChange(of: sidePanel.isOpen || sidePanel.dragTranslation != nil) { _, isVisible in
                // The panel doesn't open over the conversation's keyboard, and takes its own away when closing.
                guard isVisible else { return }
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            // The conversation is drawn from edge to edge, so the widths are the screen's in landscape too.
            .ignoresSafeArea(.container, edges: .horizontal)
    }
    
    /// Fades the conversation while the panel is open, a tap on it closes the panel.
    private var veil: some View {
        Color.compound.bgCanvasDefault
            .opacity(0.6 * progress)
            .contentShape(.rect)
            .onTapGesture { sidePanel.close() }
            .allowsHitTesting(isBesideConversation)
            .accessibilityHidden(!isBesideConversation)
            .accessibilityLabel(L10n.actionClose)
            .accessibilityAddTraits(.isButton)
    }
}

/// An empty conversation, shown while the opened one loads.
struct NavigationSidePanelPlaceholder: View {
    let sidePanel: NavigationSidePanel
    
    var body: some View {
        Color.compound.bgCanvasDefault
            .ignoresSafeArea()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composer
                    .modifier(LowFloatingComposerModifier())
            }
            .contentShape(.rect)
            .opensSidePanelOnSwipe(sidePanel)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationSidePanelButton(sidePanel: sidePanel)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
    }
    
    /// Looks like the conversation's, which takes its place, but can't be used.
    private var composer: some View {
        HStack(spacing: 8) {
            composerIcon(\.plus)
            
            Text(L10n.richTextEditorComposerPlaceholder)
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            composerIcon(\.micOnSolid)
        }
        .modifier(FloatingComposerModifier(isActive: true))
        .padding(.horizontal, 24)
        .accessibilityHidden(true)
    }
    
    private func composerIcon(_ icon: KeyPath<CompoundIcons, Image>) -> some View {
        CompoundIcon(icon, size: .medium, relativeTo: .compound.headingLG)
            .foregroundStyle(.compound.iconPrimary)
            .scaledPadding(6, relativeTo: .compound.headingLG)
            .background(.compound.bgSubtleSecondary, in: .circle)
    }
}

/// The button taking the place of the back button.
struct NavigationSidePanelButton: View {
    let sidePanel: NavigationSidePanel
    
    var body: some View {
        Button { sidePanel.open() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Capsule().frame(width: 19, height: 2)
                Capsule().frame(width: 12, height: 2)
            }
            .frame(width: 24, height: 24)
            .foregroundStyle(.compound.iconPrimary)
            .overlay(alignment: .topTrailing) {
                if sidePanel.showsUnreadDot {
                    Circle()
                        .fill(.compound.iconAccentPrimary)
                        .frame(width: 9, height: 9)
                        .offset(x: 3, y: -1)
                }
            }
        }
        .accessibilityLabel(LeveragersL10n.sidePanelOpen)
        .accessibilityValue(sidePanel.showsUnreadDot ? L10n.a11yNotificationsNewMessages : "")
        .accessibilityIdentifier(A11yIdentifiers.roomScreen.openSidePanel)
    }
}

extension View {
    /// Opens the panel by swiping towards the trailing edge anywhere on the view.
    func opensSidePanelOnSwipe(_ sidePanel: NavigationSidePanel?) -> some View {
        gesture(NavigationSidePanelGesture(sidePanel: sidePanel, opens: true))
    }
}

/// A horizontal drag moving the panel, which leaves the vertical ones to the scroll views.
private struct NavigationSidePanelGesture: UIGestureRecognizerRepresentable {
    let sidePanel: NavigationSidePanel?
    /// Whether the drag opens the panel, towards the trailing edge, or closes it.
    let opens: Bool
    
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        let coordinator = Coordinator(opens: opens)
        coordinator.sidePanel = sidePanel
        return coordinator
    }
    
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }
    
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.sidePanel = sidePanel
    }
    
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard let sidePanel, !sidePanel.isOpen || !sidePanel.isFullWidth else { return } // Nothing to go back to.
        
        // In the window, as the dragged content moves along with the finger.
        let translation = recognizer.translation(in: nil).x * recognizer.trailingDirection
        
        switch recognizer.state {
        case .began, .changed:
            sidePanel.dragTranslation = translation
        case .ended:
            sidePanel.endDrag(translation: translation, velocity: recognizer.velocity(in: nil).x * recognizer.trailingDirection)
        case .cancelled, .failed:
            sidePanel.endDrag(translation: 0, velocity: 0)
        default:
            break
        }
    }
    
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let opens: Bool
        var sidePanel: NavigationSidePanel?
        
        init(opens: Bool) {
            self.opens = opens
        }
        
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let sidePanel, sidePanel.isOpen != opens, let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = recognizer.velocity(in: nil)
            guard abs(velocity.x) > abs(velocity.y) * 1.2 else { return false }
            // On the panel both directions count, even without effect: otherwise a swipe along a room would open it like a tap.
            return !opens || (velocity.x * recognizer.trailingDirection > 0 && !isOverScrolledContent(recognizer))
        }
        
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
        }
        
        /// Whether the finger is on something that can still scroll back horizontally, such as a table or a code block.
        private func isOverScrolledContent(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let rootView = recognizer.view else { return false }
            var view = rootView.hitTest(recognizer.location(in: rootView), with: nil)
            while let current = view {
                if let scrollView = current as? UIScrollView, scrollView.hasContentTowardsLeadingEdge(trailingDirection: recognizer.trailingDirection) {
                    return true
                }
                view = current.superview
            }
            return false
        }
    }
}

private extension UIGestureRecognizer {
    /// The sign of a movement towards the trailing edge, where the panel pushes the conversation: negative in right-to-left languages.
    var trailingDirection: CGFloat {
        view?.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
    }
}

private extension UIScrollView {
    func hasContentTowardsLeadingEdge(trailingDirection: CGFloat) -> Bool {
        if trailingDirection > 0 {
            contentOffset.x > -adjustedContentInset.left + 1
        } else {
            contentOffset.x < contentSize.width - bounds.width + adjustedContentInset.right - 1
        }
    }
}

// MARK: - Previews

struct NavigationSidePanelPlaceholder_Previews: PreviewProvider, TestablePreview {
    static let sidePanel = NavigationSidePanel()
    
    static var previews: some View {
        ElementNavigationStack {
            NavigationSidePanelPlaceholder(sidePanel: sidePanel)
        }
    }
}
