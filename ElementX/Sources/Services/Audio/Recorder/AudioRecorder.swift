//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
import Combine
import Foundation
import os
import UIKit

private nonisolated enum InternalAudioRecorderState: Equatable {
    case recording
    case stopped
    case error(AudioRecorderError)
}

/// All mutable state is confined to the serial `dispatchQueue` (with the realtime tap
/// reading converter/file that are set up before the engine starts), hence `@unchecked`.
nonisolated class AudioRecorder: AudioRecorderProtocol, @unchecked Sendable {
    private let audioSession: AudioSessionProtocol
    private var audioEngine: AVAudioEngine?
    private var mixer: AVAudioMixerNode?
    private var audioFile: AVAudioFile?
    private var audioConverter: AVAudioConverter?
    private var internalState = InternalAudioRecorderState.stopped
    
    private var cancellables = Set<AnyCancellable>()
    private let actionsSubject: PassthroughSubject<AudioRecorderAction, Never> = .init()
    var actions: AnyPublisher<AudioRecorderAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    private var recordingFormat: AVAudioFormat!
    static let maximumRecordingTime: TimeInterval = 1800 // 30 minutes
    
    // Written by the realtime tap and read by the main thread.
    private let voiceLevels = OSAllocatedUnfairLock(initialState: VoiceLevels())
    var levels: [Float] {
        voiceLevels.withLock { $0.values }
    }
    
    private(set) var audioFileURL: URL?
    /// Leveragers: one file each time the microphone was open, as a closed file can't be continued. The first is `audioFileURL`.
    private var partURLs: [URL] = []
    private var partStartTime: TimeInterval = .zero
    private var joinedPartCount = 0
    
    var currentTime: TimeInterval = .zero
    var isRecording: Bool {
        audioEngine?.isRunning ?? false
    }
    
    private let dispatchQueue = DispatchQueue(label: "io.element.elementx.audio_recorder", qos: .userInitiated)
    private var stopped = false
    
    init(audioSession: AudioSessionProtocol = AVAudioSession.sharedInstance()) {
        self.audioSession = audioSession
    }
    
    deinit {
        if isRecording {
            // Cleanup
            cleanupAudioEngine()
            deleteRecordingFiles()
        }
    }
    
    func record(audioFileURL: URL) async {
        await start(audioFileURL: audioFileURL, isResuming: false)
    }
    
    func resumeRecording() async {
        guard let audioFileURL else { return }
        await start(audioFileURL: audioFileURL, isResuming: true)
    }
    
    private func start(audioFileURL: URL, isResuming: Bool) async {
        stopped = false
        guard await requestRecordPermission() else {
            setInternalState(.error(.recordPermissionNotGranted))
            return
        }
        let result = await startRecording(audioFileURL: audioFileURL, isResuming: isResuming)
        switch result {
        case .success:
            setInternalState(.recording)
        case .failure(let error):
            setInternalState(.error(error))
        }
    }
    
    func stopRecording() async {
        await withCheckedContinuation { continuation in
            stopRecording {
                continuation.resume()
            }
        }
    }
    
    func deleteRecording() async {
        await withCheckedContinuation { continuation in
            deleteRecording {
                continuation.resume()
            }
        }
    }
    
    func joinedRecording() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            dispatchQueue.async {
                continuation.resume(with: Result { try self.joinParts() })
            }
        }
    }
    
    // MARK: - Private
    
    private func requestRecordPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            audioSession.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
    
    private func setupAudioSession() throws {
        MXLog.info("setup audio session")
        
        try audioSession.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try audioSession.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP])
        try audioSession.setActive(true)
        addObservers()
    }
    
    private func releaseAudioSession() {
        MXLog.info("releasing audio session")
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
        removeObservers()
    }
    
    private func startRecording(audioFileURL: URL, isResuming: Bool) async -> Result<Void, AudioRecorderError> {
        await withCheckedContinuation { continuation in
            startRecording(audioFileURL: audioFileURL, isResuming: isResuming) { result in
                continuation.resume(returning: result)
            }
        }
    }
    
    private func createAudioFile(at recordingURL: URL) throws -> AVAudioFile {
        let settings = [AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                        AVSampleRateKey: Int(recordingFormat.sampleRate),
                        AVEncoderBitRateKey: 128_000,
                        AVNumberOfChannelsKey: 1,
                        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        MXLog.info("creating audio file with format: \(settings)")
        try? FileManager.default.removeItem(at: recordingURL)
        return try AVAudioFile(forWriting: recordingURL, settings: settings)
    }
    
    private func startRecording(audioFileURL: URL, isResuming: Bool, completion: @escaping @Sendable (Result<Void, AudioRecorderError>) -> Void) {
        dispatchQueue.async { [weak self] in
            guard let self, !self.stopped else {
                completion(.failure(.recordingCancelled))
                return
            }
            
            do {
                try setupAudioSession()
            } catch {
                MXLog.error("failed to setup audio session. \(error)")
                completion(.failure(.audioSessionFailure))
                return
            }
            
            // Initialize a new audio engine
            let audioEngine = AVAudioEngine()
            self.audioEngine = audioEngine
            
            let inputNode = audioEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            let hardwareSampleRate = inputFormat.sampleRate
            
            // The input format can be invalid (e.g. a zero sample rate) when no input route is
            // available, which would crash AVAudioEngine when connecting nodes or installing the tap.
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                MXLog.error("Invalid input audio format, can't record: \(inputFormat)")
                completion(.failure(.unsupportedAudioFormat))
                return
            }
            
            // Define a recording audio format. Force the sample rate to 48000 to ensure OGGEncoder won't crash
            guard let recordingFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1) else {
                completion(.failure(.unsupportedAudioFormat))
                return
            }
            self.recordingFormat = recordingFormat
            
            // Make sure we have 1 channel at the end by using a mixer.
            // The sample rate must match the hardware sample rate.
            let mixerFormat = AVAudioFormat(standardFormatWithSampleRate: hardwareSampleRate, channels: 1)
            let mixer = AVAudioMixerNode()
            self.mixer = mixer
            audioEngine.attach(mixer)
            audioEngine.connect(audioEngine.inputNode, to: mixer, format: inputFormat)
            
            if !isResuming {
                deleteRecordingFiles()
                // Reset the recording duration
                currentTime = 0
                voiceLevels.withLock { $0 = VoiceLevels() }
            }
            // Create an audio file
            let audioFile: AVAudioFile
            do {
                audioFile = try createAudioFile(at: isResuming ? audioFileURL.appendingToName("-\(partURLs.count)") : audioFileURL)
                self.audioFile = audioFile
                self.audioFileURL = audioFileURL
                partURLs.append(audioFile.url)
                partStartTime = currentTime
            } catch {
                MXLog.error("failed to create an audio file. \(error)")
                completion(.failure(.audioFileCreationFailure))
                releaseAudioSession()
                return
            }
            
            // Set up an audio converter if the hardware sample rate doesn't match the recording format.
            // Note: Not all Apple devices have the same default sample rate.
            if recordingFormat.sampleRate != hardwareSampleRate {
                MXLog.info("Sample rate conversion is needed \(hardwareSampleRate) -> \(recordingFormat.sampleRate)")
                audioConverter = AVAudioConverter(from: inputFormat, to: recordingFormat)
            } else {
                audioConverter = nil
            }
            
            // Install tap to process audio buffers coming from the mixer
            mixer.installTap(onBus: 0, bufferSize: 1024, format: mixerFormat) { [weak self] buffer, _ in
                self?.processAudioBuffer(buffer)
            }
            
            do {
                try audioEngine.start()
                completion(.success(()))
            } catch {
                MXLog.error("audio recording failed to start. \(error)")
                completion(.failure(.audioEngineFailure))
            }
        }
    }
    
    /// - Parameter releasingAudioSession: `false` when a Leveragers Voice call takes the audio session: this stop runs
    ///   later on the recorder's queue, and deactivating the session then would cut the call's audio.
    private func stopRecording(releasingAudioSession: Bool = true, completion: @escaping @Sendable () -> Void) {
        dispatchQueue.async { [weak self] in
            defer {
                completion()
            }
            guard let self else { return }
            stopped = true
            cleanupAudioEngine(releasingAudioSession: releasingAudioSession)
            MXLog.info("audio recorder stopped")
            setInternalState(.stopped)
        }
    }
    
    private func cleanupAudioEngine(releasingAudioSession: Bool = true) {
        MXLog.info("cleaning up the audio engine")
        if let audioEngine {
            audioEngine.stop()
            if let mixer {
                mixer.removeTap(onBus: 0)
                audioEngine.detach(mixer)
            }
        }
        if audioFile != nil {
            audioFile = nil // this will close the file
            discardLastPartIfEmpty()
        }
        audioEngine = nil
        if releasingAudioSession {
            releaseAudioSession()
        } else {
            removeObservers() // Leveragers Voice: the session stays active, the call owns it.
        }
    }
    
    private func deleteRecording(completion: @escaping @Sendable () -> Void) {
        dispatchQueue.async { [weak self] in
            defer {
                completion()
            }
            guard let self else { return }
            deleteRecordingFiles()
            audioFileURL = nil
            currentTime = 0
        }
    }
    
    private func deleteRecordingFiles() {
        guard let audioFileURL else { return }
        for url in Set(partURLs + [audioFileURL, joinedURL(for: audioFileURL)]) where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            do {
                try FileManager.default.removeItem(at: url)
                MXLog.info("recording file deleted.")
            } catch {
                MXLog.error("failed to delete recording file. \(error)")
            }
        }
        partURLs = []
        joinedPartCount = 0
    }
    
    // MARK: Parts
    
    /// A part without any sound can't be read back. The first one stays, as the recording is then empty.
    private func discardLastPartIfEmpty() {
        guard partURLs.count > 1, currentTime == partStartTime else { return }
        try? FileManager.default.removeItem(at: partURLs.removeLast())
    }
    
    private func joinParts() throws -> URL {
        guard let audioFileURL else { throw AudioRecorderError.missingRecording }
        guard partURLs.count > 1 else { return audioFileURL }
        
        let joinedURL = joinedURL(for: audioFileURL)
        guard joinedPartCount != partURLs.count else { return joinedURL }
        
        try AudioFileJoiner.join(partURLs, into: createAudioFile(at: joinedURL))
        joinedPartCount = partURLs.count
        return joinedURL
    }
    
    private func joinedURL(for audioFileURL: URL) -> URL {
        audioFileURL.appendingToName("-joined")
    }
    
    // MARK: Audio Processing
    
    private func processAudioBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let audioFile else {
            return
        }
        
        var inputBuffer = buffer
        if let audioConverter {
            // Create an AVAudioPCMBuffer instance for the converted buffer
            let conversionRatio = buffer.format.sampleRate / recordingFormat.sampleRate
            let frameCapacity = UInt32(Double(buffer.frameLength) / conversionRatio)
            guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: recordingFormat, frameCapacity: frameCapacity) else {
                MXLog.error("failed to initialize an output buffer")
                return
            }
            
            // Convert the buffer
            // The block type is `@Sendable` but `convert(to:error:withInputFrom:)`
            // invokes it synchronously on this same thread, the buffer never crosses.
            nonisolated(unsafe) let inputBufferForConversion = buffer
            let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
                outStatus.pointee = AVAudioConverterInputStatus.haveData
                return inputBufferForConversion
            }
            
            var conversionError: NSError?
            audioConverter.convert(to: convertedBuffer, error: &conversionError, withInputFrom: inputBlock)
            if let conversionError {
                MXLog.info("audio conversion failed: \(conversionError)")
                return
            }
            inputBuffer = convertedBuffer
        }
        
        // Write the buffer into the audio file
        do {
            try audioFile.write(from: inputBuffer)
            
            // Compute the sample values for the waveform
            // The buffer stays on this thread, the lock runs its closure at once.
            voiceLevels.withLockUnchecked { $0.append(inputBuffer) }
            
            // Update the recording duration only if we succeed to write the buffer
            currentTime += Double(inputBuffer.frameLength) / inputBuffer.format.sampleRate
            
            // Limit the recording time
            if currentTime >= Self.maximumRecordingTime {
                MXLog.info("Maximum recording time reach (\(Self.maximumRecordingTime))")
                Task { await stopRecording() }
            }
        } catch {
            MXLog.error("failed to write sample. \(error)")
        }
    }
    
    // MARK: Observers
    
    private func addObservers() {
        removeObservers()
        // Stop recording uppon UIApplication.didEnterBackgroundNotification notification
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                MXLog.warning("Application will resign active while recording.")
                Task { await self.stopRecording() }
            }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: Notification.Name.AVAudioEngineConfigurationChange)
            .sink { [weak self] _ in
                guard let self else { return }
                self.handleConfigurationChange()
            }
            .store(in: &cancellables)
        
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] notification in
                guard let self else { return }
                self.handleInterruption(notification: notification)
            }
            .store(in: &cancellables)
        
        // Leveragers Voice: a call takes the audio session, the recording stops first (as when the app goes away).
        NotificationCenter.default.publisher(for: .leveragersVoiceCallWillOpen)
            .sink { [weak self] _ in
                guard let self else { return }
                MXLog.info("A Voice call opens while recording.")
                stopRecording(releasingAudioSession: false) { }
            }
            .store(in: &cancellables)
    }
    
    private func removeObservers() {
        cancellables.removeAll()
    }
    
    func handleInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        
        // Leveragers: a phone call or another app pauses the recording, which the user resumes when they want.
        if type == .began {
            MXLog.info("Interruption started: \(notification)")
            Task { await stopRecording() }
        }
    }
    
    func handleConfigurationChange() {
        guard let audioEngine else { return }
        MXLog.warning("Configuration changed: \(audioEngine.inputNode.inputFormat(forBus: 0))")
        Task { await stopRecording() }
    }
    
    // MARK: Internal State
    
    private func setInternalState(_ state: InternalAudioRecorderState) {
        dispatchQueue.async { [weak self] in
            guard let self else { return }
            MXLog.debug("internal state: \(internalState) -> \(state)")
            internalState = state
            
            switch internalState {
            case .recording:
                actionsSubject.send(.didStartRecording)
            case .stopped:
                actionsSubject.send(.didStopRecording)
            case .error(let error):
                cleanupAudioEngine()
                
                actionsSubject.send(.didFailWithError(error: error))
            }
        }
    }
}

private extension URL {
    nonisolated func appendingToName(_ suffix: String) -> URL {
        deletingLastPathComponent()
            .appending(component: deletingPathExtension().lastPathComponent + suffix)
            .appendingPathExtension(pathExtension)
    }
}
