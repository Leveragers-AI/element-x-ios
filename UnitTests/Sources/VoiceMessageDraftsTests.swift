//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

@MainActor
struct VoiceMessageDraftsTests {
    private let recorder = VoiceMessageRecorderMock()
    private let drafts: VoiceMessageDrafts
    private let sending = AsyncStream<Bool>.makeStream()
    private let conversation = VoiceMessageDrafts.Conversation(roomID: "!room:example.com", threadRootEventID: nil)
    
    init() {
        recorder.isRecording = false
        recorder.recordingURL = URL(filePath: "/voice-message.m4a")
        recorder.previewAudioPlayerState = AudioPlayerState(id: .recorderPreview, title: "", duration: 10)
        recorder.actions = Empty().eraseToAnyPublisher()
        
        let results = sending.stream
        recorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDClosure = { _, _, _ in
            for await isSent in results {
                return isSent ? .success(()) : .failure(.failedSendingVoiceMessage)
            }
            return .failure(.failedSendingVoiceMessage)
        }
        recorder.deleteRecordingClosure = { [recorder] in
            recorder.recordingURL = nil
            recorder.previewAudioPlayerState = nil
        }
        drafts = VoiceMessageDrafts { [recorder] _, _ in recorder }
    }
    
    @Test
    func sendingTwiceSendsOnce() async throws {
        let handler = makeHandler()
        let deferred = deferFulfillment(handler.actions) { $0.composerMode?.voiceMessagePhase == .sending }
        handler.enterVoiceMessage()
        let firstTask = Task { await handler.sendCurrentVoiceMessage(inReplyToEventID: nil) }
        try await deferred.fulfill()
        await handler.sendCurrentVoiceMessage(inReplyToEventID: nil)
        
        let deferredSent = deferFulfillment(handler.actions) { $0.composerMode == .default }
        sending.continuation.yield(true)
        try await deferredSent.fulfill()
        await firstTask.value
        #expect(recorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDCallsCount == 1)
    }
    
    @Test("Sending while recording closes the microphone first")
    func sendWhileRecording() async throws {
        recorder.isRecording = true
        recorder.stopRecordingClosure = { [recorder] in
            #expect(!recorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDCalled)
            recorder.isRecording = false
        }
        let handler = makeHandler()
        handler.enterVoiceMessage()
        let deferred = deferFulfillment(handler.actions) { $0.composerMode == .default }
        sending.continuation.yield(true)
        await handler.sendCurrentVoiceMessage(inReplyToEventID: nil)
        try await deferred.fulfill()
        #expect(recorder.stopRecordingCallsCount == 1)
        #expect(recorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDCallsCount == 1)
    }
    
    @Test("A voice message that couldn't be sent says so until it's sent again, also when coming back")
    func sendFailure() async throws {
        let draft = drafts.draft(for: conversation, mediaPlayerProvider: MediaPlayerProviderMock())
        #expect(draft.phase == .paused)
        let handler = makeHandler()
        handler.enterVoiceMessage()
        sending.continuation.yield(false)
        await handler.sendCurrentVoiceMessage(inReplyToEventID: nil)
        #expect(draft.phase == .failed)
        
        handler.leaveVoiceMessage()
        let newHandler = try await expectPreviewWhenComingBack(phase: .failed)
        sending.continuation.yield(true)
        await newHandler.sendCurrentVoiceMessage(inReplyToEventID: nil)
        #expect(draft.phase == .paused)
    }
    
    @Test("Resuming goes on with the same recording")
    func resumeRecording() async {
        let handler = makeHandler()
        await handler.startRecordingVoiceMessage(isResuming: true)
        #expect(recorder.resumeRecordingCallsCount == 1)
        #expect(!recorder.startRecordingCalled)
    }
    
    @Test
    func startingTwiceRecordsOnce() async {
        let draft = VoiceMessageDraft(recorder: recorder)
        let permission = AsyncStream<Void>.makeStream()
        recorder.startRecordingClosure = {
            for await _ in permission.stream { }
        }
        async let first: Void = draft.startRecording()
        while !recorder.startRecordingCalled {
            await Task.yield()
        }
        await draft.startRecording()
        permission.continuation.finish()
        await first
        #expect(recorder.startRecordingCallsCount == 1)
    }
    
    @Test
    func leavingStopsTheMicrophoneAndKeepsTheRecording() async throws {
        recorder.isRecording = true
        let handler = makeHandler()
        handler.enterVoiceMessage()
        await waitForConfirmation("The microphone stops") { confirmation in
            recorder.stopRecordingClosure = { confirmation() }
            handler.leaveVoiceMessage()
        }
        recorder.isRecording = false
        #expect(!recorder.deleteRecordingCalled)
        
        try await expectPreviewWhenComingBack(phase: .paused)
    }
    
