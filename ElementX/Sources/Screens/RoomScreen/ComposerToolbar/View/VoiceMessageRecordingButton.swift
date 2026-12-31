//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

enum VoiceMessageRecordingButtonMode {
    case idle
    case recording
    case paused
}

struct VoiceMessageRecordingButton: View {
    @Environment(\.isEnabled) private var isEnabled
    
    let mode: VoiceMessageRecordingButtonMode
    var startRecording: (() -> Void)?
    var stopRecording: (() -> Void)?
    var resumeRecording: (() -> Void)?
    
    /// When the button got its current role. It takes the place of another one, whose double tap mustn't press this one.
    @State private var modeDate = Date.distantPast
    
    private let impactFeedbackGenerator = UIImpactFeedbackGenerator()
    
    private var recordIconColour: Color {
        guard isEnabled else { return .compound.iconDisabled }
        return Compound.supportsGlass ? .compound.iconPrimary : .compound.iconSecondary
    }
    
    /// Leveragers: the colour of the send button. Red only says that the microphone is on.
    private var pauseIconColour: Color {
        isEnabled ? .compound.bgActionPrimaryRest : .compound.iconDisabled
    }
    
    private var accessibilityLabel: String {
        switch mode {
        case .idle: L10n.a11yVoiceMessageRecord
        case .recording: LeveragersL10n.voiceMessagePause
        case .paused: LeveragersL10n.voiceMessageResume
        }
    }
    
    var body: some View {
        Button {
            guard Date.now.timeIntervalSince(modeDate) > ComposerToolbar.doubleTapInterval else { return }
            impactFeedbackGenerator.impactOccurred()
            switch mode {
            case .idle:
                startRecording?()
            case .recording:
                stopRecording?()
            case .paused:
                resumeRecording?()
            }
        } label: {
            switch mode {
            case .idle, .paused:
                icon(Compound.supportsGlass ? \.micOnSolid : \.micOn, colour: mode == .idle ? recordIconColour : pauseIconColour)
            case .recording:
                icon(\.pauseSolid, colour: pauseIconColour)
            }
        }
        .buttonStyle(VoiceMessageRecordingButtonStyle())
        .onAppear { modeDate = .now }
        .onChange(of: mode) { modeDate = .now }
        .accessibilityLabel(accessibilityLabel)
    }
    
    private func icon(_ icon: KeyPath<CompoundIcons, Image>, colour: Color) -> some View {
        CompoundIcon(icon,
                     size: LeveragersTheme.hasFloatingComposer ? .small : .medium,
                     relativeTo: .compound.headingLG)
            .foregroundColor(colour)
            .scaledPadding(LeveragersTheme.hasFloatingComposer ? 6 : (Compound.supportsGlass ? 10 : 6), relativeTo: .compound.headingLG)
    }
}

private struct VoiceMessageRecordingButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        if LeveragersTheme.hasFloatingComposer {
            configuration.label
                .background(.compound.bgSubtleSecondary, in: .circle)
                .opacity(configuration.isPressed ? 0.6 : 1)
        } else if #available(iOS 26, *) {
            if isEnabled {
                configuration.label
                    .snapshotableGlassEffect(.regular.interactive(),
                                             snapshotBackground: .compound.bgSubtleSecondary,
                                             in: .circle)
            } else {
                configuration.label
                    .background(.compound.bgSubtlePrimary, in: .circle)
            }
        } else {
            configuration.label
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

struct VoiceMessageRecordingButton_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        HStack(spacing: 12) {
            VoiceMessageRecordingButton(mode: .idle)
                .disabled(true)
            VoiceMessageRecordingButton(mode: .idle)
            VoiceMessageRecordingButton(mode: .recording)
            VoiceMessageRecordingButton(mode: .paused)
        }
    }
}
