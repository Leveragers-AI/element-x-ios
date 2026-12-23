//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

extension View {
    func unavailableDuringVoiceCall(_ applies: Bool = true) -> some View {
        modifier(UnavailableDuringVoiceCallModifier(callState: .shared, applies: applies))
    }
}

struct UnavailableDuringVoiceCallModifier: ViewModifier {
    let callState: VoiceCallState
    var applies = true
    
    @State private var isShowingReason = false
    
    func body(content: Content) -> some View {
        if applies, callState.isCallOpen {
            content
                .disabled(true)
                .opacity(0.45)
                .overlay {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { isShowingReason = true }
                }
                .popover(isPresented: $isShowingReason) {
                    Label(LeveragersL10n.voiceUnavailableDuringCall, systemImage: "phone.fill")
                        .font(.compound.bodySMSemibold)
                        .foregroundStyle(.compound.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .presentationCompactAdaptation(.popover)
                }
                .accessibilityHint(LeveragersL10n.voiceUnavailableDuringCall)
        } else {
            content
        }
    }
}
