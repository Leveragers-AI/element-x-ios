@testable import AgentVoiceCore
import AVFoundation
import XCTest

/// Une voix d'agent de synthèse et ce qu'un micro en entend.
private struct FakeAgent {
    static let hop = 0.04
    static let loudest = 0.2
    
    /// Des syllabes et des pauses de phrase, toujours les mêmes pour une graine.
    let levels: [Double]
    private var noise: Noise
    
    init(seconds: Double, seed: UInt64 = 1, before: [Double] = [], after: [Double] = []) {
        var noise = Noise(state: seed)
        let count = Int(seconds / Self.hop)
        var levels: [Double] = []
        while levels.count < count {
            for _ in 0..<Int(noise.between(6, 14)) {
                let peak = noise.between(0.08, Self.loudest)
                let length = Int(noise.between(3, 7))
                for i in 0..<length {
                    levels.append(peak * sin(.pi * (Double(i) + 0.5) / Double(length)))
                }
            }
            levels.append(contentsOf: [Double](repeating: 0, count: Int(noise.between(4, 15))))
        }
        self.levels = before + levels.prefix(count) + after
        self.noise = noise
    }
    
    /// Ce que le micro entend du haut-parleur, tampon par tampon : en retard, et avec un rapport qui varie de ±2 dB.
    mutating func echo(_ ratio: Double, buffer: Double, late: Double = 0.08) -> [Double] {
        stride(from: buffer, through: Double(levels.count) * Self.hop + 0.5, by: buffer).map { end in
            guard end > late else { return 0 }
            let first = max(0, Int((end - buffer - late) / Self.hop)), last = Int((end - late) / Self.hop)
            let played = levels.dropFirst(first).prefix(last - first + 1)
            let energy = played.reduce(0) { $0 + $1 * $1 } / Double(max(played.count, 1))
            return energy.squareRoot() * ratio * pow(10, noise.between(-2, 2) / 20)
        }
    }
    
    private struct Noise {
        var state: UInt64
        mutating func between(_ low: Double, _ high: Double) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return low + Double(state >> 40) / Double(1 << 24) * (high - low)
        }
    }
}

final class AgentCutTests: XCTestCase {
    private func cut(on route: AudioRoute = .speaker) -> AgentCut {
        var cut = AgentCut(unmeasured: 0.06)
        cut.route = route
        return cut
    }
    
    /// Fait jouer l'agent ; rend la première fois où le micro reste au-dessus du seuil assez longtemps pour couper, une
    /// fois l'écho mesuré.
    @discardableResult
    private func play(_ levels: [Double], heard: [Double], buffer: Double, from start: Double, on cut: inout AgentCut) -> Double? {
        cut.agentStops()
        for (i, level) in levels.enumerated() {
            cut.agentPlays(level, at: start + Double(i) * FakeAgent.hop)
        }
        var loud = 0.0
        var first: Double?
        for (i, mic) in heard.enumerated() {
            let now = start + Double(i + 1) * buffer
            loud = mic >= cut.hears(mic, for: buffer, at: now).threshold ? loud + buffer : 0
            if first == nil, cut.isKnown, loud >= VoiceAudio.Config.call.bargeInOnset {
                first = now - start
            }
        }
        return first
    }
    
    private func greet(_ ratio: Double, buffer: Double = 0.085, seconds: Double = 3, seed: UInt64 = 7, on cut: inout AgentCut,
                       voice: (Double) -> Double = { _ in 0 }) {
        var greeting = FakeAgent(seconds: seconds, seed: seed)
        let heard = greeting.echo(ratio, buffer: buffer).enumerated().map { hypot($1, voice(Double($0) * buffer)) }
        play(greeting.levels, heard: heard, buffer: buffer, from: 0, on: &cut)
        cut.agentStops()
    }
    
