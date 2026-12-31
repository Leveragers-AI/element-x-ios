@testable import AgentVoiceCore
import XCTest

final class ServerMessageTests: XCTestCase {
    private func decode(_ json: String) -> ServerMessage? {
        ServerMessage(json: Data(json.utf8))
    }
    
    func testSessionFrames() {
        XCTAssertEqual(decode(#"{"type":"ready","chat_id":"12","intro":true}"#), .ready(chatID: "12", intro: true))
        XCTAssertEqual(decode(#"{"type":"ready","chat_id":"3","intro":false}"#), .ready(chatID: "3", intro: false))
        XCTAssertEqual(decode(#"{"type":"intro","state":"done"}"#), .intro(state: "done"))
        XCTAssertEqual(decode(#"{"type":"hangup"}"#), .hangup)
        XCTAssertEqual(decode(#"{"type":"pong"}"#), .pong)
    }
    
    func testTranscriptFrames() {
        XCTAssertEqual(decode(#"{"type":"transcript","text":"Bonjour"}"#), .transcript(text: "Bonjour"))
        XCTAssertEqual(decode(#"{"type":"transcript_partial","text":"Bonj"}"#), .transcriptPartial(text: "Bonj"))
    }
    
    func testReplyFrames() {
        let start = decode(#"{"type":"reply_start","text":"Salut Jane","turn":2,"audio":{"format":"pcm_s16le","rate":24000,"channels":1}}"#)
        XCTAssertEqual(start, .replyStart(text: "Salut Jane", audio: ReplyAudioFormat(format: "pcm_s16le", rate: 24000, channels: 1), turn: 2))
        XCTAssertEqual(decode(#"{"type":"reply_end","text":"Salut Jane","turn":2}"#), .replyEnd(text: "Salut Jane", turn: 2))
        XCTAssertEqual(decode(#"{"type":"reply_interrupted","turn":2}"#), .replyInterrupted(turn: 2))
        XCTAssertEqual(decode(#"{"type":"captions","turn":2,"pieces":[{"at":0,"text":"Il"},{"at":240,"text":" fait","after":"t1"}]}"#),
                       .captions([.init(at: 0, text: "Il"), .init(at: 240, text: " fait", after: "t1")], turn: 2))
        XCTAssertEqual(decode(#"{"type":"state","state":"tooling"}"#), .state(state: "tooling"))
        XCTAssertEqual(decode(#"{"type":"state","state":"responding"}"#), .state(state: "responding"))
    }
    
    func testToolFrames() {
        XCTAssertEqual(decode(#"{"type":"tool","id":"t1","name":"WebSearch","phase":"start"}"#),
                       .tool(id: "t1", name: "WebSearch", phase: "start", summary: nil, durationMs: nil))
        XCTAssertEqual(decode(#"{"type":"tool","id":"t1","summary":"Je cherche la météo"}"#),
                       .tool(id: "t1", name: nil, phase: nil, summary: "Je cherche la météo", durationMs: nil))
        XCTAssertEqual(decode(#"{"type":"tool","id":"t1","phase":"end","durationMs":420}"#),
                       .tool(id: "t1", name: nil, phase: "end", summary: nil, durationMs: 420))
    }
    
    func testResyncFrames() {
        XCTAssertEqual(decode(#"{"type":"resync","ok":false,"error":"no_topic"}"#), .resync(ok: false, topic: nil, error: "no_topic"))
        XCTAssertEqual(decode(#"{"type":"resync","ok":true,"topic":"!r:x"}"#), .resync(ok: true, topic: "!r:x", error: nil))
    }
    
    func testTopicActivity() {
        let json = #"{"type":"topic_activity","entries":[{"kind":"file","role":"assistant","text":"rapport.pdf","ts":"2026-12-04T10:00:00.000Z","fileName":"rapport.pdf","filePath":"/out/rapport.pdf","source":"app"},{"kind":"message","role":"assistant","text":"C'est fait."}]}"#
        guard case .topicActivity(let entries)? = decode(json) else { return XCTFail("not decoded") }
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].filePath, "/out/rapport.pdf")
        XCTAssertEqual(entries[0].role, "assistant")
        XCTAssertNil(entries[1].fileName)
    }
    
    func testErrorFrames() {
        XCTAssertEqual(decode(#"{"type":"error","error":"turn_stalled","turn":4}"#), .error(code: "turn_stalled", turn: 4))
        XCTAssertEqual(decode(#"{"type":"error","error":"tts_failed"}"#), .error(code: "tts_failed", turn: nil))
        for code in ["busy", "asr_failed", "agent_failed", "access_revoked", "no_slot", "worker_error", "launch_refused"] {
            XCTAssertEqual(decode(#"{"type":"error","error":"\#(code)"}"#), .error(code: code, turn: nil))
        }
    }
    
    func testUnknownAndGarbage() {
        XCTAssertEqual(decode(#"{"type":"meeting_state","active":false}"#), .unknown(type: "meeting_state"))
        XCTAssertNil(decode("not json"))
        XCTAssertNil(decode(#"{"no":"type"}"#))
        XCTAssertNil(ServerMessage(json: Data([0x00, 0x01, 0x02])), "PCM is not a message")
    }
    
    func testServerErrorsBecomeNotices() {
        XCTAssertEqual(CallModel.CallNotice(serverError: "busy"), .busy)
        XCTAssertEqual(CallModel.CallNotice(serverError: "turn_stalled"), .agentSilent)
        XCTAssertEqual(CallModel.CallNotice(serverError: "tts_failed"), .voiceFailed)
        XCTAssertEqual(CallModel.CallNotice(serverError: "asr_failed"), .notHeard)
        XCTAssertEqual(CallModel.CallNotice(serverError: "agent_failed"), .agentFailed)
        XCTAssertEqual(CallModel.CallNotice(serverError: "access_revoked"), .noAccess)
        XCTAssertEqual(CallModel.CallNotice(serverError: "no_slot"), .callUnavailable)
        XCTAssertEqual(CallModel.CallNotice(serverError: "worker_error"), .callUnavailable)
        XCTAssertEqual(CallModel.CallNotice(serverError: "launch_refused"), .callUnavailable)
        XCTAssertEqual(CallModel.CallNotice(serverError: "something_new"), .agentFailed)
        XCTAssertTrue(CallModel.CallNotice.noAccess.endsCall)
        XCTAssertFalse(CallModel.CallNotice.busy.endsCall)
        XCTAssertEqual(CallModel.CallNotice.noAccess.hint, tr("Ce compte n'a pas accès aux agents.", "This account has no access to the agents.", "Esta cuenta no tiene acceso a los agentes."))
    }
}

final class ClientFrameTests: XCTestCase {
    func testEncoding() {
        XCTAssertEqual(ClientFrame.flush.encoded, .string(#"{"type":"flush"}"#))
        XCTAssertEqual(ClientFrame.discard.encoded, .string(#"{"type":"discard"}"#))
        XCTAssertEqual(ClientFrame.ping.encoded, .string(#"{"type":"ping"}"#))
        XCTAssertEqual(ClientFrame.resync.encoded, .string(#"{"type":"resync"}"#))
        XCTAssertEqual(ClientFrame.interrupt(playedMs: nil).encoded, .string(#"{"type":"interrupt"}"#))
        XCTAssertEqual(ClientFrame.interrupt(playedMs: 1234.6).encoded, .string(#"{"type":"interrupt","playedMs":1235}"#))
        XCTAssertEqual(ClientFrame.speaking(true).encoded, .string(#"{"type":"speaking","on":true}"#))
        XCTAssertEqual(ClientFrame.audio(Data([1, 2])).encoded, .data(Data([1, 2])))
        let talk = CrossTalk(event: .cut, levels: CrossLevels(mic: 0.041, speaker: 0.12, threshold: 1.0 / 20), ms: 240, route: .speaker)
        let delay = ExchangeDelay(turn: 3, quiet: 520, start: 1650, sound: 2310, ping: 430)
        XCTAssertEqual(ClientFrame.delay(delay).encoded,
                       .string(#"{"type":"delay","turn":3,"quiet":520,"start":1650,"sound":2310,"ping":430}"#))
        XCTAssertEqual(ClientFrame.delay(.init(turn: 3, quiet: 0, start: 1, sound: 2)).encoded,
                       .string(#"{"type":"delay","turn":3,"quiet":0,"start":1,"sound":2}"#))
        XCTAssertEqual(ClientFrame.crossTalk(talk, reply: 3).encoded,
                       .string(#"{"type":"audio","event":"cut","mic":0.041,"speaker":0.120,"threshold":0.050,"ms":240,"route":"speaker","reply":3}"#))
        guard case .string(let s) = ClientFrame.utterance("Il a dit \"oui\"\n").encoded,
              let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: String] else {
            return XCTFail("utterance not JSON")
        }
        XCTAssertEqual(obj, ["type": "utterance", "text": "Il a dit \"oui\"\n"])
    }
}
