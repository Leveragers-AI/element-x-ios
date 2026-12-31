import Foundation

struct ReplyAudioFormat: Codable, Sendable, Equatable {
    let format: String
    let rate: Int
    let channels: Int
    
    static let pcm = Self(format: "pcm_s16le", rate: 24000, channels: 1)
}

/// Un échange tel que la personne l'a vécu, en ms : des nombres seulement.
struct ExchangeDelay: Sendable, Equatable {
    var turn: Int
    /// Du dernier mot à la phrase envoyée.
    var quiet: Int
    /// De la phrase envoyée à `reply_start`, puis au premier son.
    var start: Int
    var sound: Int
    /// Le dernier aller-retour mesuré avec le serveur.
    var ping: Int?
}

struct JournalEntry: Codable, Sendable, Equatable {
    let kind: String
    let role: String?
    let text: String
    let toolName: String?
    let ts: String?
    let callUuid: String?
    let callDurationSec: Int?
    let fileName: String?
    let filePath: String?
    let source: String?
    let sender: String?
    
    init(kind: String, role: String? = nil, text: String, toolName: String? = nil, ts: String? = nil,
         callUuid: String? = nil, callDurationSec: Int? = nil, fileName: String? = nil,
         filePath: String? = nil, source: String? = nil, sender: String? = nil) {
        self.kind = kind
        self.role = role
        self.text = text
        self.toolName = toolName
        self.ts = ts
        self.callUuid = callUuid
        self.callDurationSec = callDurationSec
        self.fileName = fileName
        self.filePath = filePath
        self.source = source
        self.sender = sender
    }
    
    private enum CodingKeys: String, CodingKey {
        case kind, role, text, toolName, ts, callUuid, callDurationSec, fileName, filePath, source, sender
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "message"
        role = try c.decodeIfPresent(String.self, forKey: .role)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName)
        ts = try c.decodeIfPresent(String.self, forKey: .ts)
        callUuid = try c.decodeIfPresent(String.self, forKey: .callUuid)
        callDurationSec = try c.decodeIfPresent(Int.self, forKey: .callDurationSec)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        filePath = try c.decodeIfPresent(String.self, forKey: .filePath)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        sender = try c.decodeIfPresent(String.self, forKey: .sender)
    }
}

enum ServerMessage: Sendable, Equatable {
    case ready(chatID: String, intro: Bool)
    case transcript(text: String)
    case transcriptPartial(text: String)
    case state(state: String)
    case replyStart(text: String, audio: ReplyAudioFormat, turn: Int?)
    /// Du texte de cette réponse, daté dans son son.
    case captions([CaptionPiece], turn: Int?)
    case replyEnd(text: String, turn: Int?)
    case replyInterrupted(turn: Int?)
    case tool(id: String, name: String?, phase: String?, summary: String?, durationMs: Int?)
    case pong
    case resync(ok: Bool, topic: String?, error: String?)
    case topicActivity(entries: [JournalEntry])
    case intro(state: String)
    case hangup
    case error(code: String, turn: Int?)
    case unknown(type: String)
    