    /// Le seuil pendant que l'agent parle au plus fort.
    private func threshold(of cut: inout AgentCut) -> Double {
        cut.agentPlays(FakeAgent.loudest, at: 1000)
        defer { cut.agentStops() }
        return cut.hears(0, for: 0, at: 1000.1).threshold
    }
    
    func testAnEchoNeverPassesForAVoiceWhateverTheVolume() {
        for ratio in [0.1, 0.3, 0.5, 0.8] {
            for buffer in [0.043, 0.085, 0.1] {
                for seed: UInt64 in 1...4 {
                    var cut = cut()
                    greet(ratio, buffer: buffer, seed: seed + 20, on: &cut)
                    XCTAssertTrue(cut.isKnown)
                    var answer = FakeAgent(seconds: 30, seed: seed)
                    let at = play(answer.levels, heard: answer.echo(ratio, buffer: buffer), buffer: buffer, from: 100, on: &cut)
                    XCTAssertNil(at, "ratio \(ratio), buffer \(buffer), seed \(seed)")
                }
            }
        }
    }
    
    func testAVoiceAboveTheEchoCutsAtAnyVolume() throws {
        for (ratio, voice) in [(0.05, 0.07), (0.1, 0.07), (0.3, 0.15), (0.8, 0.4)] {
            var cut = cut()
            greet(ratio, on: &cut)
            var answer = FakeAgent(seconds: 10)
            let heard = answer.echo(ratio, buffer: 0.085).map { hypot($0, voice) }
            let at = try XCTUnwrap(play(answer.levels, heard: heard, buffer: 0.085, from: 100, on: &cut), "ratio \(ratio)")
            XCTAssertLessThan(at, 1, "ratio \(ratio)")
        }
    }
    
    /// Un accueil d'une seconde et demie, et un mot de 0,6 s dessus : la voix couvre plus de la moitié de ce que le
    /// micro en entend.
    func testAWordOverAShortGreetingDoesNotProtectTheAgent() {
        for ratio in [0.1, 0.5] {
            for voice in [0.12, 0.16, 0.2] {
                for seed: UInt64 in 1...6 {
                    let what = "ratio \(ratio), voice \(voice), seed \(seed)"
                    var alone = cut(), disturbed = cut()
                    greet(ratio, seconds: 1.6, seed: seed, on: &alone)
                    greet(ratio, seconds: 1.6, seed: seed, on: &disturbed) { (0.5..<1.1).contains($0) ? voice : 0 }
                    
                    // Une voix aussi forte que l'agent le coupe dès la première réponse.
                    var first = FakeAgent(seconds: 10, seed: seed + 30)
                    var interrupted = disturbed
                    let loud = first.echo(ratio, buffer: 0.085).map { hypot($0, FakeAgent.loudest) }
                    XCTAssertLessThan(play(first.levels, heard: loud, buffer: 0.085, from: 100, on: &interrupted) ?? 99, 1.5, what)
                    
                    // Et une réponse que personne n'interrompt guérit la mesure, sans que l'écho seul y suffise jamais.
                    var next = FakeAgent(seconds: 5, seed: seed + 60)
                    let echo = next.echo(ratio, buffer: 0.085)
                    XCTAssertNil(play(next.levels, heard: echo, buffer: 0.085, from: 200, on: &alone), what)
                    XCTAssertNil(play(next.levels, heard: echo, buffer: 0.085, from: 200, on: &disturbed), what)
                    alone.agentStops()
                    disturbed.agentStops()
                    XCTAssertEqual(threshold(of: &disturbed) / threshold(of: &alone), 1, accuracy: 0.15, what)
                    var last = FakeAgent(seconds: 30, seed: seed + 90)
                    XCTAssertNil(play(last.levels, heard: last.echo(ratio, buffer: 0.085), buffer: 0.085, from: 300, on: &disturbed), what)
                }
            }
        }
    }
    
