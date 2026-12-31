//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import UIKit

enum AudioRecorderRecordingState {
    case recording
    case stopped
    case error
}

class AudioRecorderState: ObservableObject, Identifiable {
    let id = UUID()
    
    @Published private(set) var recordingState: AudioRecorderRecordingState = .stopped
    @Published private(set) var duration = 0.0
    private(set) var levels: [Float] = []
    /// How far the waveform has moved, in seconds. It glides, while the duration jumps each time some sound is received.
    private(set) var waveformTime = 0.0
    
    private weak var audioRecorder: AudioRecorderProtocol?
    private var cancellables: Set<AnyCancellable> = []
    private var displayLink: CADisplayLink?
    
    func attachAudioRecorder(_ audioRecorder: AudioRecorderProtocol) {
        recordingState = .stopped
        self.audioRecorder = audioRecorder
        subscribeToAudioRecorder(audioRecorder)
        levels = audioRecorder.levels
        duration = audioRecorder.currentTime
        waveformTime = duration
        if audioRecorder.isRecording {
            recordingState = .recording
            startPublishUpdates()
        }
    }
    
    func detachAudioRecorder() async {
        if let audioRecorder, audioRecorder.isRecording {
            await audioRecorder.stopRecording()
        }
        stopPublishUpdates()
        levels = []
        cancellables = []
        audioRecorder = nil
        recordingState = .stopped
    }
    
    func reportError() {
        recordingState = .error
    }
    
    // MARK: - Private
    
    private func subscribeToAudioRecorder(_ audioRecorder: AudioRecorderProtocol) {
        audioRecorder.actions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] action in
                guard let self else {
                    return
                }
                self.handleAudioRecorderAction(action)
            }
            .store(in: &cancellables)
    }
    
    private func handleAudioRecorderAction(_ action: AudioRecorderAction) {
        switch action {
        case .didStartRecording:
            startPublishUpdates()
            recordingState = .recording
        case .didStopRecording:
            stopPublishUpdates()
            recordingState = .stopped
        case .didFailWithError:
            stopPublishUpdates()
            recordingState = .stopped
        }
    }
    
    private func startPublishUpdates() {
        if displayLink != nil {
            stopPublishUpdates()
        }
        displayLink = CADisplayLink(target: self, selector: #selector(publishUpdate))
        displayLink?.preferredFrameRateRange = .init(minimum: 30, maximum: 60)
        displayLink?.add(to: .current, forMode: .common)
    }
    
    @objc private func publishUpdate(displayLink: CADisplayLink) {
        guard let audioRecorder else { return }
        let currentTime = audioRecorder.currentTime
        levels = audioRecorder.levels
        waveformTime = min(max(waveformTime + displayLink.targetTimestamp - displayLink.timestamp, currentTime - 0.2), currentTime)
        duration = currentTime
    }
    
    private func stopPublishUpdates() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

extension AudioRecorderState: Equatable {
    nonisolated static func == (lhs: AudioRecorderState, rhs: AudioRecorderState) -> Bool {
        lhs.id == rhs.id
    }
}
