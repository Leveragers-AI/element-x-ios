//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import Foundation
import SwiftUI

struct VoiceMessagePreviewComposer: View {
    @ObservedObject var playerState: AudioPlayerState
    let levels: [Float]
    /// Whether the message couldn't be sent.
    var hasFailed = false
    
    let onPlay: () -> Void
    let onPause: () -> Void
    let onSeek: (Double) -> Void
    let onScrubbing: (Bool) -> Void
    
    var timeLabelContent: String {
        // Display the duration if progress is 0.0
        let percent = playerState.progress > 0.0 ? playerState.progress : 1.0
        // If the duration is greater or equal 10 minutes, use the long format
        let elapsed = Date(timeIntervalSinceReferenceDate: playerState.duration * percent)
        return DateFormatter.elapsedTimeFormatter.string(from: elapsed)
    }
    
    var body: some View {
        HStack(spacing: 8) {
            VoiceMessageButton(state: .init(playerState.playerButtonPlaybackState),
                               size: .small,
                               action: onPlayPause)
                .accessibilityLabel(playerState.playbackState == .playing ? LeveragersL10n.voiceMessageStopListening : LeveragersL10n.voiceMessageListen)
            Text(timeLabelContent)
                .lineLimit(1)
                .font(.compound.bodySMSemibold)
                .foregroundColor(.compound.textSecondary)
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: true)
            
            if hasFailed, playerState.progress == 0, playerState.playbackState != .playing {
                failureLabel
            } else {
                waveform
            }
        }
        // Leveragers: the height of a single line of text, so the buttons stay centred in the floating composer.
        .padding(.vertical, LeveragersTheme.hasFloatingComposer ? 0 : (Compound.supportsGlass ? 7 : 4))
        .padding(.horizontal, LeveragersTheme.hasFloatingComposer ? 0 : 8)
    }
    
    private var waveform: some View {
        RecordedVoiceMessageWaveform(levels: levels, progress: playerState.progress, onSeek: onSeek, onScrubbing: onScrubbing)
            .accessibilityElement()
            .accessibilityLabel(L10n.commonVoiceMessage)
            .accessibilityValue(timeLabelContent)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onSeek(min(playerState.progress + 0.1, 1))
                case .decrement: onSeek(max(playerState.progress - 0.1, 0))
                @unknown default: break
                }
            }
    }
    
    private var failureLabel: some View {
        Label {
            Text(LeveragersL10n.voiceMessageNotSent)
                .font(.compound.bodySM)
                .foregroundStyle(.compound.textCriticalPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        } icon: {
            CompoundIcon(\.errorSolid, size: .xSmall, relativeTo: .compound.bodySM)
                .foregroundStyle(.compound.iconCriticalPrimary)
        }
        .labelStyle(.custom(spacing: 4))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    private func onPlayPause() {
        if playerState.playbackState == .playing {
            onPause()
        } else {
            onPlay()
        }
    }
}

private extension DateFormatter {
    static let elapsedTimeFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "mm:ss"
        return dateFormatter
    }()
}

// MARK: - Previews

struct VoiceMessagePreviewComposer_Previews: PreviewProvider, TestablePreview {
    static let playerState = AudioPlayerState(id: .recorderPreview,
                                              title: L10n.commonVoiceMessage,
                                              duration: 10.0,
                                              waveform: EstimatedWaveform.mockWaveform,
                                              progress: 0.4)
    
    static let pausedState = AudioPlayerState(id: .recorderPreview, title: L10n.commonVoiceMessage, duration: 10.0)
    
    static var previews: some View {
        VStack(spacing: 16) {
            preview(playerState: pausedState)
            preview(playerState: playerState)
            preview(playerState: pausedState, hasFailed: true)
        }
    }
    
    static func preview(playerState: AudioPlayerState, hasFailed: Bool = false) -> some View {
        VoiceMessagePreviewComposer(playerState: playerState, levels: VoiceMessageWaveform.mockLevels, hasFailed: hasFailed) { } onPause: { } onSeek: { _ in } onScrubbing: { _ in }
            .messageComposerStyle(contentIncludesPadding: true)
            .fixedSize(horizontal: false, vertical: true)
    }
}
