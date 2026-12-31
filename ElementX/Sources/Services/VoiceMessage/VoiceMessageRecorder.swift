//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import DSWaveformImage
import Foundation
import MatrixRustSDK

class VoiceMessageRecorder: VoiceMessageRecorderProtocol {
    let audioRecorder: AudioRecorderProtocol
    private let voiceMessageCache: VoiceMessageCacheProtocol
    private var mediaPlayerProvider: MediaPlayerProviderProtocol
    /// Leveragers: the name of the file, as conversations can each keep a recording. `nil` for Element's.
    private let recordingName: String?
    
    private let actionsSubject: PassthroughSubject<VoiceMessageRecorderAction, Never> = .init()
    var actions: AnyPublisher<VoiceMessageRecorderAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    var isRecording: Bool {
        audioRecorder.isRecording
    }
    
    var recordingURL: URL? {
        audioRecorder.audioFileURL
    }
    
    var recordingDuration: TimeInterval {
        audioRecorder.currentTime
    }
    
    var levels: [Float] {
        audioRecorder.levels
    }
    
    private var recordingCancelled = false
    
    private(set) var previewAudioPlayerState: AudioPlayerState?
    private(set) var previewAudioPlayer: AudioPlayerProtocol?
    private var cancellables = Set<AnyCancellable>()
    
    init(audioRecorder: AudioRecorderProtocol = AudioRecorder(),
         mediaPlayerProvider: MediaPlayerProviderProtocol,
         voiceMessageCache: VoiceMessageCacheProtocol = VoiceMessageCache(),
         recordingName: String? = nil) {
        self.audioRecorder = audioRecorder
        self.mediaPlayerProvider = mediaPlayerProvider
        self.voiceMessageCache = voiceMessageCache
        self.recordingName = recordingName
        
        addObservers()
    }
    
    isolated deinit {
        removeObservers()
    }
    
    // MARK: - Recording
    
    func startRecording() async {
        await stopPlayback()
        previewAudioPlayer?.reset()
        recordingCancelled = false
        
        await audioRecorder.record(audioFileURL: urlForRecording)
    }
    
    func stopRecording() async {
        recordingCancelled = false
        await audioRecorder.stopRecording()
        // At once, for a recording that is sent without being paused first.
        _ = finalizeRecording()
    }
    
    func resumeRecording() async {
        // The microphone would record the playback.
        await stopPlayback()
        previewAudioPlayer?.reset()
        recordingCancelled = false
        
        await audioRecorder.resumeRecording()
    }
    
    func cancelRecording() async {
        MXLog.info("Cancel recording.")
        recordingCancelled = true
        await audioRecorder.stopRecording()
        await audioRecorder.deleteRecording()
        previewAudioPlayerState = nil
        previewAudioPlayer?.reset()
    }
    
    func deleteRecording() async {
        MXLog.info("Delete recording.")
        await stopPlayback()
        await audioRecorder.deleteRecording()
        previewAudioPlayer?.reset()
        previewAudioPlayerState = nil
    }
    
    // MARK: - Preview
    
    func use(_ mediaPlayerProvider: MediaPlayerProviderProtocol) {
        self.mediaPlayerProvider = mediaPlayerProvider
        guard let previewAudioPlayerState else { return }
        previewAudioPlayer = mediaPlayerProvider.player
        mediaPlayerProvider.register(audioPlayerState: previewAudioPlayerState)
    }
    
    func startPlayback() async -> Result<Void, VoiceMessageRecorderError> {
        guard previewAudioPlayerState != nil, let url = await joinedRecordingURL(),
              let previewAudioPlayerState, let audioPlayer = previewAudioPlayer else {
            return .failure(.previewNotAvailable)
        }
        
        if !previewAudioPlayerState.isAttached {
            previewAudioPlayerState.attachAudioPlayer(audioPlayer)
        }
        
        if audioPlayer.playbackURL == url {
            audioPlayer.play()
            return .success(())
        }
        
        audioPlayer.load(sourceURL: url, playbackURL: url, autoplay: true)
        return .success(())
    }
    
    func pausePlayback() {
        previewAudioPlayer?.pause()
    }
    
    func stopPlayback() async {
        guard let previewAudioPlayerState else {
            return
        }
        previewAudioPlayerState.detachAudioPlayer()
        previewAudioPlayer?.stop()
    }
    
    func seekPlayback(to progress: Double) async {
        await previewAudioPlayerState?.updateState(progress: progress)
    }
    
    func buildRecordingWaveform() async -> Result<[Float], VoiceMessageRecorderError> {
        guard let url = await joinedRecordingURL() else {
            return .failure(.missingRecordingFile)
        }
        // build the waveform
        var waveformData: [Float] = []
        let analyzer = WaveformAnalyzer()
        do {
            let samples = try await analyzer.samples(fromAudioAt: url, count: 100)
            // linearly normalized to [0, 1] (1 -> -50 dB)
            waveformData = samples.map { max(0, 1 - $0) }
        } catch {
            MXLog.error("Waveform analysis failed. \(error)")
            return .failure(.waveformAnalysisError)
        }
        return .success(waveformData)
    }
    
