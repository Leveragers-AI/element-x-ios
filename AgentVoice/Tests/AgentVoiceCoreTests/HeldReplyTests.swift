@testable import AgentVoiceCore
import XCTest

final class HeldReplyRuleTests: XCTestCase {
    private let start = ContinuousClock.now
    
    private func canPlay(speech: Double, awaitsText: Bool = false, lastWordAt: Double? = nil, after waited: Double) -> Bool {
        var held = HeldReply(since: start)
        return held.canPlay(over: .init(speech: speech, awaitsText: awaitsText), lastWordAt: lastWordAt.map { start + .seconds($0) }, now: start + .seconds(waited))
    }
    
    func testNobodyHasTheFloor() {
        XCTAssertTrue(canPlay(speech: 0, after: 0))
    }
    
    func testABeginningVoiceHasAMomentToSettle() {
        XCTAssertFalse(canPlay(speech: 0.2, after: 0.2))
        XCTAssertTrue(canPlay(speech: 0.2, after: 0.4), "a cough")
        XCTAssertFalse(canPlay(speech: 0.5, after: 0.4))
    }
    
    func testAVoiceWithoutWordsIsANoise() {
        XCTAssertFalse(canPlay(speech: 1, after: 1.4))
        XCTAssertTrue(canPlay(speech: 2, after: 1.5))
    }
    
    func testWordsHoldTheReplyAsLongAsTheyKeepComing() {
        XCTAssertFalse(canPlay(speech: 60, lastWordAt: 58, after: 60))
        XCTAssertFalse(canPlay(speech: 60, lastWordAt: 56, after: 60), "a pause of a sentence lasts 4 s at most")
        XCTAssertTrue(canPlay(speech: 60, lastWordAt: 55, after: 60), "the street goes on, the person has finished")
        XCTAssertFalse(canPlay(speech: 10, lastWordAt: -1, after: 0), "words from before the reply count")
    }
    
    func testAClosedSentenceWaitsForItsTextAndTheNextVoiceIsJudgedAfterIt() {
        var held = HeldReply(since: start)
        func canPlay(_ voice: VoiceAudio.Voice, at time: Double) -> Bool {
            held.canPlay(over: voice, lastWordAt: nil, now: start + .seconds(time))
        }
        XCTAssertFalse(canPlay(.init(speech: 0, awaitsText: true), at: 10))
        XCTAssertFalse(canPlay(.init(speech: 3, awaitsText: true), at: 12))
        XCTAssertFalse(canPlay(.init(speech: 4), at: 13))
        XCTAssertTrue(canPlay(.init(speech: 5), at: 13.5))
    }
}

/// La vie d'une phrase (dite, close et sans texte encore, partie, jetée) contre celle d'une réponse (écrite, retenue,
/// audible, jetée). Tout passe par le vrai moteur, avec un micro de synthèse.
@MainActor
final class HeldReplyTests: XCTestCase {
    private enum Listening { case onDevice, byTheServer, soundOnly }
    
    private var transport: FakeTransport!
    private var transcriber: FakeTranscriber!
    private var engines: [VoiceAudio] = []
    private var model: CallModel!
    private var mic: FakeMic!
    
    override func setUp() async throws {
        await call(.onDevice)
    }
    
