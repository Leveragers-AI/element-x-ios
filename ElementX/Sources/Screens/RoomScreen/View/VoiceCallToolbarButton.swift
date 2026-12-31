//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import Compound
import SwiftUI

/// The button calling the room's agent, in the composer.
struct VoiceCallToolbarButton: View {
    let agentName: String
    let action: () -> Void
    
    @State private var appearanceDate = Date.distantPast
    
    var body: some View {
        Button {
            // It takes the place of the send button, whose second tap must not call the agent.
            guard Date.now.timeIntervalSince(appearanceDate) > 1 else { return }
            action()
        } label: {
            Image(systemName: "phone.fill")
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(VoiceBrand.canvas)
                .scaledFrame(size: 32, relativeTo: .compound.headingLG)
                .background(VoiceBrand.ink, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onAppear { appearanceDate = .now }
        .accessibilityLabel(LeveragersL10n.voiceCallButton(agentName))
    }
}

struct VoiceCallToolbarButton_Previews: PreviewProvider {
    static var previews: some View {
        VoiceCallToolbarButton(agentName: "Atlas") { }
            .padding()
    }
}
