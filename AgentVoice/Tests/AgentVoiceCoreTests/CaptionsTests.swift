@testable import AgentVoiceCore
import XCTest

final class PlaybackClockTests: XCTestCase {
    func testNothingIsHeardBeforeASoundPlays() {
        XCTAssertEqual(PlaybackClock().heard(at: 100), 0)
    }
    
    func testBetweenTwoBuffersTimeGoesOnButNeverPastTheOneThatPlays() {
        var clock = PlaybackClock()
        clock.schedule(500, at: 10)
        clock.schedule(300, at: 10.5)
        XCTAssertEqual(clock.heard(at: 9.9), 0)
        XCTAssertEqual(clock.heard(at: 10.2), 200, accuracy: 0.01)
        XCTAssertEqual(clock.heard(at: 10.7), 500, accuracy: 0.01, "the system has not said the first one is over")
        clock.firstEnded(at: 10.7)
        XCTAssertEqual(clock.heard(at: 10.8), 600, accuracy: 0.01)
        clock.firstEnded(at: 11)
        XCTAssertEqual(clock.heard(at: 20), 800, accuracy: 0.01, "nothing left to play")
    }
    
    func testASilenceInTheMiddleOfTheAnswerDoesNotCount() {
        var clock = PlaybackClock()
        clock.schedule(500, at: 10)
        clock.firstEnded(at: 10.5)
        XCTAssertEqual(clock.heard(at: 15), 500, accuracy: 0.01)
        clock.schedule(500, at: 15)
        XCTAssertEqual(clock.heard(at: 15.1), 600, accuracy: 0.01)
    }
    
    func testASoundThatCannotPlayDoesNotDelayTheText() {
        var clock = PlaybackClock()
        clock.skip(800)
        clock.schedule(500, at: 10)
        XCTAssertEqual(clock.heard(at: 10.1), 900, accuracy: 0.01)
    }
    
    func testTheEndOfAnAnswerIsNotTheEndOfTheNextOne() {
        let audio = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false, streamASR: false, endOfTurn: nil)
        audio.endOfStream()
        XCTAssertTrue(audio.takePlaybackFinished())
        XCTAssertFalse(audio.takePlaybackFinished())
        audio.endOfStream()
        audio.beginPlayback()
        XCTAssertFalse(audio.takePlaybackFinished(), "another answer has begun")
        audio.endOfStream()
        audio.expectMoreSound()
        XCTAssertFalse(audio.takePlaybackFinished(), "another answer comes behind")
    }
}

/// Le texte de l'agent suit son haut-parleur. L'heure de lecture est donnée par le test.
@MainActor
final class CaptionsTests: XCTestCase {
    private let transport = FakeTransport()
    private var model: CallModel!
    
    override func setUp() async throws {
        model = CallModel(configuration: testConfiguration, tokens: FakeTokens(), fetch: FakeFetch().fetch, transport: transport, audio: .silent)
        model.startCall(roomID: "!room:example.com", agentName: "Atlas")
        await connected()
    }
    
    private func connected(_ time: Int = 1) async {
        await waitUntil(.seconds(5)) { self.transport.requests.count == time }
        transport.yield(.connected)
        transport.yield(.ready(chatID: "\(time)", intro: false))
        await waitUntil { self.model.sessionReady }
    }
    
    /// Une réponse, un mot toutes les 100 ms de son.
    private func reply(_ text: String, turn: Int, after tool: String? = nil) async {
        transport.yield(.replyStart(text: text, audio: .pcm, turn: turn))
        await say(text, turn: turn, after: tool)
        await waitUntil { self.model.assistantSpeaking }
    }
    