    func testAVoiceAsLoudAsTheAgentAlwaysCuts() {
        for ratio in [0.1, 0.3, 0.5, 0.8, 0.95] {
            var cut = cut()
            greet(ratio, on: &cut)
            var answer = FakeAgent(seconds: 10)
            let heard = answer.echo(ratio, buffer: 0.085).map { hypot($0, FakeAgent.loudest * 1.05) }
            XCTAssertLessThan(play(answer.levels, heard: heard, buffer: 0.085, from: 100, on: &cut) ?? 99, 1, "ratio \(ratio)")
        }
    }
    
    /// Une annulation d'écho instable a de bons moments : les retenir ferait passer les mauvais pour une voix.
    func testTheMeasureDoesNotDriftWithTheCall() {
        var cut = cut()
        greet(0.5, seconds: 20, on: &cut)
        let before = threshold(of: &cut)
        for seed: UInt64 in 1...30 {
            var answer = FakeAgent(seconds: 2, seed: seed)
            play(answer.levels, heard: answer.echo(0.5, buffer: 0.085), buffer: 0.085, from: Double(seed) * 100, on: &cut)
        }
        cut.agentStops()
        XCTAssertEqual(threshold(of: &cut) / before, 1, accuracy: 0.15)
    }
    
    func testTheMeasureFollowsTheVolume() {
        for (before, after) in [(0.15, 0.3), (0.3, 0.15)] {
            for draw: UInt64 in 1...4 {
                let what = "from \(before) to \(after), draw \(draw)"
                var changed = cut(), always = cut()
                func answer(_ ratio: Double, _ index: UInt64, seconds: Double = 5, on cut: inout AgentCut) -> Double? {
                    var agent = FakeAgent(seconds: seconds, seed: draw * 1000 + index)
                    let heard = agent.echo(ratio, buffer: 0.085)
                    return play(agent.levels, heard: heard, buffer: 0.085, from: Double(index) * 100, on: &cut)
                }
                for index: UInt64 in 1...10 {
                    _ = answer(before, index, on: &changed)
                }
                for index: UInt64 in 11...20 {
                    _ = answer(after, index, on: &changed)
                    _ = answer(after, index, on: &always)
                }
                XCTAssertNil(answer(after, 21, seconds: 30, on: &changed), what)
                XCTAssertEqual(threshold(of: &changed) / threshold(of: &always), 1, accuracy: 0.1, what)
            }
        }
    }
    
    func testAGreetingHeardLouderThanItIsPlayedMeasuresNothing() {
        var overtalked = cut()
        greet(0.1, on: &overtalked) { _ in 0.5 }
        XCTAssertFalse(overtalked.isKnown, "someone talked over all of it")
        greet(0.1, on: &overtalked)
        XCTAssertTrue(overtalked.isKnown, "the next answer is enough")
        
        // L'écho n'est pas annulé du tout : couper dès la première réponse serait se couper soi-même.
        var loud = cut()
        greet(1.5, on: &loud)
        XCTAssertFalse(loud.isKnown)
        loud.agentPlays(0.2, at: 50)
        XCTAssertEqual(loud.hears(0, for: 0.085, at: 50.1).threshold, 0.06)
    }
    
    func testAnOrdinaryVoiceCutsALoudAgentBetweenTwoSentences() {
        var cut = cut()
        greet(0.8, on: &cut)
        let agent = [Double](repeating: 0.2, count: 50) + [Double](repeating: 0, count: 15) + [Double](repeating: 0.2, count: 50)
        let at = play(agent, heard: [Double](repeating: 0.06, count: 50), buffer: 0.085, from: 100, on: &cut)
        XCTAssertEqual(at ?? 0, 2.5, accuracy: 0.3)
    }
    
