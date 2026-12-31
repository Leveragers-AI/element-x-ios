//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VoiceMessageTrashButton: View {
    let action: () -> Void
    
    var body: some View {
        Button(role: .destructive, action: action) {
            CompoundIcon(\.delete,
                         size: Compound.supportsGlass && !LeveragersTheme.hasFloatingComposer ? .medium : .small,
                         relativeTo: .compound.headingLG)
        }
        // Leveragers: as the attachment button it replaces. Red only says that the microphone is on.
        .buttonStyle(ComposerToolbarButtonStyle())
    }
}

// MARK: - Previews

struct VoiceMessageTrashButton_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        HStack(spacing: 12) {
            VoiceMessageTrashButton { }
                .disabled(true)
            VoiceMessageTrashButton { }
        }
    }
}
