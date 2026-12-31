//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

/// The voice messages of a session that are being recorded, waiting or being sent, one per conversation.
///
/// They outlive the screen of the conversation, which finds its own back when opened again.
final class VoiceMessageDrafts {
    struct Conversation: Hashable {
        let roomID: String
        let threadRootEventID: String?
    }
    
    private var drafts = [Conversation: VoiceMessageDraft]()
    
    private let unsentSubject = PassthroughSubject<Conversation, Never>()
    /// The conversations whose voice message couldn't be sent, once the user had left them.
    var unsentPublisher: AnyPublisher<Conversation, Never> {
        unsentSubject.eraseToAnyPublisher()
    }
    
    private let makeRecorder: (_ mediaPlayerProvider: MediaPlayerProviderProtocol, _ recordingName: String) -> VoiceMessageRecorderProtocol
    
    init(makeRecorder: @escaping (MediaPlayerProviderProtocol, String) -> VoiceMessageRecorderProtocol = { VoiceMessageRecorder(mediaPlayerProvider: $0, recordingName: $1) }) {
        self.makeRecorder = makeRecorder
        _ = Self.removeFormerRecordings
    }
    
    func draft(for conversation: Conversation, mediaPlayerProvider: MediaPlayerProviderProtocol) -> VoiceMessageDraft {
        if let draft = drafts[conversation] {
            return draft
        }
        
        let draft = VoiceMessageDraft(recorder: makeRecorder(mediaPlayerProvider, Self.recordingPrefix + UUID().uuidString))
        draft.onLeft = { [weak self, weak draft] in
            guard let self, let draft, !draft.isSending else { return }
            if draft.recorder.recordingURL == nil {
                drafts[conversation] = nil
            } else if draft.hasFailedUnseen {
                unsentSubject.send(conversation)
            }
        }
        drafts[conversation] = draft
        return draft
    }
    
    // MARK: - Private
    
    private static let recordingPrefix = "voice-message-recording-"
    
    /// Drafts aren't kept when the app is killed, so neither are their files. Runs once, as every session shares the folder.
    private static let removeFormerRecordings: Void = {
        let folder = VoiceMessageCache().urlForRecording.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(recordingPrefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }()
}

/// The voice message of a conversation.
final class VoiceMessageDraft {
    enum Action {
        case sending
        case sent
        case failed
    }
    
    let recorder: VoiceMessageRecorderProtocol
    
    private(set) var isSending = false
    /// Whether the message couldn't be sent while no screen showed the conversation.
    private(set) var hasFailedUnseen = false
    /// Whether the last attempt to send the message failed.
    private var hasFailed = false
    var phase: VoiceMessagePreviewPhase {
        if isSending {
            .sending
        } else if hasFailed {
            .failed
        } else {
            .paused
        }
    }
    
    private(set) var isStarting = false
    /// How many screens show the conversation.
    private var screenCount = 0
    
    private let actionsSubject = PassthroughSubject<Action, Never>()
    var actions: AnyPublisher<Action, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    /// Called when no screen shows the conversation any more, then when a message still being sent is done.
    var onLeft: (() -> Void)?
    
    init(recorder: VoiceMessageRecorderProtocol) {
        self.recorder = recorder
    }
    
    func enter(mediaPlayerProvider: MediaPlayerProviderProtocol) {
        screenCount += 1
        hasFailedUnseen = false
        recorder.use(mediaPlayerProvider)
    }
    
    /// Stops the microphone and the playback, but keeps the recording.
    func leave() {
        screenCount -= 1
        guard screenCount == 0 else { return }
        
        Task {
            if isStarting || recorder.isRecording {
                await recorder.stopRecording()
            } else {
                await recorder.stopPlayback()
            }
            if screenCount == 0 {
                onLeft?()
            }
        }
    }
    
    /// Does nothing when a recording is in progress, or already starting.
    /// - Parameter isResuming: Whether to go on with the recording that was paused, instead of starting a new one.
    func startRecording(isResuming: Bool = false) async {
        guard !isStarting, !recorder.isRecording, !isSending else { return }
        isStarting = true
        defer { isStarting = false }
        hasFailed = false
        if isResuming {
            await recorder.resumeRecording()
        } else {
            await recorder.startRecording()
        }
    }
    
    /// Does nothing when the message is already being sent. Stops the recording first when it's in progress.
    /// - Returns: Whether this call sent the message.
    func send(timelineController: TimelineControllerProtocol,
              audioConverter: AudioConverterProtocol,
              inReplyToEventID: String?) async -> Bool {
        guard !isSending else { return false }
        isSending = true
        hasFailed = false
        hasFailedUnseen = false
        if recorder.isRecording {
            await recorder.stopRecording()
        }
        actionsSubject.send(.sending)
        await recorder.stopPlayback()
        
        let isSent: Bool
        switch await recorder.sendVoiceMessage(timelineController: timelineController, audioConverter: audioConverter, inReplyToEventID: inReplyToEventID) {
        case .success:
            await recorder.deleteRecording()
            isSent = true
        case .failure(let error):
            MXLog.error("failed to send the voice message. \(error)")
            isSent = false
        }
        
        isSending = false
        hasFailed = !isSent
        hasFailedUnseen = !isSent && screenCount == 0
        actionsSubject.send(isSent ? .sent : .failed)
        if screenCount == 0 {
            onLeft?()
        }
        return isSent
    }
}