    func testAShortGreetingIsMeasured() {
        let buffer = 0.085, silence = [Double](repeating: 0, count: 4)
        for (length, ratio) in [(1.4, 0.3), (1.6, 0.1), (1.6, 0.3), (1.6, 0.6)] {
            for seed: UInt64 in 1...6 {
                for lead in [0.0, 0.03, 0.06, 0.2] {
                    var greeting = FakeAgent(seconds: length - 0.32, seed: seed, before: silence, after: silence)
                    var cut = cut()
                    for (i, level) in greeting.levels.enumerated() {
                        cut.agentPlays(level, at: lead + Double(i) * FakeAgent.hop)
                    }
                    let echo = greeting.echo(ratio, buffer: buffer, late: 0.08 + lead)
                    for i in 0..<Int((length + lead) / buffer) {
                        _ = cut.hears(echo[i], for: buffer, at: Double(i + 1) * buffer)
                    }
                    cut.agentStops()
                    XCTAssertTrue(cut.isKnown, "length \(length), ratio \(ratio), seed \(seed), lead \(lead)")
                    var answer = FakeAgent(seconds: 30, seed: seed + 50)
                    XCTAssertNil(play(answer.levels, heard: answer.echo(ratio, buffer: buffer), buffer: buffer, from: 100, on: &cut),
                                 "length \(length), ratio \(ratio), seed \(seed), lead \(lead)")
                }
            }
        }
    }
    
    func testAPauseInsideAShortGreetingDoesNotLoseTheMeasure() {
        var cut = cut()
        let sound = [Double](repeating: 0.15, count: 10)
        let levels = [Double](repeating: 0, count: 4) + sound + [Double](repeating: 0, count: 12) + sound + [Double](repeating: 0, count: 4)
        for (i, level) in levels.enumerated() {
            cut.agentPlays(level, at: Double(i) * FakeAgent.hop)
        }
        for i in 0..<Int(1.6 / 0.085) {
            let now = Double(i + 1) * 0.085
            let hop = Int((now - 0.08) / FakeAgent.hop)
            _ = cut.hears((levels.indices.contains(hop) ? levels[hop] : 0) * 0.3, for: 0.085, at: now)
        }
        cut.agentStops()
        XCTAssertTrue(cut.isKnown)
        XCTAssertEqual(threshold(of: &cut), 0.3 * AgentCut.margin * FakeAgent.loudest, accuracy: 0.01)
    }
    
