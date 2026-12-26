@testable import AgentVoiceCore
import XCTest

/// Une phrase entière, aussi longue soit-elle, et le temps qu'on lui laisse pour finir.
@MainActor
final class SentenceTests: XCTestCase {
    private var checks: FakeFetch!
    private var sent: Box<[Data]>!
    
    override func setUp() async throws {
        checks = FakeFetch()
        sent = Box([])
        judge(finished: true)
    }
    
    private func judge(finished: Bool) {
        checks.handler = { _ in (200, Data(#"{"prob":\#(finished ? 0.9 : 0.1),"finalize":\#(finished),"ms":5}"#.utf8)) }
    }
    
    private func mic(checked: Bool = true, transcriber: SpeechTranscribing? = nil) -> FakeMic {
        let time = Box(100.0)
        let audio = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false,
                               eouURL: checked ? testConfiguration.eouURL : nil, tokens: FakeTokens(), fetch: checks.fetch,
                               transcriber: transcriber, now: { time.value })
        let sent = sent!
        audio.onUtterance = { data in sent.change { $0.append(data) } }
        return FakeMic(audio, time: time)
    }
    
    /// Le silence écoulé quand la phrase part.
    private func silenceBeforeSending(_ mic: FakeMic, atMost limit: Double = 5) async -> Double {
        var silence = 0.0
        while sent.value.isEmpty, silence < limit {
            await mic.pause(0.01, checks: checks)
            silence += Double(FakeMic.buffer) / 16000
        }
        return silence
    }
    
    // MARK: - Longueur
    
    func testAMonologueWithPausesIsOneSentence() async {
        let mic = mic()
        for (speech, pause) in [(4.0, 0.3), (5, 0.5), (8, 1.0), (8, 1.3), (10, 1.8), (10, 1.8), (15, 0)] {
            mic.speak(speech)
            await mic.pause(pause, checks: checks)
        }
        XCTAssertEqual(sent.value.count, 0, "cut in the middle")
        XCTAssertGreaterThan(checks.requests.count, 4, "every pause was judged finished")
        await mic.pause(3, checks: checks)
        XCTAssertEqual(sent.value.count, 1)
    }
    
    func testTheEndOfTheSentenceIsJudgedOnWhatWasJustSaid() async throws {
        judge(finished: false)
        let mic = mic()
        for second in 0..<45 {
            mic.speak(1, level: 0.05 + Double(second) / 1000)
        }
        await mic.pause(0.5, checks: checks)
        let body = try XCTUnwrap(checks.requests.first?.httpBody)
        // Le jugement part au cinquième tampon de silence.
        let heard = mic.heard.dropLast(FakeMic.buffer * (FakeMic.buffers(in: 0.5) - 5)).suffix(8 * 16000)
        XCTAssertEqual(body, Array(heard).withUnsafeBytes { Data($0) })
    }
    
    func testTheFallbackSoundIsTheLastThirtySeconds() throws {
        let mic = mic(checked: false)
        for second in 0..<45 {
            mic.speak(1, level: 0.05 + Double(second) / 1000)
        }
        while sent.value.isEmpty {
            mic.hear(0)
        }
        let sound = try XCTUnwrap(sent.value.first)
        XCTAssertEqual(sound, WavEncoder.wav(fromInt16: Array(mic.heard.suffix(30 * 16000))))
        XCTAssertLessThan(sound.count, 1024 * 1024)
    }
    
    func testASentenceLeavesAfterEightMinutes() {
        let mic = mic(checked: false)
        for _ in 0..<(8 * 60 - 1) {
            mic.hear(0.1, samples: 16000)
        }
        XCTAssertEqual(sent.value.count, 0)
        mic.hear(0.1, samples: 16000)
        XCTAssertEqual(sent.value.count, 1)
    }
    
    func testPausesCountInTheLengthOfASentence() async {
        judge(finished: false)
        let mic = mic()
        for _ in 0..<4 {
            for _ in 0..<118 {
                mic.hear(0.1, samples: 16000)
            }
            await mic.pause(2, checks: checks)
        }
        XCTAssertEqual(sent.value.count, 1, "8 minutes, pauses included")
    }
    
    func testTheServerHearsEveryTenSecondsThatThePersonSpeaks() async {
        judge(finished: false)
        let mic = mic()
        let reports = Box<[(on: Bool, at: Double)]>([])
        let time = mic.time
        let start = time.value
        mic.audio.onUserSpeaking = { on in reports.change { $0.append((on, time.value - start)) } }
        mic.speak(18)
        await mic.pause(3, checks: checks)
        mic.speak(14)
        XCTAssertEqual(reports.value.map(\.on), [true, true, true, true])
        for (report, expected) in zip(reports.value, [0.1, 10.1, 20.1, 30.1]) {
            XCTAssertEqual(report.at, expected, accuracy: 0.4)
        }
        await mic.pause(4.2, checks: checks)
        XCTAssertEqual(reports.value.last?.on, false)
        let count = reports.value.count
        await mic.pause(12, checks: checks)
        XCTAssertEqual(reports.value.count, count, "nothing more once the sentence is over")
    }
    
    // MARK: - Patience
    
    func testAShortQuestionStillLeavesAtOnce() async {
        let mic = mic()
        mic.speak(2)
        let silence = await silenceBeforeSending(mic)
        XCTAssertLessThan(silence, 0.65)
    }
    
    func testAfterALongExplanationAPauseIsOnlyAPause() async {
        let mic = mic()
        mic.speak(40)
        let silence = await silenceBeforeSending(mic)
        XCTAssertEqual(silence, 2.0, accuracy: 0.15)
    }
    
    func testResumingInTimeContinuesTheSentence() async {
        let mic = mic()
        mic.speak(30)
        await mic.pause(1.7, checks: checks)
        XCTAssertEqual(checks.requests.count, 1, "judged finished once, then only waited for")
        mic.speak(1)
        await mic.pause(1.7, checks: checks)
        XCTAssertEqual(sent.value.count, 0, "the verdict of the first pause does not hold for the second")
        await mic.pause(0.5, checks: checks)
        XCTAssertEqual(sent.value.count, 1)
    }
    
    func testTheCeilingsStay() async {
        judge(finished: false)
        let unfinished = mic()
        unfinished.speak(40)
        let healthy = await silenceBeforeSending(unfinished)
        XCTAssertEqual(healthy, 4.0, accuracy: 0.1)
        
        sent.value = []
        checks.handler = { _ in (503, Data()) }
        let degraded = mic()
        degraded.speak(40)
        let broken = await silenceBeforeSending(degraded)
        XCTAssertEqual(broken, 1.5, accuracy: 0.1)
    }
    
    // MARK: - Transcription
    
    func testATranscriptionBusyWithTheLastSentenceIsAskedAgain() {
        let transcriber = FakeTranscriber(refusals: 3)
        let mic = mic(checked: false, transcriber: transcriber)
        mic.speak(1)
        XCTAssertEqual(transcriber.begins, 4)
        
        let busy = FakeTranscriber(refusals: .max)
        let other = self.mic(checked: false, transcriber: busy)
        other.speak(3)
        XCTAssertEqual(busy.begins, 8, "not once the beginning of the voice is gone")
    }
    
    func testAVoiceTooShortIsThrownAway() {
        let mic = mic(checked: false)
        mic.speak(0.2)
        XCTAssertTrue(mic.audio.voice.hasTheFloor)
        mic.close()
        XCTAssertFalse(mic.audio.voice.hasTheFloor)
        XCTAssertEqual(sent.value.count, 0)
    }
    
    // MARK: - Texte attendu
    
    func testAClosedSentenceKeepsTheFloorUntilItsTextIsTaken() {
        let mic = mic(checked: false)
        mic.speak(1)
        mic.close()
        XCTAssertEqual(mic.audio.voice.speech, 0)
        XCTAssertTrue(mic.audio.voice.hasTheFloor)
        XCTAssertEqual(mic.audio.takeClosedSentence().speech, 1, accuracy: 0.15)
        XCTAssertFalse(mic.audio.voice.hasTheFloor)
    }
    
    func testSentencesLeaveInTheOrderTheyWereSaid() async {
        let transcriber = FakeTranscriber()
        let mic = mic(checked: false, transcriber: transcriber)
        let order = Box<[String]>([])
        mic.audio.onUtteranceText = { text, _ in order.change { $0.append(text ?? "-") } }
        mic.audio.onUtterance = { _ in order.change { $0.append("sound") } }
        mic.speak(1)
        mic.close()
        // La transcription est encore prise par la première : celle-ci part en son, après elle.
        mic.speak(1)
        mic.close()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(order.value, [])
        await transcriber.finish("La première")
        await waitUntil { order.value.count == 2 }
        XCTAssertEqual(order.value, ["La première", "sound"])
    }
    
    // MARK: - Micro coupé
    
    func testMutingInTheMiddleOfALongSentenceSendsIt() {
        let long = mic(checked: false)
        long.speak(5.5)
        long.audio.setMuted(true)
        long.hear(0.1)
        XCTAssertEqual(sent.value.count, 1)
        long.speak(3)
        XCTAssertEqual(sent.value.count, 1, "nothing more once muted")
        
        sent.value = []
        let short = mic(checked: false)
        short.speak(4)
        short.audio.setMuted(true)
        short.hear(0.1)
        XCTAssertEqual(sent.value.count, 0, "someone nearby: thrown away")
        XCTAssertFalse(short.audio.voice.hasTheFloor)
    }
}
