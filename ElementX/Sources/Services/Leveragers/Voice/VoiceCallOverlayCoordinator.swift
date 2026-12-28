//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@preconcurrency import AgentVoiceCore
import AgentVoiceUI
import Observation
import SwiftUI

@MainActor @Observable
final class VoiceCallPresentation {
    var agentName = ""
    var agentAvatar: UIImage?
    var isMinimized = false
    /// Shared by the call screen and the pill, which are drawn in two places of the root view.
    var portraitNamespace: Namespace.ID?
    
    func reset(agentName: String) {
        self.agentName = agentName
        agentAvatar = nil
        isMinimized = false
    }
}

final class VoiceCallOverlayCoordinator: CoordinatorProtocol, MinimizedOverlayProviding {
    private let model: CallModel
    private let presentation: VoiceCallPresentation
    private let onMinimize: () -> Void
    private let onExpand: () -> Void
    private let onHangUp: () -> Void
    
    init(model: CallModel,
         presentation: VoiceCallPresentation,
         onMinimize: @escaping () -> Void,
         onExpand: @escaping () -> Void,
         onHangUp: @escaping () -> Void) {
        self.model = model
        self.presentation = presentation
        self.onMinimize = onMinimize
        self.onExpand = onExpand
        self.onHangUp = onHangUp
    }
    
    func toPresentable() -> AnyView {
        AnyView(VoiceCallOverlayScreen(model: model, presentation: presentation, onMinimize: onMinimize, onHangUp: onHangUp))
    }
    
    func toMinimizedPresentable() -> AnyView {
        AnyView(VoiceCallPillLayer(model: model, presentation: presentation, onExpand: onExpand, onHangUp: onHangUp))
    }
}

private struct VoiceCallOverlayScreen: View {
    let model: CallModel
    let presentation: VoiceCallPresentation
    let onMinimize: () -> Void
    let onHangUp: () -> Void
    
    @Namespace private var portraitNamespace
    
    var body: some View {
        ZStack {
            if !presentation.isMinimized {
                CallOverlayView(model: model,
                                agentName: presentation.agentName,
                                agentAvatar: presentation.agentAvatar,
                                startedAt: model.callStartedAt,
                                portraitNamespace: portraitNamespace,
                                onMinimize: onMinimize,
                                onHangUp: onHangUp)
                    .transition(.opacity)
            }
        }
        .onAppear { presentation.portraitNamespace = portraitNamespace }
    }
}

private struct VoiceCallPillLayer: View {
    let model: CallModel
    let presentation: VoiceCallPresentation
    let onExpand: () -> Void
    let onHangUp: () -> Void
    
    @State private var edge = VerticalEdge.top
    private let callState = VoiceCallState.shared
    
    var body: some View {
        CallPillOverlay(model: model,
                        agentName: presentation.agentName,
                        agentAvatar: presentation.agentAvatar,
                        startedAt: model.callStartedAt,
                        edge: $edge,
                        composerTop: callState.composerTops.values.min(),
                        portraitNamespace: presentation.portraitNamespace,
                        onExpand: onExpand,
                        onHangUp: onHangUp)
            .onChange(of: edge, initial: true) { callState.pillEdge = edge }
            .onDisappear { callState.pillEdge = nil }
            // Only a fade: the portrait already makes the move.
            .transition(.opacity)
    }
}