    func testAnOutputThatChangesDuringAnAnswerDoesNotLowerTheThreshold() {
        var cut = cut()
        greet(0.4, on: &cut)
        cut.agentStops()
        for i in 0..<50 {
            cut.agentPlays(0.2, at: 50 + Double(i) * FakeAgent.hop)
        }
        cut.loseTrackOfTime()
        XCTAssertGreaterThan(cut.hears(0, for: 0.085, at: 56).threshold, 0.1, "the end of the answer may still be playing")
        cut.agentPlays(0.25, at: 53)
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 57).speaker, 0.25)
        cut.agentStops()
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 58).threshold, AgentCut.floor, "the next answer starts on time")
    }
    
    func testTheThresholdFollowsWhatIsHeardNow() {
        var cut = cut()
        greet(0.4, on: &cut)
        cut.agentStops()
        cut.agentPlays(0.2, at: 50)
        cut.agentPlays(0.01, at: 50.04)
        cut.agentPlays(0.2, at: 60)
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 49.9).threshold, AgentCut.floor, "scheduled, not audible yet")
        XCTAssertGreaterThan(cut.hears(0, for: 0.085, at: 50.25).threshold, 0.1, "its echo is still in the room")
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 50.5).threshold, AgentCut.floor, "between two sentences")
    }
    
    func testHeadphonesNeedNoMeasure() {
        var cut = cut(on: .headphones)
        XCTAssertTrue(cut.isKnown)
        cut.agentPlays(0.3, at: 10)
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 10.1), CrossLevels(mic: 0, speaker: 0.3, threshold: AgentCut.floor))
    }
    
    func testBluetoothIsMeasuredLikeALoudspeaker() {
        var unmeasured = cut(on: .bluetooth)
        XCTAssertFalse(unmeasured.isKnown, "earbuds or a car: nothing says which")
        unmeasured.agentPlays(0.2, at: 50)
        XCTAssertEqual(unmeasured.hears(0, for: 0.085, at: 50.1).threshold, 0.06)
        
        var earbuds = cut(on: .bluetooth)
        greet(0.005, on: &earbuds)
        XCTAssertTrue(earbuds.isKnown)
        earbuds.agentPlays(0.2, at: 50)
        XCTAssertEqual(earbuds.hears(0, for: 0.085, at: 50.1).threshold, AgentCut.floor)
        
        var car = cut(on: .bluetooth)
        greet(0.6, on: &car)
        car.agentPlays(0.2, at: 50)
        XCTAssertGreaterThan(car.hears(0, for: 0.085, at: 50.1).threshold, 0.12)
    }
    
    func testWithoutAMeasureTheRuleIsTheFixedOne() {
        var never = cut()
        XCTAssertFalse(never.isKnown)
        never.agentPlays(0.3, at: 10)
        XCTAssertEqual(never.hears(0, for: 0.085, at: 10.1).threshold, 0.06)
        
        var short = cut()
        greet(0.3, seconds: 0.4, on: &short)
        XCTAssertFalse(short.isKnown, "too little sound")
        
        var silent = cut()
        play([Double](repeating: 0.005, count: 100), heard: [Double](repeating: 0.05, count: 47), buffer: 0.085, from: 0, on: &silent)
        silent.agentStops()
        XCTAssertFalse(silent.isKnown, "the loudspeaker played nothing")
    }
    
    func testAnAnswerMeasuresWhatTheGreetingCouldNot() {
        for ratio in [0.02, 0.3, 0.7] {
            for seed in UInt64(1)...20 {
                var cut = cut()
                for (i, level) in FakeAgent(seconds: 2).levels.enumerated() {
                    cut.agentPlays(level, at: Double(i) * FakeAgent.hop)
                }
                for i in 1...25 {
                    if i == 8 {
                        cut.loseTrackOfTime()
                    }
                    _ = cut.hears(0.01, for: 0.085, at: Double(i) * 0.085)
                }
                cut.agentStops()
                XCTAssertFalse(cut.isKnown, "the output changed during the greeting")
                
                var agent = FakeAgent(seconds: 12, seed: seed)
                XCTAssertNil(play(agent.levels, heard: agent.echo(ratio, buffer: 0.085), buffer: 0.085, from: 100, on: &cut), "ratio \(ratio), seed \(seed)")
                XCTAssertTrue(cut.isKnown, "before the answer is over")
            }
        }
    }
    
    func testAnEchoLouderThanTheAgentIsNotMeasuredDuringAnAnswerEither() {
        var cut = cut()
        var agent = FakeAgent(seconds: 12)
        play(agent.levels, heard: agent.echo(1.5, buffer: 0.085), buffer: 0.085, from: 0, on: &cut)
        XCTAssertFalse(cut.isKnown)
    }
    
    func testTheMeasureBelongsToItsRoute() {
        var cut = cut()
        greet(0.4, on: &cut)
        cut.route = .headphones
        cut.agentPlays(0.2, at: 50)
        XCTAssertEqual(cut.hears(0, for: 0.085, at: 50.1).threshold, AgentCut.floor, "plugged in during the call")
        cut.route = .speaker
        XCTAssertGreaterThan(cut.hears(0, for: 0.085, at: 50.1).threshold, 0.1, "unplugged: the greeting's measure is back")
        cut.route = .other
        XCTAssertFalse(cut.isKnown)
        
        var plugged = self.cut(on: .headphones)
        greet(0.01, on: &plugged)
        plugged.route = .speaker
        XCTAssertFalse(plugged.isKnown, "a greeting heard in headphones says nothing of the loudspeaker")
    }
    
    func testRoutes() {
        XCTAssertEqual(AudioRoute(.builtInSpeaker), .speaker)
        XCTAssertEqual(AudioRoute(.headphones), .headphones)
        XCTAssertEqual(AudioRoute(.bluetoothHFP), .bluetooth)
        XCTAssertEqual(AudioRoute(.bluetoothA2DP), .bluetooth)
        XCTAssertEqual(AudioRoute(.builtInReceiver), .other)
        XCTAssertEqual(AudioRoute(.carAudio), .other)
        XCTAssertEqual(AudioRoute(nil), .other)
    }
}