    private func call(_ listening: Listening) async {
        transport = FakeTransport()
        transcriber = FakeTranscriber()
        engines = []
        let time = Box(100.0)
        model = CallModel(configuration: testConfiguration, tokens: FakeTokens(), fetch: FakeFetch().fetch, transport: transport,
                          audio: .stopped { [unowned self] in
                              let audio = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false,
                                                     streamASR: listening == .byTheServer, endOfTurn: nil,
                                                     transcriber: listening == .onDevice ? transcriber : nil, now: { time.value })
                              audio.setRoute(.speaker)
                              engines.append(audio)
                              return audio
                          })
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await connected()
        mic = FakeMic(engines[0], time: time)
    }
    
    private func connected(_ time: Int = 1) async {
        await waitUntil(.seconds(5)) { self.transport.requests.count == time }
        transport.yield(.connected)
        await waitUntil { self.model.connection == .connected }
    }
    
    private func ready(intro: Bool = false) async {
        transport.yield(.ready(chatID: "1", intro: intro))
        await waitUntil { self.model.sessionReady }
    }
    
    /// La première phrase est partie, sa réponse s'écrit.
    private func ask() async {
        await ready()
        await model.sendUtterance(text: "Je voudrais partir samedi", audioFallback: Data())
        transport.yield(.textDelta(text: "Samedi, "))
        transport.yield(.textDelta(text: "très bien."))
        await waitUntil { self.model.messages.last?.text == "Samedi, très bien." }
    }
    
    private func start(_ text: String = "Samedi, très bien.", turn: Int = 1) async {
        transport.yield(.replyStart(text: text, audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: turn))
        await waitUntil { self.model.assistantSpeaking }
    }
    
    private func reply(_ text: String = "Samedi, très bien.", turn: Int = 1) async {
        await start(text, turn: turn)
        transport.yield(.audio(Data(count: 4800)))
        await pass(0.05)
    }
    
    /// La personne dit quelque chose, que l'écran montre.
    private func say(_ words: String, for seconds: Double = 0.6) {
        mic.speak(seconds)
        transcriber.onPartial?(words)
    }
    
    private func pass(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
    
    /// Ce qui part au serveur, sans les signaux de parole, les nombres et les morceaux de son.
    private var sent: [ClientFrame] {
        transport.sent.filter {
            switch $0 {
            case .speaking, .crossTalk, .ping, .audioChunk: false
            default: true
            }
        }
    }
    
    private var bubbles: [String] {
        model.messages.map(\.text)
    }
    
    private let first = ClientFrame.utterance("Je voudrais partir samedi")
    private let second = ClientFrame.utterance("ou plutôt dimanche")
    
    private func expectDropped(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.sent.last == self.second }
        XCTAssertEqual(sent, [first, .interrupt(playedMs: 0), second], file: file, line: line)
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "ou plutôt dimanche"], "nobody heard that reply", file: file, line: line)
        XCTAssertFalse(model.assistantSpeaking, file: file, line: line)
        XCTAssertTrue(model.awaitingReply, file: file, line: line)
    }
    
    private func expectPlayed(within limit: Duration = .seconds(1), file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(limit, file: file, line: line) { self.model.lastLatencyMs != nil }
        XCTAssertEqual(sent, [first], file: file, line: line)
        XCTAssertEqual(bubbles.first { $0.hasPrefix("Samedi") }, "Samedi, très bien.", file: file, line: line)
    }
    
    // MARK: - La réponse arrive pendant que la phrase est dite
    
    func testASentenceFinishedOverAHeldReplyDropsIt() async {
        await ask()
        say("ou plutôt")
        await reply()
        XCTAssertFalse(model.assistantAudible, "held")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
        
        // La fin de la réponse jetée est encore en route, puis le serveur en a fini avec elle.
        transport.yield(.textDelta(text: "Je regarde"))
        transport.yield(.replyEnd(text: "Samedi, très bien. Je regarde", turn: 1))
        transport.yield(.audio(Data(count: 4800)))
        transport.yield(.pong)
        transport.yield(.replyInterrupted(turn: 1))
        transport.yield(.textDelta(text: "Dimanche, d'accord."))
        await waitUntil { self.model.messages.last?.role == .assistant }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "ou plutôt dimanche", "Dimanche, d'accord."])
        await reply("Dimanche, d'accord.", turn: 4)
        XCTAssertTrue(model.assistantAudible)
    }
    
    func testANoiseClosedWithoutATextPlaysTheReply() async {
        await ask()
        mic.speak(0.6)
        await reply()
        transport.yield(.replyEnd(text: "Samedi, très bien.", turn: 1))
        await pass(0.05)
        XCTAssertTrue(model.assistantSpeaking, "nothing played, so nothing is finished")
        XCTAssertFalse(model.assistantAudible)
        mic.close()
        await transcriber.finish(nil)
        await expectPlayed()
        await waitUntil { !self.model.assistantSpeaking }
    }
    
    func testACoughWhenTheReplyStartsOnlyDelaysIt() async {
        await ask()
        mic.speak(0.17)
        await reply()
        XCTAssertFalse(model.assistantAudible)
        await expectPlayed()
    }
    
    func testAVoiceThrownAwayPlaysTheReply() async {
        await ask()
        mic.speak(0.17)
        await reply()
        mic.close()
        await transcriber.finish(nil)
        await expectPlayed(within: .milliseconds(250))
    }
    
    func testANoisyStreetDoesNotHoldTheReplyForLong() async {
        await ask()
        mic.speak(0.6)
        await reply()
        for _ in 0..<10 {
            mic.speak(0.1)
            await pass(0.1)
        }
        XCTAssertFalse(model.assistantAudible)
        await expectPlayed()
        
        // Le bruit s'arrête enfin : il ne coupe pas l'agent.
        mic.close()
        await transcriber.finish(nil)
        await pass(0.1)
        XCTAssertTrue(model.assistantSpeaking)
        XCTAssertEqual(sent, [first])
    }
    
    func testWordsKeepTheReplyWaiting() async {
        await ask()
        say("ou")
        await reply()
        for text in ["ou plutôt", "ou plutôt dimanche", "ou plutôt dimanche matin"] {
            say(text)
            await pass(0.7)
        }
        XCTAssertFalse(model.assistantAudible, "more than a wordless noise would get")
    }
    
    // MARK: - La phrase est close, son texte n'est pas arrivé
    
    func testAReplyThatArrivesBeforeTheTextOfTheSentenceIsHeld() async {
        await ask()
        say("ou plutôt")
        mic.close()
        await reply()
        XCTAssertFalse(model.assistantAudible, "held")
        await pass(1.8)
        XCTAssertFalse(model.assistantAudible, "the text decides, however late")
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    func testAReplyThatArrivesBeforeTheTextOfANoiseIsPlayed() async {
        await ask()
        mic.speak(0.6)
        mic.close()
        await reply()
        XCTAssertFalse(model.assistantAudible)
        await transcriber.finish(nil)
        await expectPlayed()
    }
    
    func testSpeakingAgainBeforeTheTextArrivesKeepsTheReplyWaiting() async {
        await ask()
        say("ou plutôt")
        await reply()
        mic.close()
        await pass(1.6)
        mic.speak(0.3)
        await pass(0.2)
        mic.speak(0.6)
        await pass(0.2)
        XCTAssertFalse(model.assistantAudible)
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    func testACoughBeforeTheTextArrivesDoesNotReleaseTheReply() async {
        await ask()
        say("ou plutôt")
        await reply()
        mic.close()
        mic.speak(0.2)
        mic.close()
        await pass(0.6)
        XCTAssertFalse(model.assistantAudible)
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    func testTheNextVoiceTakesOverFromANoise() async {
        await ask()
        mic.speak(0.6)
        await reply()
        mic.close()
        mic.speak(0.3)
        await pass(1.6)
        await transcriber.finish(nil)
        await pass(0.1)
        say("ou plutôt")
        await pass(1.7)
        XCTAssertFalse(model.assistantAudible, "judged from here, not from the noise before")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    // MARK: - Une réponse seulement écrite
    
    func testAReplyOnlyWrittenIsNotHeardEither() async {
        await ask()
        say("ou plutôt dimanche")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
        XCTAssertTrue(transport.sent.contains(.ping))
        
        // Ses derniers mots sont encore en route, et sa voix part juste avant que le serveur apprenne la coupure.
        transport.yield(.textDelta(text: " Je regarde"))
        transport.yield(.replyStart(text: "Samedi, très bien.", audio: .init(format: "pcm_s16le", rate: 24000, channels: 1), turn: 1))
        transport.yield(.audio(Data(count: 4800)))
        transport.yield(.pong)
        transport.yield(.textDelta(text: "Dimanche, d'accord."))
        await waitUntil { self.model.messages.last?.role == .assistant }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "ou plutôt dimanche", "Dimanche, d'accord."])
        XCTAssertFalse(model.assistantAudible)
    }
    
    func testAReplyStartedWithoutASoundIsNotHeardEither() async {
        await ask()
        await start()
        mic.speak(0.6)
        mic.close()
        await transcriber.finish(nil)
        await pass(0.1)
        XCTAssertTrue(model.assistantSpeaking, "a noise changes nothing")
        XCTAssertEqual(sent, [first])
        
        say("ou plutôt dimanche")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    func testAReplyStillAwaitedIsNotHeardEither() async {
        await ready()
        await model.sendUtterance(text: "Je voudrais partir samedi", audioFallback: Data())
        say("ou plutôt dimanche")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await waitUntil { self.sent.last == self.second }
        await waitUntil { self.transport.sent.last == .ping }
        XCTAssertEqual(sent, [first, .interrupt(playedMs: 0), second], "its first words may be on their way")
        
        // Le premier mot de la réponse à la première phrase était en route.
        transport.yield(.textDelta(text: "Samedi, "))
        transport.yield(.pong)
        transport.yield(.textDelta(text: "Dimanche, d'accord."))
        await waitUntil { self.model.messages.last?.role == .assistant }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "ou plutôt dimanche", "Dimanche, d'accord."])
    }
    
    func testANoiseWhileTheReplyIsWrittenDoesNotDropIt() async {
        await ask()
        mic.speak(0.6)
        mic.close()
        await transcriber.finish(nil)
        await waitUntil { self.sent.count == 2 }
        XCTAssertEqual(sent.first, first)
        guard case .audio = sent.last else { return XCTFail("the server hears it is a noise") }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "Samedi, très bien."])
    }
    
    func testTheServerDecidesWhatASoundDoesToAReplyBeingWritten() async {
        await call(.soundOnly)
        await ask()
        mic.speak(0.6)
        mic.close()
        await waitUntil { self.sent.count == 2 }
        // Ce n'était qu'un bruit pour lui : il continue d'écrire.
        transport.yield(.textDelta(text: "Je regarde."))
        await waitUntil { self.bubbles.last == "Je regarde." }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "Samedi, très bien.", "Je regarde."])
        
        mic.speak(0.6)
        mic.close()
        await waitUntil { self.sent.count == 3 }
        transport.yield(.textDelta(text: "Un instant"))
        transport.yield(.transcript(text: "ou plutôt dimanche"))
        transport.yield(.textDelta(text: "Dimanche, d'accord."))
        await waitUntil { self.bubbles.last == "Dimanche, d'accord." }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "ou plutôt dimanche", "Dimanche, d'accord."])
    }
    
    // MARK: - Une réponse déjà entendue
    
    func testAReplyAlreadyHeardIsCutAsBefore() async {
        await ask()
        await reply()
        XCTAssertTrue(model.assistantAudible, "nobody speaks: it plays")
        mic.audio.onBargeIn?()
        await waitUntil { !self.model.assistantSpeaking }
        say("ou plutôt dimanche")
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await waitUntil { self.sent.last == self.second }
        XCTAssertEqual(sent, [first, .interrupt(playedMs: 1), second], "zero is kept for a reply nobody heard")
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi", "Samedi, très bien.", "ou plutôt dimanche"])
    }
    
    // MARK: - Sans transcription sur l'appareil
    
    func testASentenceWhoseTranscriptionFailedLeavesAsSound() async {
        await ask()
        mic.speak(0.6)
        await reply()
        XCTAssertFalse(model.assistantAudible)
        mic.close()
        await transcriber.end(.failed)
        await waitUntil { self.sent.count == 3 }
        XCTAssertEqual(sent.prefix(2), [first, .interrupt(playedMs: 0)])
        guard case .audio = sent.last else { return XCTFail("nobody knows what was said") }
        XCTAssertEqual(bubbles, ["Je voudrais partir samedi"])
    }
    
    func testASoundWithoutTranscriptionIsNeverLost() async {
        for seconds in [0.6, 4] {
            await call(.soundOnly)
            await ask()
            mic.speak(seconds)
            await reply()
            XCTAssertFalse(model.assistantAudible)
            mic.close()
            await waitUntil { self.sent.count == 3 }
            XCTAssertEqual(sent.prefix(2), [first, .interrupt(playedMs: 0)])
            guard case .audio = sent.last else { return XCTFail("nobody can tell it was a noise") }
        }
    }
    
    func testSoundTranscribedByTheServer() async {
        await call(.byTheServer)
        await ask()
        mic.speak(0.6)
        await reply()
        mic.close()
        await waitUntil { self.sent.last == .flush }
        XCTAssertEqual(sent, [first, .interrupt(playedMs: 0), .flush], "no word came back yet: the server will say")
        
        transport.yield(.pong)
        await model.sendUtterance(text: "Et le retour ?", audioFallback: Data())
        transport.yield(.pong)
        mic.speak(0.6)
        transport.yield(.transcriptPartial(text: "le lundi"))
        await reply("Le retour ?", turn: 2)
        XCTAssertFalse(model.assistantAudible)
        mic.close()
        await waitUntil { self.sent.last == .flush }
        XCTAssertEqual(sent.suffix(3), [.utterance("Et le retour ?"), .interrupt(playedMs: 0), .flush])
    }
    
    // MARK: - Ce qui arrive pendant un appel
    
    func testTheMicrophoneMutedInTheMiddleGivesTheFloorBack() async {
        await ask()
        say("ou plutôt", for: 3)
        await reply()
        XCTAssertFalse(model.assistantAudible)
        model.setMicMuted(true)
        mic.hear(0)
        await expectPlayed()
    }
    
    func testMutingAfterALongSentenceSendsIt() async {
        await ask()
        say("ou plutôt dimanche", for: 6)
        await reply()
        model.setMicMuted(true)
        mic.hear(0.1)
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
    }
    
    func testASentenceSaidWhileAToolRunsDoesNotLoseTheReply() async {
        await ask()
        say("ou plutôt dimanche")
        await reply()
        transport.yield(.state(state: "tooling"))
        await waitUntil { self.model.activity == .tooling }
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await waitUntil { self.model.assistantAudible }
        XCTAssertEqual(sent, [first], "the server takes no sentence while a tool runs")
    }
    
    func testANoiseRefusedDuringAToolDoesNotSilenceTheNextSentence() async {
        await ask()
        mic.speak(0.6)
        await reply()
        await expectPlayed(within: .seconds(2))
        transport.yield(.state(state: "tooling"))
        await waitUntil { self.model.activity == .tooling }
        mic.close()
        await transcriber.finish(nil)
        await pass(0.1)
        transport.yield(.state(state: "responding"))
        await waitUntil { self.model.activity == .responding }
        model.handlePlaybackFinished()
        
        mic.speak(1)
        mic.close()
        await transcriber.finish(nil)
        await waitUntil { self.sent.count == 2 }
        guard case .audio = sent.last else { return XCTFail("a failed transcription leaves as sound") }
    }
    
    func testAServerErrorKeepsWhatWasAlreadyReceived() async {
        for error in [ServerMessage.error(code: "tts_failed", turn: 1), .replyInterrupted(turn: 1)] {
            await call(.onDevice)
            await ask()
            mic.speak(0.6)
            await reply()
            transport.yield(error)
            await pass(0.1)
            XCTAssertFalse(model.assistantAudible, "still held")
            mic.close()
            await transcriber.finish(nil)
            await expectPlayed()
        }
    }
    
    func testTheGreetingIsNeverHeld() async {
        await ready(intro: true)
        mic.speak(1)
        await reply("Bonjour.")
        XCTAssertTrue(model.assistantAudible)
    }
    
    func testALostConnectionForgetsTheHeldReply() async {
        await ask()
        say("ou plutôt")
        await reply()
        transport.finish()
        await waitUntil { self.model.reconnecting }
        XCTAssertFalse(model.assistantSpeaking)
        await connected(2)
        await ready()
        await pass(0.6)
        XCTAssertFalse(model.assistantAudible)
        XCTAssertTrue(model.acceptsSpeech)
    }
    
    func testAGoodbyeNobodyHeardDoesNotHangUpOnThePerson() async {
        model.hangupMaxWait = .milliseconds(200)
        await ask()
        say("ou plutôt")
        await reply()
        transport.yield(.hangup)
        await pass(0.8)
        XCTAssertTrue(model.callPresented)
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
        await pass(0.8)
        XCTAssertTrue(model.callPresented)
    }
    
    func testAGoodbyeOnItsWayDoesNotEndTheCallOfSomeoneWhoResumed() async {
        await ask()
        say("ou plutôt")
        await reply()
        mic.close()
        await transcriber.finish("ou plutôt dimanche")
        await expectDropped()
        transport.yield(.hangup)
        transport.yield(.pong)
        await pass(0.8)
        XCTAssertTrue(model.callPresented)
        XCTAssertNil(model.notice)
        
        transport.yield(.hangup)
        await waitUntil { !self.model.callPresented }
    }
    
    func testAGoodbyeThatCannotEndStillHangsUp() async {
        model.hangupMaxWait = .milliseconds(200)
        await ask()
        say("ou plutôt")
        await reply()
        transport.yield(.hangup)
        await pass(0.4)
        XCTAssertTrue(model.callPresented)
        mic.audio.onAudioInterrupted?()
        await waitUntil { !self.model.callPresented }
    }
    
    // MARK: - Couper l'agent
    
    /// L'agent joue un son d'une seconde et demie, que le micro entend un peu.
    private func greet(echo: Double = 0.1) async {
        await ready(intro: true)
        await reply("Bonjour, je t'écoute.")
        XCTAssertTrue(model.introInProgress)
        mic.audio.agentPlays((0..<38).map { (Double($0) * 0.04, 0.1) }, from: mic.time.value)
        mic.speak(1.5, level: 0.1 * echo)
        model.handlePlaybackFinished()
        await waitUntil { self.model.acceptsSpeech }
    }
    
    func testWithoutAGreetingTheFirstAnswerIsMeasured() async {
        await ready()
        await answer(turn: 1)
        mic.speak(1, level: 0.01)
        model.handlePlaybackFinished()
        await answer(turn: 2)
        mic.speak(0.6, level: 0.05)
        await waitUntil { !self.model.assistantSpeaking }
    }
    
    /// Une réponse joue déjà depuis une demi-seconde.
    private func answer(turn: Int, lasting seconds: Double = 3) async {
        let pings = transport.sent.filter { $0 == .ping }.count
        await model.sendUtterance(text: "Question \(turn)", audioFallback: Data())
        if transport.sent.filter({ $0 == .ping }).count > pings {
            transport.yield(.pong)
        }
        await reply("Réponse \(turn)", turn: turn)
        XCTAssertTrue(model.assistantAudible)
        mic.audio.agentPlays((0..<Int(seconds / 0.04)).map { (Double($0) * 0.04, 0.1) }, from: mic.time.value)
        mic.speak(0.5, level: 0)
        await pass(0.05)
    }
    
    func testTheFirstAnswerCanBeCutOnceTheGreetingWasMeasured() async {
        await greet()
        await answer(turn: 2)
        XCTAssertTrue(model.bargeInArmed)
        mic.speak(0.6, level: 0.05)
        await waitUntil { !self.model.assistantSpeaking }
        XCTAssertEqual(sent.last, .interrupt(playedMs: 1))
        XCTAssertTrue(transport.sent.contains {
            if case .crossTalk(let talk, reply: 2) = $0 {
                talk.event == .cut
            } else {
                false
            }
        })
    }
    
    func testWithoutAMeasureTheFirstTwoRepliesAreProtected() async {
        await ready()
        for turn in 1...3 {
            // Trop court pour une mesure.
            await answer(turn: turn, lasting: 0.6)
            mic.speak(0.6)
            await pass(0.05)
            XCTAssertEqual(model.assistantSpeaking, turn < 3, "reply \(turn)")
            mic.close()
            await transcriber.finish(nil)
            await pass(0.05)
            model.handlePlaybackFinished()
        }
    }
    
    func testTheMeasureSurvivesALostConnectionOnTheSameRoute() async {
        for (route, cuts) in [(AudioRoute.speaker, true), (.bluetooth, false)] {
            await call(.soundOnly)
            await greet()
            transport.finish()
            await waitUntil { self.model.reconnecting }
            await connected(2)
            await ready()
            mic = FakeMic(engines[1], time: mic.time)
            mic.audio.setRoute(route)
            // Trop court pour une mesure : seule celle d'avant la coupure peut servir.
            await answer(turn: 1, lasting: 0.6)
            mic.speak(0.6, level: 0.05)
            await pass(0.1)
            XCTAssertEqual(model.assistantSpeaking, !cuts, "\(route)")
        }
    }
    
    func testANewCallMeasuresAgain() async {
        await greet()
        model.endCall()
        await waitUntil { !self.model.callPresented }
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await connected(2)
        await ready()
        mic = FakeMic(engines[1], time: mic.time)
        // Trop court pour une mesure : celle de l'appel d'avant ne sert pas.
        await answer(turn: 1, lasting: 0.6)
        mic.speak(0.6, level: 0.2)
        await pass(0.1)
        XCTAssertTrue(model.assistantSpeaking)
    }
    
    func testHeadphonesUnpluggedDuringAProtectedReplyStopTheCutting() async {
        await ready()
        mic.audio.setRoute(.headphones)
        await answer(turn: 1)
        XCTAssertTrue(model.bargeInArmed)
        mic.audio.setRoute(.speaker)
        mic.speak(0.6, level: 0.2)
        await pass(0.1)
        XCTAssertTrue(model.assistantSpeaking, "no measure of the loudspeaker, and the first reply")
        XCTAssertFalse(model.bargeInArmed)
        mic.audio.setRoute(.headphones)
        mic.speak(0.6, level: 0.2)
        await waitUntil { !self.model.assistantSpeaking }
    }
    
    func testNumbersLeaveOncePerSecondAtMost() async {
        await ready()
        let talk = CrossTalk(event: .dropped, levels: CrossLevels(mic: 0.03, speaker: 0.1, threshold: 0.04), ms: 500, route: .speaker)
        for _ in 0..<5 {
            mic.audio.onCrossTalk?(talk)
        }
        await pass(0.1)
        XCTAssertEqual(transport.sent, [.crossTalk(talk, reply: 0)])
        await pass(1)
        mic.audio.onCrossTalk?(talk)
        await waitUntil { self.transport.sent.count == 2 }
    }
    
    func testAHeldReplyIsReportedWithTheVoiceThatHoldsIt() async throws {
        await ask()
        say("ou plutôt", for: 1)
        mic.close()
        await reply()
        let talks = transport.sent.compactMap {
            if case .crossTalk(let talk, _) = $0 {
                talk
            } else {
                nil
            }
        }
        let talk = try XCTUnwrap(talks.first)
        XCTAssertEqual(talk.event, .held)
        XCTAssertEqual(talk.levels.mic, 0.1, accuracy: 0.001)
        XCTAssertEqual(talk.ms, 1000, accuracy: 200)
    }
}