    func sendVoiceMessage(timelineController: TimelineControllerProtocol,
                          audioConverter: AudioConverterProtocol,
                          inReplyToEventID: String?) async -> Result<Void, VoiceMessageRecorderError> {
        guard let url = await joinedRecordingURL() else {
            return .failure(VoiceMessageRecorderError.missingRecordingFile)
        }
        
        // convert the file
        let sourceFilename = url.deletingPathExtension().lastPathComponent
        let oggFile = URL.temporaryDirectory.appendingPathComponent(sourceFilename).appendingPathExtension("ogg")
        defer {
            // delete the temporary file
            try? FileManager.default.removeItem(at: oggFile)
        }
        
        do {
            try audioConverter.convertToOpusOgg(sourceURL: url, destinationURL: oggFile)
        } catch {
            return .failure(.failedSendingVoiceMessage)
        }
        
        // send it
        let size: UInt64
        do {
            size = try UInt64(FileManager.default.sizeForItem(at: oggFile))
        } catch {
            MXLog.error("Failed to get the recording file size. \(error)")
            return .failure(.failedSendingVoiceMessage)
        }
        let audioInfo = AudioInfo(duration: recordingDuration, size: size, mimetype: "audio/ogg")
        guard case .success(let waveform) = await buildRecordingWaveform() else {
            return .failure(.failedSendingVoiceMessage)
        }
        
        let result = await timelineController.sendVoiceMessage(url: oggFile,
                                                               audioInfo: audioInfo,
                                                               waveform: waveform,
                                                               inReplyToEventID: inReplyToEventID) { _ in }
        
        if case .failure(let error) = result {
            MXLog.error("Failed to send the voice message. \(error)")
            return .failure(.failedSendingVoiceMessage)
        }
        
        return .success(())
    }
    
    // MARK: - Private
    
    private func joinedRecordingURL() async -> URL? {
        guard audioRecorder.audioFileURL != nil else { return nil }
        do {
            return try await audioRecorder.joinedRecording()
        } catch {
            MXLog.error("Failed joining the parts of the recording. \(error)")
            return nil
        }
    }
    
    private var urlForRecording: URL {
        let url = voiceMessageCache.urlForRecording
        guard let recordingName else { return url }
        return url.deletingLastPathComponent().appending(component: recordingName).appendingPathExtension(url.pathExtension)
    }
    
    private func addObservers() {
        audioRecorder.actions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] action in
                guard let self else { return }
                self.handleAudioRecorderAction(action)
            }
            .store(in: &cancellables)
    }
    
    private func removeObservers() {
        cancellables.removeAll()
    }
    
    private func handleAudioRecorderAction(_ action: AudioRecorderAction) {
        switch action {
        case .didStartRecording:
            MXLog.info("audio recorder did start recording")
            // Only now, as the former preview is still there when a recording can't be resumed.
            previewAudioPlayerState?.detachAudioPlayer()
            previewAudioPlayerState = nil
            actionsSubject.send(.didStartRecording(audioRecorder: audioRecorder))
        case .didStopRecording:
            MXLog.info("audio recorder did stop recording")
            if !recordingCancelled {
                Task {
                    guard case .success = finalizeRecording(),
                          let recordingURL = audioRecorder.audioFileURL,
                          let previewAudioPlayerState else {
                        actionsSubject.send(.didFailWithError(error: VoiceMessageRecorderError.previewNotAvailable))
                        return
                    }
                    
                    mediaPlayerProvider.register(audioPlayerState: previewAudioPlayerState)
                    actionsSubject.send(.didStopRecording(previewState: previewAudioPlayerState, url: recordingURL))
                }
            }
        case .didFailWithError(let error):
            MXLog.info("audio recorder did failed with error: \(error)")
            actionsSubject.send(.didFailWithError(error: .audioRecorderError(error)))
        }
    }
    
    private func finalizeRecording() -> Result<Void, VoiceMessageRecorderError> {
        guard previewAudioPlayerState == nil else { return .success(()) }
        MXLog.info("finalize audio recording")
        guard audioRecorder.audioFileURL != nil, audioRecorder.currentTime > 0 else {
            return .failure(.previewNotAvailable)
        }
        
        // Build the preview audio player state
        previewAudioPlayerState = AudioPlayerState(id: .recorderPreview, title: L10n.commonVoiceMessage, duration: recordingDuration, waveform: EstimatedWaveform(data: []))
        
        // Build the preview audio player
        let audioPlayer = mediaPlayerProvider.player
        previewAudioPlayer = audioPlayer
        
        return .success(())
    }
}