/// La même règle, dans le moteur : ce que le micro entend coupe l'agent, ou non.
@MainActor
final class CutInTheEngineTests: XCTestCase {
    private var cuts: Box<[CrossTalk]>!
    private var dropped: Box<[CrossTalk]>!
    private var bargeIns: Box<Int>!
    
    override func setUp() async throws {
        cuts = Box([]); dropped = Box([]); bargeIns = Box(0)
    }
    
    private func mic() -> FakeMic {
        let time = Box(100.0)
        let audio = VoiceAudio(config: .call, asrLocale: Locale(identifier: "fr_FR"), localASR: false,
                               eouURL: nil, tokens: FakeTokens(), now: { time.value })
        let (cuts, dropped, bargeIns) = (cuts!, dropped!, bargeIns!)
        audio.onCrossTalk = { talk in (talk.event == .cut ? cuts : dropped).change { $0.append(talk) } }
        audio.onBargeIn = { bargeIns.change { $0 += 1 } }
        return FakeMic(audio, time: time)
    }
    
    /// L'agent parle, le micro entend l'écho et, à partir de `voiceAt`, une voix.
    private func answer(_ seconds: Double, echo ratio: Double, voice: Double = 0, at voiceAt: Double = 0, seed: UInt64 = 3, in mic: FakeMic) {
        var agent = FakeAgent(seconds: seconds, seed: seed)
        let start = mic.time.value
        mic.audio.agentPlays(agent.levels.enumerated().map { (Double($0) * FakeAgent.hop, Float($1)) }, from: start)
        for level in agent.echo(ratio, buffer: Double(FakeMic.buffer) / 16000) {
            mic.hear(hypot(level, mic.time.value - start >= voiceAt ? voice : 0))
        }
    }
    
    private func greet(echo ratio: Double, in mic: FakeMic) {
        mic.audio.setRoute(.speaker)
        mic.audio.beginPlayback()
        answer(3, echo: ratio, seed: 7, in: mic)
        mic.audio.beginPlayback()
    }
    
    func testAFullVolumeEchoNeverCutsTheAgentAndAVoiceAboveItDoes() throws {
        let mic = mic()
        greet(echo: 0.7, in: mic)
        mic.audio.setAssistantSpeaking(true)
        answer(20, echo: 0.7, in: mic)
        XCTAssertEqual(bargeIns.value, 0, "its own voice")
        
        mic.audio.setAssistantSpeaking(true)
        answer(6, echo: 0.7, voice: 0.25, at: 2, in: mic)
        XCTAssertEqual(bargeIns.value, 1)
        let talk = try XCTUnwrap(cuts.value.first)
        XCTAssertGreaterThanOrEqual(talk.levels.mic, talk.levels.threshold)
        XCTAssertEqual(talk.route, .speaker)
        XCTAssertGreaterThan(talk.ms, 0)
    }
    
    func testAnOrdinaryVoiceCutsAQuietLoudspeaker() {
        let mic = mic()
        greet(echo: 0.05, in: mic)
        mic.audio.setAssistantSpeaking(true)
        answer(3, echo: 0.05, voice: 0.055, at: 1, in: mic)
        XCTAssertEqual(bargeIns.value, 1, "below the fixed threshold, well above the echo")
    }
    
    func testWithHeadphonesPluggedInAnOrdinaryVoiceCuts() {
        let mic = mic()
        greet(echo: 0.7, in: mic)
        mic.audio.setRoute(.headphones)
        mic.audio.setAssistantSpeaking(true)
        answer(3, echo: 0, voice: 0.055, at: 1, in: mic)
        XCTAssertEqual(bargeIns.value, 1)
        XCTAssertEqual(cuts.value.first?.route, .headphones)
    }
    
