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

struct VoiceMessageRecordingView: View {
    @ObservedObject var recorderState: AudioRecorderState
    @ScaledMetric private var recordingIndicatorSize = 8
    
    private static let elapsedTimeFormatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "mm:ss"
        return dateFormatter
    }()
    
    private var timeLabelContent: String {
        Self.elapsedTimeFormatter.string(from: Date(timeIntervalSinceReferenceDate: recorderState.duration))
    }
    
    var body: some View {
        HStack(spacing: 8) {
            VoiceMessageRecordingBadge()
                .frame(width: recordingIndicatorSize, height: recordingIndicatorSize)
            
            Text(timeLabelContent)
                .lineLimit(1)
                .font(.compound.bodySMSemibold)
                .foregroundColor(.compound.textSecondary)
                .monospacedDigit()
                .fixedSize()
                .accessibilityLabel(LeveragersL10n.voiceMessageRecording)
                .accessibilityValue(timeLabelContent)
            
            LiveVoiceMessageWaveform(levels: recorderState.levels, time: recorderState.waveformTime)
        }
    }
}

private struct VoiceMessageRecordingBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opacity: CGFloat = 1
    
    var body: some View {
        Circle()
            .foregroundColor(.compound.iconCriticalPrimary)
            .opacity(opacity)
            .onAppear {
                guard !reduceMotion, !ProcessInfo.isRunningTests else { return }
                withElementAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    opacity = 0.25
                }
            }
    }
}

struct VoiceMessageRecordingView_Previews: PreviewProvider, TestablePreview {
    static let recorderState = AudioRecorderState()
    
    static var previews: some View {
        VoiceMessageRecordingView(recorderState: recorderState)
            .fixedSize(horizontal: false, vertical: true)
    }
}