    private func say(_ text: String, turn: Int, from start: Int = 0, after tool: String? = nil) async {
        let words = text.split(separator: " ").enumerated().map { i, word in
            CaptionPiece(at: Double(start + i * 100), text: (i > 0 || (start > 0 && tool == nil) ? " " : "") + word, after: tool)
        }
        transport.yield(.captions(words, turn: turn))
        transport.yield(.audio(Data(count: words.count * 4800)))
        await settle()
    }
    
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(60))
    }
    
    private var bubbles: [String] {
        model.messages.map { $0.role == .tool ? "[\($0.toolID)]" : $0.text }
    }
    
    func testEachWordIsShownWhenItIsHeard() async {
        await reply("Il fait très beau", turn: 1)
        XCTAssertEqual(bubbles, [], "received, not heard")
        model.showCaptions(heard: 1)
        XCTAssertEqual(bubbles, ["Il"])
        model.showCaptions(heard: 250)
        XCTAssertEqual(bubbles, ["Il fait très"])
        model.handlePlaybackFinished()
        XCTAssertEqual(bubbles, ["Il fait très beau"])
    }
    
    func testTheSentenceBeforeAToolStaysAboveIt() async {
        await reply("Je regarde", turn: 1)
        transport.yield(.tool(id: "t1", name: "WebSearch", phase: "start", summary: nil, durationMs: nil))
        await settle()
        XCTAssertEqual(bubbles, ["[t1]"], "a tool shows at once")
        model.showCaptions(heard: 150)
        XCTAssertEqual(bubbles, ["Je regarde", "[t1]"])
        await say("Il fait beau", turn: 1, from: 200, after: "t1")
        transport.yield(.tool(id: "t2", name: "WebSearch", phase: "start", summary: nil, durationMs: nil))
        await settle()
        model.showCaptions(heard: 500)
        XCTAssertEqual(bubbles, ["Je regarde", "[t1]", "Il fait beau", "[t2]"])
    }
    
    func testWhatThePersonIsSayingStaysAtTheBottom() async {
        await reply("Un deux trois", turn: 1)
        transport.yield(.transcriptPartial(text: "Attends une"))
        await settle()
        model.showCaptions(heard: 150)
        XCTAssertEqual(bubbles, ["Un deux", "Attends"])
    }
    
    func testANewSentenceLeavesOnlyWhatWasHeard() async {
        await reply("Un deux trois", turn: 1)
        model.showCaptions(heard: 150)
        await model.sendUtterance(text: "Stop", audioFallback: Data())
        await say("quatre", turn: 1, from: 300)
        model.showCaptions(heard: 5000)
        model.handlePlaybackFinished()
        XCTAssertEqual(bubbles, ["Un deux", "Stop"])
    }
    
    func testAnAnnouncementBehindAnAnswerWaitsForItsOwnSound() async {
        await reply("Un deux trois", turn: 1)
        transport.yield(.replyEnd(text: "Un deux trois", turn: 1))
        await reply("Rapport prêt", turn: 2)
        model.showCaptions(heard: 299)
        XCTAssertEqual(bubbles, ["Un deux trois"])
        model.showCaptions(heard: 301)
        XCTAssertEqual(bubbles, ["Un deux trois", "Rapport"])
    }
    
    func testAnAnswerThatStopsHalfwayDoesNotHoldTheNextOne() async {
        await reply("Un deux trois", turn: 1)
        model.showCaptions(heard: 1)
        transport.yield(.replyInterrupted(turn: 1))
        await waitUntil { !self.model.assistantSpeaking }
        await reply("Désolé, au revoir", turn: 2)
        model.showCaptions(heard: 1)
        XCTAssertEqual(bubbles, ["Un deux trois", "Désolé,"])
    }
    
    func testAnAnswerThatGoesOnByItselfIsBelowTheToolsBeforeIt() async {
        await reply("Je regarde", turn: 1)
        transport.yield(.tool(id: "t1", name: "WebSearch", phase: "start", summary: nil, durationMs: nil))
        await settle()
        model.showCaptions(heard: 1)
        transport.yield(.replyInterrupted(turn: 1))
        await waitUntil { !self.model.assistantSpeaking }
        await reply("Il fait beau", turn: 2)
        model.showCaptions(heard: 250)
        XCTAssertEqual(bubbles, ["Je regarde", "[t1]", "Il fait beau"])
    }
    
    func testATextWhoseVoiceFailedIsRead() async {
        await reply("Un deux", turn: 1)
        transport.yield(.error(code: "tts_failed", turn: nil))
        await waitUntil { !self.model.assistantSpeaking }
        model.handlePlaybackFinished()
        XCTAssertEqual(bubbles, ["Un deux"])
        // L'agent écrivait encore.
        transport.yield(.captions([.init(at: 200, text: " trois")], turn: 1))
        await waitUntil { self.bubbles == ["Un deux trois"] }
    }
    
    func testAResumedCallDoesNotContinueAnOldBubble() async {
        await reply("Un deux", turn: 1)
        model.showCaptions(heard: 1)
        transport.finish()
        await waitUntil { self.model.reconnecting }
        await connected(2)
        await reply("Trois", turn: 1)
        model.showCaptions(heard: 1)
        XCTAssertEqual(bubbles, ["Un", "Trois"])
    }
}
