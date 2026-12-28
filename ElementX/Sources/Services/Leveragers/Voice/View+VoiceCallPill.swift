//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceUI
import SwiftUI

extension View {
    /// Keeps the pill of a minimized call above this composer, however tall.
    func staysBelowCallPill() -> some View {
        modifier(CallPillComposerModifier())
    }
    
    /// Moves the content of a screen clear of the pill of a minimized call.
    func makesRoomForCallPill() -> some View {
        modifier(CallPillRoomModifier())
    }
}

private struct CallPillComposerModifier: ViewModifier {
    @State private var id = UUID()
    @State private var top: CGFloat?
    @State private var isOnScreen = false
    
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { newTop in
                top = newTop
                if isOnScreen {
                    VoiceCallState.shared.composerTops[id] = newTop
                }
            }
            .onAppear {
                // Behind another screen, the position didn't change: it isn't told again on the way back.
                isOnScreen = true
                VoiceCallState.shared.composerTops[id] = top
            }
            .onDisappear {
                isOnScreen = false
                VoiceCallState.shared.composerTops[id] = nil
            }
    }
}

private struct CallPillRoomModifier: ViewModifier {
    private var edge: VerticalEdge? {
        VoiceCallState.shared.pillEdge
    }
    
    func body(content: Content) -> some View {
        content
            .safeAreaPadding(.top, edge == .top ? CallPillView.height + 16 : 0)
            .safeAreaPadding(.bottom, edge == .bottom ? CallPillView.height + 76 : 0)
            .animation(.elementDefault, value: edge)
    }
}
