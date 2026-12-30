@testable import AgentVoiceCore
import XCTest

@MainActor
final class CallModelTests: XCTestCase {
    private var transport: FakeTransport!
    private var tokens: FakeTokens!
    private var model: CallModel!
    private var ended: [CallModel.CallEnded] = []
    
    override func setUp() async throws {
        transport = FakeTransport()
        tokens = FakeTokens(["tok-1", "tok-2", "tok-3"])
        model = CallModel(configuration: testConfiguration, tokens: tokens,
                          fetch: FakeFetch().fetch, transport: transport, audio: .silent)
        ended = []
        model.onCallEnded = { [unowned self] in ended.append($0) }
    }
    
    private func connect(intro: Bool) async {
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        transport.yield(.connected)
        await waitUntil { self.model.connection == .connected }
        transport.yield(.ready(chatID: "1", intro: intro))
        await waitUntil { self.model.sessionReady }
    }
    
    func testStartCallUsesRoomAndFreshBearer() async throws {
        XCTAssertFalse(model.callPresented)
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        XCTAssertTrue(model.callPresented)
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertEqual(model.roomID, "!room:example.com")
        XCTAssertEqual(model.agentName, "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        let req = transport.requests[0]
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok-1")
        let url = try XCTUnwrap(req.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.path(percentEncoded: false), "/voice/")
        XCTAssertTrue(url.absoluteString.contains("topic=!room:example.com"))
        XCTAssertFalse(url.absoluteString.contains("token"))
        XCTAssertFalse(url.absoluteString.contains("resume"))
        XCTAssertEqual(tokens.calls, 1)
    }
    
    func testEachExchangeIsMeasuredOnceForTheServer() async throws {
        await connect(intro: false)
        let delays = { self.transport.sent.compactMap {
            if case .delay(let delay) = $0 {
                delay
            } else {
                nil
            }
        } }
        let reply = { (turn: Int) in
            self.transport.yield(.replyStart(text: "Oui.", audio: .pcm, turn: turn))
            await waitUntil { self.model.assistantSpeaking }
            try await Task.sleep(for: .milliseconds(60))
            self.transport.yield(.audio(Data(count: 480)))
            self.transport.yield(.audio(Data(count: 480)))
            await waitUntil { self.model.assistantAudible }
            self.transport.yield(.replyEnd(text: "Oui.", turn: turn))
            try await Task.sleep(for: .milliseconds(50))
            self.model.handlePlaybackFinished()
        }
        await model.sendUtterance(text: "Tu es là ?", audioFallback: Data(), saidBy: .init(rank: 1, speech: 1, quiet: 0.52))
        try await Task.sleep(for: .milliseconds(100))
        try await reply(4)
        await waitUntil { delays().count == 1 }
        let delay = delays()[0]
        XCTAssertEqual(delay.turn, 4)
        XCTAssertEqual(delay.quiet, 520)
        XCTAssertGreaterThanOrEqual(delay.start, 100)
        XCTAssertGreaterThanOrEqual(delay.sound, delay.start + 60)
        XCTAssertNil(delay.ping, "no ping yet")
        
        try await reply(5)
        XCTAssertEqual(delays().count, 1, "an announcement answers nobody")
        
        await model.sendUtterance(text: "Et demain ?", audioFallback: Data(), saidBy: .init(rank: 2, speech: 1, quiet: 0.5))
        await model.sendUtterance(text: nil, audioFallback: Data([1]), saidBy: .init(rank: 3, speech: 1, quiet: 0.5))
        XCTAssertEqual(transport.sent.last, .audio(Data([1])))
        try await reply(6)
        XCTAssertEqual(delays().count, 1, "a cough while waiting: the time since the question is lost")
    }
    
    func testTheNextCallKeepsNothingOfALostOne() async throws {
        await connect(intro: false)
        await model.sendUtterance(text: "Tu es là ?", audioFallback: Data(), saidBy: .init(rank: 1, speech: 1, quiet: 0.5))
        transport.yield(.error(code: "no_slot", turn: nil))
        transport.finish()
        await waitUntil { self.model.connection == .disconnected }
        model.endCall()
        
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 2 }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "2", intro: true))
        await waitUntil { self.model.sessionReady }
        transport.yield(.replyStart(text: "Salut, je t'écoute.", audio: .pcm, turn: 0))
        transport.yield(.captions([.init(at: 0, text: "Salut, je t'écoute.")], turn: 0))
        transport.yield(.audio(Data(count: 480)))
        await waitUntil { self.model.assistantAudible }
        model.showCaptions(heard: 10)
        
        XCTAssertEqual(model.messages.map(\.text), ["Salut, je t'écoute."])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(transport.sent.contains {
            if case .delay = $0 {
                true
            } else {
                false
            }
        }, "the greeting doesn't answer the lost call's sentence")
    }
    
    func testTheVoiceIsReadInTheFormatItsReplyAnnounces() async {
        await connect(intro: false)
        await model.sendUtterance(text: "Tu es là ?", audioFallback: Data())
        transport.yield(.replyStart(text: "Oui.", audio: .init(format: "opus", rate: 24000, channels: 1), turn: 2))
        await waitUntil { self.model.assistantSpeaking }
        XCTAssertEqual(model.decoder.format.format, "opus")
        transport.yield(.replyStart(text: "Oui.", audio: .pcm, turn: 1))
        // Même d'un tour déjà dépassé : lu de travers, son son serait un grand bruit.
        await waitUntil { self.model.decoder.format == .pcm }
    }
    
    func testGreetingListeningReplyHangup() async throws {
        await connect(intro: true)
        XCTAssertTrue(model.introWaiting)
        XCTAssertFalse(model.acceptsSpeech)
        XCTAssertEqual(model.visualInput.introWaiting, true)
        
        transport.yield(.replyStart(text: "Salut Jane, je t'écoute.", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 1))
        await waitUntil { self.model.assistantSpeaking }
        XCTAssertFalse(model.introWaiting)
        XCTAssertFalse(model.assistantAudible, "not audible before the first PCM")
        transport.yield(.audio(Data(count: 480)))
        await waitUntil { self.model.assistantAudible }
        transport.yield(.captions([.init(at: 0, text: "Salut Jane, je t'écoute.")], turn: 1))
        transport.yield(.replyEnd(text: "Salut Jane, je t'écoute.", turn: 1))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.messages.isEmpty, "nothing came out of the loudspeaker yet")
        model.showCaptions(heard: 10)
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertEqual(model.messages.last?.role, .assistant)
        XCTAssertEqual(model.messages.last?.text, "Salut Jane, je t'écoute.")
        model.handlePlaybackFinished()
        XCTAssertFalse(model.assistantSpeaking)
        XCTAssertFalse(model.acceptsSpeech)
        await waitUntil { self.model.acceptsSpeech }
        
        await model.sendUtterance(text: "Quel temps fait-il ?", audioFallback: Data())
        XCTAssertTrue(model.awaitingReply)
        XCTAssertEqual(transport.sent.last, .utterance("Quel temps fait-il ?"))
        XCTAssertEqual(model.messages.last?.role, .user)
        
        transport.yield(.state(state: "tooling"))
        transport.yield(.tool(id: "t1", name: "WebSearch", phase: "start", summary: nil, durationMs: nil))
        transport.yield(.tool(id: "t1", name: nil, phase: nil, summary: "Je cherche la météo", durationMs: nil))
        await waitUntil { self.model.messages.last?.toolSummary == "Je cherche la météo" }
        XCTAssertEqual(model.activity, .tooling)
        XCTAssertFalse(model.acceptsSpeech, "not interruptible while tooling")
        XCTAssertTrue(model.messages.last?.toolRunning ?? false)
        transport.yield(.tool(id: "t1", name: nil, phase: "end", summary: nil, durationMs: 420))
        transport.yield(.state(state: "responding"))
        await waitUntil { self.model.messages.first { $0.role == .tool }?.toolDurationMs == 420 }
        XCTAssertTrue(model.awaitingReply, "still thinking until the voice starts")
        transport.yield(.replyStart(text: "Il fait beau.", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 2))
        await waitUntil { self.model.assistantSpeaking }
        XCTAssertFalse(model.awaitingReply)
        await waitUntil { self.model.activity == .responding }
        transport.yield(.captions([.init(at: 0, text: "Il fait", after: "t1"), .init(at: 200, text: " beau.", after: "t1")], turn: 2))
        transport.yield(.replyEnd(text: "Il fait beau.", turn: 2))
        try await Task.sleep(for: .milliseconds(50))
        model.showCaptions(heard: 150)
        XCTAssertEqual(model.messages.last?.text, "Il fait")
        model.showCaptions(heard: 250)
        XCTAssertEqual(model.messages.last?.text, "Il fait beau.")
        
        transport.yield(.hangup)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.callPresented)
        model.handlePlaybackFinished()
        await waitUntil { !self.model.callPresented }
        XCTAssertTrue(transport.sent.contains(.resync), "the recap is asked before closing")
        XCTAssertEqual(model.connection, .disconnected)
        XCTAssertEqual(ended.count, 1)
        XCTAssertEqual(ended.first?.reason, .agent)
        XCTAssertEqual(ended.first?.roomID, "!room:example.com")
        XCTAssertNotNil(ended.first?.duration)
    }
    
    func testUserHangsUp() async {
        await connect(intro: false)
        XCTAssertFalse(model.introWaiting)
        XCTAssertTrue(model.acceptsSpeech)
        model.endCall()
        XCTAssertEqual(model.notice, .ending)
        await waitUntil { !self.model.callPresented }
        XCTAssertEqual(ended.first?.reason, .user)
        XCTAssertNil(ended.first?.notice)
    }
    
    func testStaleTurnInterruptIgnored() async {
        await connect(intro: false)
        transport.yield(.replyStart(text: "Réponse", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 3))
        await waitUntil { self.model.assistantSpeaking }
        transport.yield(.replyInterrupted(turn: 2))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.assistantSpeaking)
        transport.yield(.replyInterrupted(turn: 3))
        await waitUntil { !self.model.assistantSpeaking }
    }
    
    func testServerErrorShowsNoticeAndEndsTurn() async {
        await connect(intro: false)
        transport.yield(.error(code: "turn_stalled", turn: nil))
        await waitUntil { self.model.notice == .agentSilent }
        XCTAssertEqual(model.connection, .connected)
    }
    
    func testReconnectsWithResumeAndFreshToken() async throws {
        await connect(intro: false)
        transport.finish()
        await waitUntil { self.model.reconnecting }
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertEqual(model.visualInput.reconnecting, true)
        await waitUntil(.seconds(5)) { self.transport.requests.count == 2 }
        let req = transport.requests[1]
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok-2", "a fresh token for the reconnect")
        XCTAssertTrue(try XCTUnwrap(req.url?.absoluteString.contains("resume=1")))
        transport.yield(.connected)
        transport.yield(.ready(chatID: "2", intro: false))
        await waitUntil { self.model.sessionReady }
        XCTAssertFalse(model.reconnecting)
    }
    
    func testCallStartAndVoiceSurviveAReconnect() async throws {
        model.startCall(roomID: "!room:x", agentName: "Atlas", voice: .male)
        XCTAssertNil(model.callStartedAt)
        await waitUntil { self.transport.requests.count == 1 }
        transport.yield(.connected)
        await waitUntil { self.model.connection == .connected }
        XCTAssertNil(model.callStartedAt, "not before the server's ready")
        transport.yield(.ready(chatID: "1", intro: false))
        await waitUntil { self.model.callStartedAt != nil }
        let start = model.callStartedAt
        transport.finish()
        await waitUntil(.seconds(5)) { self.transport.requests.count == 2 }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "2", intro: false))
        await waitUntil { self.model.sessionReady }
        XCTAssertEqual(model.callStartedAt, start)
        for request in transport.requests {
            XCTAssertTrue(try XCTUnwrap(request.url).absoluteString.contains("voice=male"))
        }
    }
    
    func testForbiddenStopsWithoutRetry() async {
        model.startCall(roomID: "!room:x", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        transport.yield(.rejected(httpStatus: 403))
        transport.finish()
        await waitUntil { self.model.notice == .noAccess }
        XCTAssertEqual(model.connection, .disconnected)
        XCTAssertFalse(model.reconnecting)
        XCTAssertTrue(model.callPresented, "the overlay stays to say why")
        try? await Task.sleep(for: .milliseconds(2300))
        model.redial()
        XCTAssertEqual(model.connection, .disconnected, "calling again can't help")
        XCTAssertEqual(transport.requests.count, 1, "no retry")
        model.endCall()
        XCTAssertEqual(ended.first?.notice, .noAccess)
    }
    
    func testARefusedTokenIsReplacedOnce() async {
        model.startCall(roomID: "!room:x", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        transport.yield(.rejected(httpStatus: 401))
        transport.finish()
        await waitUntil(.seconds(1)) { self.transport.requests.count == 2 }
        XCTAssertEqual(tokens.rejected, ["tok-1"])
        XCTAssertEqual(transport.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer tok-2")
        XCTAssertNil(model.notice)
        transport.yield(.connected)
        transport.yield(.ready(chatID: "1", intro: false))
        await waitUntil { self.model.sessionReady }
    }
    
    func testRefusedAgainEndsWithoutAccess() async {
        model.startCall(roomID: "!room:x", agentName: "Atlas")
        for attempt in 1...2 {
            await waitUntil(.seconds(1)) { self.transport.requests.count == attempt }
            transport.yield(.rejected(httpStatus: 401))
            transport.finish()
        }
        await waitUntil { self.model.notice == .noAccess }
        XCTAssertEqual(model.connection, .disconnected)
        XCTAssertTrue(model.callPresented, "the overlay stays to say why")
        try? await Task.sleep(for: .milliseconds(2300))
        XCTAssertEqual(transport.requests.count, 2, "no loop")
        XCTAssertEqual(tokens.rejected, ["tok-1", "tok-2"])
    }
    
    func testATokenRefusedDuringACallIsReplacedToo() async throws {
        await connect(intro: false)
        transport.finish()
        await waitUntil(.seconds(5)) { self.transport.requests.count == 2 }
        transport.yield(.rejected(httpStatus: 401))
        transport.finish()
        await waitUntil(.seconds(1)) { self.transport.requests.count == 3 }
        XCTAssertTrue(try XCTUnwrap(transport.requests[2].url?.absoluteString.contains("resume=1")))
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.connection, .connecting)
    }
    
    func testWithoutATokenNothingIsSentAndTheCallTriesAgain() async {
        tokens.error = URLError(.notConnectedToInternet)
        model.startCall(roomID: "!room:x", agentName: "Atlas")
        await waitUntil { self.tokens.calls == 1 }
        XCTAssertEqual(model.connection, .connecting)
        tokens.error = nil
        await waitUntil(.seconds(5)) { self.transport.requests.count == 1 }
        XCTAssertEqual(tokens.calls, 2)
    }
    
    func testRefusedMicrophoneEndsTheCallWithoutRedial() async {
        let model = makeModel(audio: .init(requestMicPermission: { false }, configureSession: { },
                                           deactivateSession: { }, makeEngine: { _, _, _, _ in nil }))
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { model.connection == .disconnected }
        XCTAssertEqual(model.micFailure, .denied)
        XCTAssertTrue(model.callPresented, "the call screen stays to say why")
        
        model.redial()
        XCTAssertEqual(model.connection, .disconnected, "only the Settings can help")
    }
    
    func testAudioThatCouldNotStartCanBeCalledAgain() async {
        let failsOnce = Box(true)
        let model = makeModel(audio: .init(requestMicPermission: { true },
                                           configureSession: {
                                               if failsOnce.value {
                                                   failsOnce.value = false
                                                   throw CocoaError(.featureUnsupported)
                                               }
                                           },
                                           deactivateSession: { }, makeEngine: { _, _, _, _ in nil }))
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { model.connection == .disconnected }
        XCTAssertEqual(model.micFailure, .unavailable)
        
        model.redial()
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertNil(model.micFailure)
        await waitUntil { self.transport.requests.count == 1 }
    }
    
    private func makeModel(audio: CallAudioEnvironment) -> CallModel {
        CallModel(configuration: testConfiguration, tokens: tokens, fetch: FakeFetch().fetch, transport: transport, audio: audio)
    }
    
    func testPoolFullEndsWithoutRetry() async throws {
        await connect(intro: false)
        transport.yield(.error(code: "no_slot", turn: nil))
        transport.finish()
        await waitUntil { self.model.connection == .disconnected }
        XCTAssertEqual(model.notice, .callUnavailable)
        XCTAssertFalse(model.reconnecting)
        
        model.redial()
        XCTAssertTrue(model.callPresented)
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.callStartedAt)
        await waitUntil { self.transport.requests.count == 2 }
        XCTAssertFalse(try XCTUnwrap(transport.requests[1].url?.absoluteString.contains("resume")), "a new call, not a resumed one")
        XCTAssertTrue(ended.isEmpty, "the call screen stays")
    }
    
    func testHangingUpDuringServerFarewell() async {
        await connect(intro: false)
        transport.yield(.replyStart(text: "Complet.", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 1))
        await waitUntil { self.model.assistantSpeaking }
        transport.yield(.error(code: "no_slot", turn: nil))
        transport.finish()
        await waitUntil { !self.model.acceptsSpeech }
        XCTAssertTrue(model.callPresented)
        model.endCall()
        XCTAssertFalse(model.callPresented)
        XCTAssertFalse(transport.sent.contains(.resync), "no recap over a closed socket")
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(ended.count, 1)
        XCTAssertEqual(ended.first?.notice, .callUnavailable)
        XCTAssertFalse(model.callPresented)
    }
    
    func testAccessRevokedStopsAtOnce() async {
        await connect(intro: false)
        transport.yield(.replyStart(text: "Réponse", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 1))
        await waitUntil { self.model.assistantSpeaking }
        transport.yield(.error(code: "access_revoked", turn: nil))
        transport.finish()
        await waitUntil(.seconds(2)) { self.model.connection == .disconnected }
        XCTAssertFalse(model.assistantSpeaking)
        XCTAssertEqual(model.notice, .noAccess)
        XCTAssertTrue(model.callPresented, "the overlay stays to say why")
    }
    
    func testReadingTheMicrophonePromptIsNotALostConnection() async {
        let answered = Box(false)
        let model = makeModel(audio: .init(requestMicPermission: {
            while !answered.value {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return true
        }, configureSession: { }, deactivateSession: { }, makeEngine: { _, _, _, _ in nil }))
        model.reconnectWindow = .milliseconds(200)
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertNil(model.notice)
        
        answered.value = true
        await waitUntil { self.transport.requests.count == 1 }
        await waitUntil { model.notice == .unreachable }
        XCTAssertEqual(model.connection, .disconnected, "the deadline runs again once answered")
    }
    
    func testTheServerTranscribesUntilThePhoneCan() async {
        let ready = Box(false)
        let streamed = Box([Bool]())
        let model = makeModel(audio: .init(requestMicPermission: { true }, configureSession: { }, deactivateSession: { },
                                           makeEngine: { _, _, _, streamASR in
                                               streamed.change { $0.append(streamASR) }
                                               return nil
                                           },
                                           transcribesOnDevice: { _ in ready.value }))
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        XCTAssertEqual(streamed.value, [true])
        XCTAssertEqual(transport.requests[0].url?.query()?.contains("asr=stream"), true)
        
        ready.value = true
        transport.finish()
        await waitUntil(.seconds(5)) { self.transport.requests.count == 2 }
        XCTAssertEqual(streamed.value, [true, false])
        XCTAssertEqual(transport.requests[1].url?.query()?.contains("asr=stream"), false)
    }
    
    func testReadingTheTranscriptionPromptIsNotALostConnection() async {
        let answered = Box(false)
        let model = makeModel(audio: .init(requestMicPermission: { true }, configureSession: { }, deactivateSession: { },
                                           makeEngine: { _, _, _, _ in nil },
                                           transcribesOnDevice: { _ in
                                               while !answered.value {
                                                   try? await Task.sleep(for: .milliseconds(10))
                                               }
                                               return false
                                           }))
        model.reconnectWindow = .milliseconds(200)
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertNil(model.notice)
        
        answered.value = true
        await waitUntil { self.transport.requests.count == 1 }
        model.endCall()
    }
    
    func testAMicrophoneAllowedAfterTheHangUpStaysClosed() async {
        let answered = Box(false)
        let configured = Box(false)
        let model = makeModel(audio: .init(requestMicPermission: {
                while !answered.value {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return true
            }, configureSession: { configured.value = true }, deactivateSession: { },
            makeEngine: { _, _, _, _ in nil }))
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { self.tokens.calls == 1 }
        model.endCall()
        answered.value = true
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(configured.value, "the audio of a finished call stays closed")
        XCTAssertTrue(transport.requests.isEmpty)
    }
    
    func testAToolCutByAReconnectDoesNotLeaveTheAgentDeaf() async {
        await connect(intro: false)
        transport.yield(.state(state: "tooling"))
        await waitUntil { self.model.activity == .tooling }
        XCTAssertFalse(model.acceptsSpeech)
        transport.finish()
        await waitUntil(.seconds(5)) { self.transport.requests.count == 2 }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "2", intro: false))
        await waitUntil { self.model.sessionReady }
        XCTAssertTrue(model.acceptsSpeech)
    }
    
    func testAudioRefusedDuringAReconnectIsTriedAgain() async {
        let sessions = Box((configured: 0, refused: false, deactivated: 0))
        let model = makeModel(audio: .init(requestMicPermission: { true },
                                           configureSession: {
                                               if sessions.value.refused {
                                                   sessions.change { $0.refused = false }
                                                   throw CocoaError(.featureUnsupported)
                                               }
                                               sessions.change { $0.configured += 1 }
                                           },
                                           deactivateSession: { sessions.change { $0.deactivated += 1 } },
                                           makeEngine: { _, _, _, _ in nil }))
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil { self.transport.requests.count == 1 }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "1", intro: false))
        await waitUntil { model.sessionReady }
        
        sessions.change { $0.refused = true }
        transport.finish()
        await waitUntil(.seconds(6)) { self.transport.requests.count == 2 }
        XCTAssertEqual(model.connection, .connecting)
        XCTAssertNil(model.micFailure)
        XCTAssertEqual(sessions.value.deactivated, 0, "the audio session outlives the cut")
        model.endCall()
        XCTAssertEqual(sessions.value.deactivated, 1)
    }
    
    func testHangingUpDuringTheGreetingLeavesNothingToTheNextCall() async {
        await connect(intro: true)
        transport.yield(.replyStart(text: "Salut Jane", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 1))
        await waitUntil { self.model.assistantSpeaking }
        XCTAssertTrue(model.introInProgress)
        model.endCall()
        await waitUntil { !self.model.callPresented }
        
        model.startCall(roomID: "!other:example.com", agentName: "Nova")
        await waitUntil { self.transport.requests.count == 2 }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "2", intro: false))
        await waitUntil { self.model.sessionReady }
        XCTAssertTrue(model.acceptsSpeech)
        transport.yield(.replyStart(text: "Bonjour", audio: .pcm, turn: 1))
        transport.yield(.captions([.init(at: 0, text: "Bonjour")], turn: 1))
        await waitUntil { self.model.assistantSpeaking }
        try? await Task.sleep(for: .milliseconds(50))
        model.showCaptions(heard: 10)
        XCTAssertEqual(model.messages.map(\.text), ["Bonjour"])
    }
    
    func testALongToolIsNotASilence() async {
        model.replyMaxWait = .milliseconds(200)
        await connect(intro: false)
        await model.sendUtterance(text: "Cherche", audioFallback: Data())
        transport.yield(.state(state: "tooling"))
        await waitUntil { self.model.activity == .tooling }
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(model.notice)
        XCTAssertTrue(model.awaitingReply)
        
        transport.yield(.state(state: "responding"))
        await waitUntil { self.model.notice == .agentSilent }
        XCTAssertFalse(model.awaitingReply)
    }
    
    func testEachSentenceHasItsOwnWait() async {
        model.replyMaxWait = .milliseconds(600)
        await connect(intro: false)
        await model.sendUtterance(text: "Un", audioFallback: Data())
        try? await Task.sleep(for: .milliseconds(400))
        await model.sendUtterance(text: "Deux", audioFallback: Data())
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(model.notice)
        await waitUntil { self.model.notice == .agentSilent }
    }
    
    func testASilentLineIsTakenUpAgain() async {
        model.keepaliveInterval = .milliseconds(100)
        await connect(intro: false)
        await waitUntil { self.model.reconnecting }
        XCTAssertTrue(transport.sent.contains(.ping))
        XCTAssertEqual(transport.closeCount, 1)
    }
    
    /// Through Matrix, a call waits for the network much longer: the link says when it is lost.
    func testASilentLineThatWatchesItselfIsLeftToIt() async {
        transport.watchesSilence = true
        model.keepaliveInterval = .milliseconds(50)
        await connect(intro: false)
        await waitUntil { self.transport.sent.count { $0 == .ping } >= 5 }
        XCTAssertEqual(model.connection, .connected)
        XCTAssertEqual(transport.closeCount, 0)
    }
    
    func testALineThatAnswersIsKept() async {
        model.keepaliveInterval = .milliseconds(50)
        await connect(intro: false)
        var answered = 0
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(10))
            let sent = transport.sent.count { $0 == .ping }
            while answered < sent {
                transport.yield(.pong)
                answered += 1
            }
        }
        XCTAssertGreaterThan(answered, 3)
        XCTAssertEqual(model.connection, .connected)
        XCTAssertEqual(transport.closeCount, 0)
    }
    
    func testACallEndedByTheServerClosesEvenIfItDoesNot() async {
        model.serverCloseMaxWait = .milliseconds(100)
        await connect(intro: false)
        transport.yield(.error(code: "no_slot", turn: nil))
        await waitUntil { self.model.connection == .disconnected }
        XCTAssertEqual(model.notice, .callUnavailable)
    }
    
    func testLiveSoundLeavesInTheOrderItWasSaid() async throws {
        let engine = Box<VoiceAudio?>(nil)
        model = makeModel(audio: .stopped {
            let audio = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false, streamASR: true, endOfTurn: nil)
            engine.value = audio
            return audio
        })
        await connect(intro: false)
        let audio = try XCTUnwrap(engine.value)
        let chunks = (0..<200).map { Data([UInt8($0)]) }
        chunks.forEach { audio.onAudioChunk?($0) }
        audio.onStreamFlush?()
        await waitUntil { self.transport.sent.contains(.flush) }
        XCTAssertEqual(transport.sent, chunks.map { .audioChunk($0) } + [.flush])
    }
    
    func testFilesOpenedDuringACallGoWithIt() async throws {
        await connect(intro: false)
        let file = CallModel.attachmentFile(roomID: "!room:example.com", path: "/out/a.pdf", name: "a.pdf")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        model.endCall()
        await waitUntil { !self.model.callPresented }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
    
    func testTopicActivityFileBubble() async {
        await connect(intro: false)
        transport.yield(.topicActivity(entries: [JournalEntry(kind: "file", role: "assistant", text: "rapport.pdf",
                                                              fileName: "rapport.pdf", filePath: "/out/rapport.pdf")]))
        await waitUntil { self.model.messages.count == 1 }
        XCTAssertEqual(model.messages[0].role, .file)
        XCTAssertEqual(model.messages[0].fileSender, .assistant)
        XCTAssertEqual(model.messages[0].filePath, "/out/rapport.pdf")
    }
    
    func testARoomMessageGoesAboveTheSentenceBeingSaid() async {
        await connect(intro: false)
        transport.yield(.transcriptPartial(text: "Je voudrais"))
        transport.yield(.topicActivity(entries: [JournalEntry(kind: "message", role: "assistant", text: "C'est fait.")]))
        transport.yield(.transcriptPartial(text: "Je voudrais partir samedi"))
        await waitUntil { self.model.messages.contains { $0.text == "Je voudrais partir samedi" } }
        XCTAssertEqual(model.messages.map(\.text), ["C'est fait.", "Je voudrais partir samedi"])
        transport.yield(.transcript(text: "Je voudrais partir samedi."))
        transport.yield(.topicActivity(entries: [JournalEntry(kind: "message", role: "assistant", text: "Autre chose.")]))
        await waitUntil { self.model.messages.count == 3 }
        XCTAssertEqual(model.messages.map(\.text), ["C'est fait.", "Je voudrais partir samedi.", "Autre chose."])
    }
    
    func testTheLastWordWaitsForTheNextOneBeforeItShows() async {
        await connect(intro: false)
        model.lastWordWait = .seconds(60)
        transport.yield(.transcriptPartial(text: "Je"))
        transport.yield(.transcriptPartial(text: "Je voudrez"))
        await waitUntil { !self.model.messages.isEmpty }
        XCTAssertEqual(model.messages.map(\.text), ["Je"])
        transport.yield(.transcriptPartial(text: "Je voudrais partir"))
        await waitUntil { self.model.messages.last?.text == "Je voudrais" }
        transport.yield(.transcript(text: "Je voudrais partir."))
        await waitUntil { self.model.messages.last?.text == "Je voudrais partir." }
        XCTAssertEqual(model.messages.count, 1)
    }
    
    func testALastWordWithNothingAfterItShows() async {
        await connect(intro: false)
        model.lastWordWait = .milliseconds(50)
        transport.yield(.transcriptPartial(text: "Samedi"))
        await waitUntil { self.model.messages.last?.text == "Samedi" }
        // Partie avant ce délai, la phrase garde son texte définitif.
        model.lastWordWait = .milliseconds(200)
        transport.yield(.transcriptPartial(text: "Samedi matin"))
        transport.yield(.transcript(text: "Samedi matin."))
        await waitUntil { self.model.messages.last?.text == "Samedi matin." }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.messages.map(\.text), ["Samedi matin."])
    }
    
    func testAttachmentFilesAreKeyedByRoomAndPath() {
        let a = CallModel.attachmentFile(roomID: "!a:x", path: "/out/rapport.pdf", name: "rapport.pdf")
        XCTAssertEqual(a, CallModel.attachmentFile(roomID: "!a:x", path: "/out/rapport.pdf", name: "rapport.pdf"))
        XCTAssertEqual(a.lastPathComponent, "rapport.pdf")
        XCTAssertNotEqual(a, CallModel.attachmentFile(roomID: "!a:x", path: "/old/rapport.pdf", name: "rapport.pdf"))
        XCTAssertNotEqual(a, CallModel.attachmentFile(roomID: "!b:x", path: "/out/rapport.pdf", name: "rapport.pdf"))
        XCTAssertEqual(CallModel.attachmentFile(roomID: "!a:x", path: "/p", name: "a/b").lastPathComponent, "a_b")
    }
    
    func testAttachmentRefusedTwiceSaysNoAccess() async {
        let fetch = FakeFetch()
        fetch.handler = { _ in (401, Data()) }
        model = CallModel(configuration: testConfiguration, tokens: tokens,
                          fetch: fetch.fetch, transport: transport, audio: .silent)
        await connect(intro: false)
        model.openAttachment(CallModel.ChatMessage(role: .file, text: "a.pdf", fileName: "a.pdf", filePath: "/out/\(UUID().uuidString).pdf"))
        await waitUntil { self.model.downloadError != nil }
        XCTAssertEqual(model.downloadError, VoiceRequestError.forbidden.message)
        XCTAssertEqual(fetch.requests.count, 2)
        XCTAssertNil(model.previewURL)
    }
    
    func testMuteIsKeptInVisualInput() async {
        await connect(intro: false)
        model.toggleMicMuted()
        XCTAssertTrue(model.micMuted)
        XCTAssertTrue(model.visualInput.micMuted)
        model.setMicMuted(false)
        XCTAssertFalse(model.visualInput.micMuted)
    }
}
