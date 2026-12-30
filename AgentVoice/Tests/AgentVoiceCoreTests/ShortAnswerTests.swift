@testable import AgentVoiceCore
import XCTest

/// Un « oui » part, une toux ou l'écho de l'accueil non. Tout passe par le vrai moteur, avec un micro de synthèse.
@MainActor
final class ShortAnswerTests: XCTestCase {
    private var transport: FakeTransport!
    private var transcriber: FakeTranscriber!
    private var engine: VoiceAudio!
    private var model: CallModel!
    private var mic: FakeMic!
    
    override func setUp() async throws {
        transport = FakeTransport()
        transcriber = FakeTranscriber()
        let time = Box(100.0)
        model = CallModel(configuration: testConfiguration, tokens: FakeTokens(), fetch: FakeFetch().fetch, transport: transport,
                          audio: .stopped { [unowned self] in
                              engine = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false, endOfTurn: nil,
                                                  transcriber: transcriber, now: { time.value })
                              engine.setRoute(.speaker)
                              return engine
                          })
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await waitUntil(.seconds(5)) { self.transport.requests.count == 1 }
        transport.yield(.connected)
        await waitUntil { self.model.connection == .connected }
        mic = FakeMic(engine, time: time)
    }
    
    // MARK: - En pleine conversation
    
    func testAShortWordIsSent() async {
        await ready()
        mic.speak(0.26)
        mic.close()
        XCTAssertEqual(sent, [], "its words decide")
        await transcriber.finish("Oui")
        await expectSent("Oui")
    }
    
    func testAShortNoiseIsThrownAway() async {
        await ready()
        mic.speak(0.26)
        mic.close()
        await transcriber.finish(nil)
        await expectNothingSentBefore("Demain matin")
    }
    
    func testAShortSoundThatCouldNotBeTranscribedIsThrownAway() async {
        await ready()
        mic.speak(0.26)
        mic.close()
        await transcriber.end(.failed)
        await expectNothingSentBefore("Demain matin")
    }
    
    // MARK: - Juste après l'accueil
    
    func testAnAnswerRightAfterTheGreetingIsSent() async {
        await greet(echo: 0.03)
        XCTAssertFalse(model.acceptsSpeech)
        model.handlePlaybackFinished()
        XCTAssertTrue(model.acceptsSpeech)
        mic.speak(0.1, level: 0)
        mic.speak(0.26)
        mic.close()
        await transcriber.finish("Oui")
        await expectSent("Oui")
    }
    
    func testAnAnswerThatStartsOverTheGreetingIsSent() async {
        await greet(echo: 0.03)
        mic.speak(0.3)
        model.handlePlaybackFinished()
        mic.speak(0.2)
        mic.close()
        await transcriber.finish("Oui, demain")
        await expectSent("Oui, demain")
    }
    
    func testTheEchoOfTheGreetingIsNotAnAnswer() async {
        for echo in [0.03, 0.12] {
            try? await setUp()
            await greet(echo: echo)
            model.handlePlaybackFinished()
            // La pièce résonne encore.
            mic.speak(0.2, level: echo)
            mic.close()
            await expectNothingSentBefore("Demain matin")
        }
    }
    
    func testASentenceClosedDuringTheGreetingIsNotAnAnswer() async {
        await ready(intro: true)
        mic.speak(0.6)
        await startGreeting()
        mic.close()
        await play(echo: 0.03)
        model.handlePlaybackFinished()
        await transcriber.finish("Allô")
        await expectNothingSentBefore("Demain matin")
    }
    
    func testAGreetingTooShortToMeasureItsEchoLeavesTheRoomTimeToSettle() async {
        await ready(intro: true)
        await startGreeting()
        await play(echo: 0.03, for: 0.5)
        model.handlePlaybackFinished()
        XCTAssertFalse(model.acceptsSpeech)
        await waitUntil { self.model.acceptsSpeech }
    }
    
    // MARK: - Helpers
    
    private func ready(intro: Bool = false) async {
        transport.yield(.ready(chatID: "1", intro: intro))
        await waitUntil { self.model.sessionReady }
    }
    
    private func startGreeting() async {
        transport.yield(.replyStart(text: "Salut, je t'écoute.", audio: .pcm, turn: 1))
        await waitUntil { self.model.assistantSpeaking }
    }
    
    /// Le haut-parleur joue l'accueil, et le micro en entend l'écho.
    private func play(echo: Double, for seconds: Double = 2) async {
        for _ in 0..<FakeMic.buffers(in: seconds) {
            engine.agentPlays([(0, 0.2)], from: mic.time.value)
            mic.hear(echo)
        }
    }
    
    private func greet(echo: Double) async {
        await ready(intro: true)
        await startGreeting()
        await play(echo: echo)
    }
    
    /// Les phrases parties au serveur.
    private var sent: [ClientFrame] {
        transport.sent.filter {
            switch $0 {
            case .utterance, .audio: true
            default: false
            }
        }
    }
    
    private func expectSent(_ text: String, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { !self.sent.isEmpty }
        XCTAssertEqual(sent, [.utterance(text)], file: file, line: line)
    }
    
    /// La phrase suivante part seule : rien n'était en route avant elle.
    private func expectNothingSentBefore(_ next: String, file: StaticString = #filePath, line: UInt = #line) async {
        mic.speak(0.6)
        mic.close()
        await transcriber.finish(next, file: file, line: line)
        await expectSent(next, file: file, line: line)
    }
}
