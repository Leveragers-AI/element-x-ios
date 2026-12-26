//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import SwiftUI

/// Calls the room's agent. Turquoise while that call is open: it then brings the call back.
struct VoiceCallToolbarButton: View {
    let state: VoiceCallButtonState
    let agentName: String
    let action: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var body: some View {
        Button(action: action) {
            Image(systemName: state == .inCall ? "waveform" : "phone.fill")
                .font(.system(size: 15, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: state == .inCall && !reduceMotion)
                .foregroundStyle(glyphColor)
                .frame(width: 34, height: 34)
                .background(backgroundColor, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.25), value: state)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(state == .busyElsewhere ? LeveragersL10n.voiceCallButtonOtherCall : "")
    }
    
    private var backgroundColor: Color {
        switch state {
        case .inCall: VoiceBrand.turquoise
        case .busyElsewhere: VoiceBrand.surfaceElevated
        case .hidden, .available: VoiceBrand.ink
        }
    }
    
    private var glyphColor: Color {
        switch state {
        case .inCall: VoiceBrand.navy
        case .busyElsewhere: VoiceBrand.inkFaint
        case .hidden, .available: VoiceBrand.canvas
        }
    }
    
    private var accessibilityLabel: String {
        switch state {
        case .inCall:
            LeveragersL10n.voiceCallButtonShowCall
        case .hidden, .available, .busyElsewhere:
            LeveragersL10n.voiceCallButton(agentName)
        }
    }
}

struct VoiceCallToolbarButton_Previews: PreviewProvider {
    static var previews: some View {
        HStack(spacing: 24) {
            VoiceCallToolbarButton(state: .available, agentName: "Atlas") { }
            VoiceCallToolbarButton(state: .inCall, agentName: "Atlas") { }
            VoiceCallToolbarButton(state: .busyElsewhere, agentName: "Atlas") { }
        }
        .padding()
    }
}
