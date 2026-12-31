//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

extension View {
    /// Keeps the pill of a minimized call above this composer, however tall.
    func staysBelowCallPill() -> some View {
        modifier(CallPillComposerModifier())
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