    init?(json data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return nil }
        switch type {
        case "ready":
            self = .ready(chatID: obj["chat_id"] as? String ?? "",
                          intro: obj["intro"] as? Bool ?? false)
        case "transcript":
            self = .transcript(text: obj["text"] as? String ?? "")
        case "transcript_partial":
            self = .transcriptPartial(text: obj["text"] as? String ?? "")
        case "state":
            self = .state(state: obj["state"] as? String ?? "responding")
        case "reply_start":
            let a = obj["audio"] as? [String: Any]
            self = .replyStart(text: obj["text"] as? String ?? "",
                               audio: ReplyAudioFormat(format: a?["format"] as? String ?? ReplyAudioFormat.pcm.format,
                                                       rate: a?["rate"] as? Int ?? ReplyAudioFormat.pcm.rate,
                                                       channels: a?["channels"] as? Int ?? ReplyAudioFormat.pcm.channels),
                               turn: obj["turn"] as? Int)
        case "captions":
            struct Payload: Decodable { let turn: Int?; let pieces: [CaptionPiece] }
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
            self = .captions(payload.pieces, turn: payload.turn)
        case "reply_end": self = .replyEnd(text: obj["text"] as? String ?? "",
                                           turn: obj["turn"] as? Int)
        case "reply_interrupted": self = .replyInterrupted(turn: obj["turn"] as? Int)
        case "tool":
            self = .tool(id: obj["id"] as? String ?? "",
                         name: obj["name"] as? String,
                         phase: obj["phase"] as? String,
                         summary: obj["summary"] as? String,
                         durationMs: obj["durationMs"] as? Int)
        case "pong": self = .pong
        case "resync":
            self = .resync(ok: obj["ok"] as? Bool ?? false,
                           topic: obj["topic"] as? String,
                           error: obj["error"] as? String)
        case "topic_activity":
            struct Payload: Decodable { let entries: [JournalEntry] }
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
            self = .topicActivity(entries: payload.entries)
        case "intro":
            self = .intro(state: obj["state"] as? String ?? "done")
        case "hangup": self = .hangup
        case "error": self = .error(code: obj["error"] as? String ?? "unknown",
                                    turn: obj["turn"] as? Int)
        default: self = .unknown(type: type)
        }
    }
    
    /// Un morceau de ce que dit l'agent, ou son au revoir.
    var isReply: Bool {
        switch self {
        case .replyStart, .captions, .replyEnd, .hangup: return true
        default: return false
        }
    }
    
    var kind: String {
        switch self {
        case .ready: return "ready"
        case .intro: return "intro"
        case .transcript: return "transcript"
        case .transcriptPartial: return "transcript_partial"
        case .state: return "state"
        case .replyStart: return "reply_start"
        case .captions: return "captions"
        case .replyEnd: return "reply_end"
        case .replyInterrupted: return "reply_interrupted"
        case .tool: return "tool"
        case .pong: return "pong"
        case .resync: return "resync"
        case .topicActivity: return "topic_activity"
        case .hangup: return "hangup"
        case .error: return "error"
        case .unknown(let type): return "unknown(\(type))"
        }
    }
}

enum ClientFrame: Sendable, Equatable {
    case audio(Data)
    case audioChunk(Data)
    case utterance(String)
    case flush
    case discard
    case ping
    case interrupt(playedMs: Double?)
    case speaking(Bool)
    /// `reply` : rang de la réponse de l'agent dans l'appel, accueil compris.
    case crossTalk(CrossTalk, reply: Int)
    case delay(ExchangeDelay)
    case resync
    
    enum Encoded: Equatable {
        case data(Data)
        case string(String)
    }
    
    var encoded: Encoded {
        switch self {
        case .audio(let d), .audioChunk(let d): return .data(d)
        case .utterance(let text):
            struct Payload: Encodable { let type = "utterance"; let text: String }
            let data = (try? JSONEncoder().encode(Payload(text: text))) ?? Data()
            return .string(String(decoding: data, as: UTF8.self))
        case .flush: return .string(#"{"type":"flush"}"#)
        case .discard: return .string(#"{"type":"discard"}"#)
        case .ping: return .string(#"{"type":"ping"}"#)
        case .interrupt(let playedMs):
            guard let playedMs else { return .string(#"{"type":"interrupt"}"#) }
            return .string(#"{"type":"interrupt","playedMs":\#(Int(playedMs.rounded()))}"#)
        case .speaking(let on): return .string(on ? #"{"type":"speaking","on":true}"# : #"{"type":"speaking","on":false}"#)
        case .crossTalk(let talk, let reply):
            let levels = [("mic", talk.levels.mic), ("speaker", talk.levels.speaker), ("threshold", talk.levels.threshold)]
                .map { #""\#($0)":\#(String(format: "%.3f", $1))"# }.joined(separator: ",")
            return .string(#"{"type":"audio","event":"\#(talk.event.rawValue)",\#(levels),"ms":\#(talk.ms),"route":"\#(talk.route.rawValue)","reply":\#(reply)}"#)
        case .delay(let delay):
            let ping = delay.ping.map { #","ping":\#($0)"# } ?? ""
            return .string(#"{"type":"delay","turn":\#(delay.turn),"quiet":\#(delay.quiet),"start":\#(delay.start),"sound":\#(delay.sound)\#(ping)}"#)
        case .resync: return .string(#"{"type":"resync"}"#)
        }
    }
}