    @Test
    func leavingWhileSendingThenSent() async throws {
        let unsent = CurrentValueSubject<Int, Never>(0)
        let cancellable = drafts.unsentPublisher.sink { _ in unsent.value += 1 }
        let sendingTask = await sendThenLeave()
        
        let handler = try await expectPreviewWhenComingBack(phase: .sending)
        let deferredSent = deferFulfillment(handler.actions) { $0.composerMode == .default }
        sending.continuation.yield(true)
        try await deferredSent.fulfill()
        await sendingTask.value
        #expect(unsent.value == 0)
        withExtendedLifetime(cancellable) { }
    }
    
    @Test
    func leavingWhileSendingThenFailed() async throws {
        let sendingTask = await sendThenLeave()
        let deferredUnsent = deferFulfillment(drafts.unsentPublisher) { $0 == conversation }
        sending.continuation.yield(false)
        try await deferredUnsent.fulfill()
        await sendingTask.value
        
        try await expectPreviewWhenComingBack(phase: .failed)
    }
    
    @Test
    func failureSeenInTheConversationIsNotAnnouncedAgain() async throws {
        let handler = makeHandler()
        handler.enterVoiceMessage()
        let deferredToast = deferFulfillment(handler.actions) {
            if case .displayErrorToast = $0 {
                true
            } else {
                false
            }
        }
        sending.continuation.yield(false)
        await handler.sendCurrentVoiceMessage(inReplyToEventID: nil)
        try await deferredToast.fulfill()
        
        let deferredFailure = deferFailure(drafts.unsentPublisher, timeout: .milliseconds(300)) { _ in true }
        handler.leaveVoiceMessage()
        try await deferredFailure.fulfill()
    }
    
    @Test
    func deletedVoiceMessageDoesNotComeBack() async throws {
        let handler = makeHandler()
        handler.enterVoiceMessage()
        await handler.deleteCurrentVoiceMessage()
        handler.leaveVoiceMessage()
        
        let newHandler = makeHandler()
        let deferredFailure = deferFailure(newHandler.actions, timeout: .milliseconds(300)) { $0.composerMode != nil }
        newHandler.enterVoiceMessage()
        try await deferredFailure.fulfill()
    }
    
    @Test
    func conversationsKeepTheirOwnFile() {
        var names = Set<String>()
        let drafts = VoiceMessageDrafts { [recorder] _, name in
            names.insert(name)
            return recorder
        }
        for threadRootEventID in [nil, "$thread"] {
            _ = drafts.draft(for: .init(roomID: "!room:example.com", threadRootEventID: threadRootEventID), mediaPlayerProvider: MediaPlayerProviderMock())
        }
        #expect(names.count == 2)
    }
    
    // MARK: - Helpers
    
    private func sendThenLeave() async -> Task<Void, Never> {
        let handler = makeHandler()
        handler.enterVoiceMessage()
        let task = Task { await handler.sendCurrentVoiceMessage(inReplyToEventID: nil) }
        while !recorder.sendVoiceMessageTimelineControllerAudioConverterInReplyToEventIDCalled {
            await Task.yield()
        }
        handler.leaveVoiceMessage()
        return task
    }
    
    @discardableResult
    private func expectPreviewWhenComingBack(phase: VoiceMessagePreviewPhase) async throws -> TimelineInteractionHandler {
        let handler = makeHandler()
        let deferred = deferFulfillment(handler.actions) { $0.composerMode?.voiceMessagePhase == phase }
        handler.enterVoiceMessage()
        try await deferred.fulfill()
        return handler
    }
    
    private func makeHandler() -> TimelineInteractionHandler {
        let mediaPlayerProvider = MediaPlayerProviderMock()
        return TimelineInteractionHandler(roomProxy: JoinedRoomProxyMock(.init()),
                                          timelineController: TimelineControllerMock(.init()),
                                          userSession: UserSessionMock(.init()),
                                          mediaPlayerProvider: mediaPlayerProvider,
                                          voiceMessageDraft: drafts.draft(for: conversation, mediaPlayerProvider: mediaPlayerProvider),
                                          userIndicatorController: UserIndicatorControllerMock(),
                                          appMediator: AppMediatorMock(.init()),
                                          analyticsService: AnalyticsServiceMock(.init()),
                                          emojiProvider: EmojiProvider(userSettings: .mock()),
                                          linkMetadataProvider: LinkMetadataProvider(userSession: UserSessionMock(.init())),
                                          timelineControllerFactory: TimelineControllerFactoryMock(.init()))
    }
}

private extension TimelineInteractionHandlerAction {
    var composerMode: ComposerMode? {
        if case .composer(.setMode(let mode)) = self {
            mode
        } else {
            nil
        }
    }
}

private extension ComposerMode {
    /// `nil` when no voice message is ready.
    var voiceMessagePhase: VoiceMessagePreviewPhase? {
        if case .previewVoiceMessage(_, _, let phase) = self {
            phase
        } else {
            nil
        }
    }
}
