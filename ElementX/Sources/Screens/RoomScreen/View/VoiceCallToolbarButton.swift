//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import SwiftUI

struct VoiceCallToolbarButton: View {
    let state: VoiceCallButtonState
    let agentName: String
    let action: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing = false
    
    private static let diameter: CGFloat = 34
    
    var body: some View {
        Button(action: action) {
            ZStack {
                if state == .inCall {
                    Circle()
                        .stroke(VoiceBrand.turquoise.opacity(isBreathing ? 0 : 0.7), lineWidth: 2)
                        .frame(width: Self.diameter, height: Self.diameter)
                        .scaleEffect(isBreathing ? 1.45 : 1)
                }
                
                Circle()
                    .fill(LinearGradient(colors: [Color(voiceHex: 0x25224F), VoiceBrand.navy],
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
                    .overlay {
                        Circle().strokeBorder(VoiceBrand.turquoise.opacity(0.35), lineWidth: 0.75)
                    }
                    .frame(width: Self.diameter, height: Self.diameter)
                    .shadow(color: VoiceBrand.turquoise.opacity(state == .busyElsewhere ? 0 : 0.35), radius: 6)
                
                glyph
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .saturation(state == .busyElsewhere ? 0 : 1)
            .opacity(state == .busyElsewhere ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .onAppear { updateBreathing() }
        .onChange(of: state) { updateBreathing() }
    }
    
    @ViewBuilder
    private var glyph: some View {
        if state == .inCall {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(VoiceBrand.turquoise)
                .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
        } else {
            Image(systemName: "phone.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(VoiceBrand.turquoise)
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
    
    private func updateBreathing() {
        guard state == .inCall, !reduceMotion else {
            isBreathing = false
            return
        }
        isBreathing = false
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
            isBreathing = true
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