    func testACoughDoesNotCut() {
        let mic = mic()
        greet(echo: 0.05, in: mic)
        mic.audio.setAssistantSpeaking(true)
        mic.audio.agentPlays([(0, 0.1)], from: mic.time.value)
        mic.speak(1, level: 0)
        for _ in 0..<4 {
            mic.speak(0.16, level: 0.2)
            mic.speak(0.16, level: 0)
        }
        XCTAssertEqual(bargeIns.value, 0, "above the threshold, never for long enough")
    }
    
    func testWithoutAMeasureNothingChanges() {
        for (voice, cuts) in [(0.055, 0), (0.065, 1)] {
            let mic = mic()
            mic.audio.setRoute(.speaker)
            mic.audio.setAssistantSpeaking(true, echoSettled: true)
            mic.audio.agentPlays([(0, 0.2)], from: mic.time.value)
            mic.speak(0.5, level: 0)
            mic.speak(0.4, level: voice)
            XCTAssertEqual(bargeIns.value, cuts)
        }
    }
    
    func testTheFirstAnswerCanBeCutWhenTheOutputChangedDuringTheGreeting() {
        let mic = mic()
        mic.audio.setRoute(.speaker)
        mic.audio.beginPlayback()
        mic.audio.agentPlays((0..<48).map { (Double($0) * 0.04, 0.3) }, from: mic.time.value)
        mic.speak(0.6, level: 0.01)
        mic.audio.outputChanged()
        mic.speak(1.6, level: 0.01)
        mic.audio.beginPlayback()
        XCTAssertFalse(mic.audio.knowsLoudspeaker)
        
        mic.audio.setAssistantSpeaking(true)
        answer(6, echo: 0.05, in: mic)
        XCTAssertEqual(bargeIns.value, 0, "its own voice")
        answer(3, echo: 0.05, voice: 0.28, at: 1, in: mic)
        XCTAssertEqual(bargeIns.value, 1)
    }
    
    func testAnOutputThatChangesDuringAnAnswerDoesNotLetTheEchoCut() {
        let mic = mic()
        greet(echo: 0.7, in: mic)
        mic.audio.setAssistantSpeaking(true)
        let start = mic.time.value
        mic.audio.agentPlays((0..<50).map { (Double($0) * 0.04, 0.2) }, from: start)
        mic.speak(1, level: 0.14)
        // La sortie s'arrête une seconde et demie, puis la fin de la réponse se joue, en retard.
        mic.audio.outputChanged()
        mic.speak(1.5, level: 0)
        mic.speak(1, level: 0.14)
        XCTAssertEqual(bargeIns.value, 0)
        mic.speak(0.5, level: 0.4)
        XCTAssertEqual(bargeIns.value, 1, "a voice above it still cuts")
    }
    
    func testAVoiceTooWeakToCutIsReported() throws {
        let mic = mic()
        greet(echo: 0.05, in: mic)
        mic.audio.setAssistantSpeaking(true)
        mic.audio.agentPlays((0..<200).map { (Double($0) * 0.04, 0.1) }, from: mic.time.value)
        mic.speak(1, level: 0)
        mic.speak(0.8, level: 0.03)
        dropped.value = []
        mic.speak(4.2, level: 0)
        let talk = try XCTUnwrap(dropped.value.first)
        XCTAssertEqual(dropped.value.count, 1)
        XCTAssertEqual(talk.event, .dropped)
        XCTAssertEqual(talk.levels.mic, 0.03, accuracy: 0.001)
        XCTAssertEqual(talk.levels.speaker, 0.1, accuracy: 0.001)
        XCTAssertEqual(talk.levels.threshold, AgentCut.floor, accuracy: 0.001)
        XCTAssertEqual(talk.ms, 800, accuracy: 200)
    }
}
