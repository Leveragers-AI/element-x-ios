//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import Compound
import SwiftUI

/// The button calling the room's agent, at the end of the composer.
struct VoiceCallToolbarButton: View {
    let agentName: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: "phone.fill")
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(VoiceBrand.canvas)
                .scaledFrame(size: 32, relativeTo: .compound.headingLG)
                .background(VoiceBrand.ink, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LeveragersL10n.voiceCallButton(agentName))
    }
}

struct VoiceCallToolbarButton_Previews: PreviewProvider {
    static var previews: some View {
        VoiceCallToolbarButton(agentName: "Atlas") { }
            .padding()
    }
}
