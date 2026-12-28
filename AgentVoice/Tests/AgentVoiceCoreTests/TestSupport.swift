@testable import AgentVoiceCore
import AVFoundation
import XCTest

final class FakeFetch: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var responses: [Result<(Int, Data), Error>] = []
    var handler: ((URLRequest) throws -> (Int, Data))?
    
    var requests: [URLRequest] {
        lock.withLock { _requests }
    }
    
    func enqueue(status: Int, json: String) {
        lock.withLock { responses.append(.success((status, Data(json.utf8)))) }
    }
    
    func enqueue(error: Error) {
        lock.withLock { responses.append(.failure(error)) }
    }
    
    var fetch: VoiceFetch {
        { [self] request in
            let next: Result<(Int, Data), Error>? = lock.withLock {
                _requests.append(request)
                return responses.isEmpty ? nil : responses.removeFirst()
            }
            let (status, data): (Int, Data)
            if let next {
                (status, data) = try next.get()
            } else if let handler {
                (status, data) = try handler(request)
            } else {
                throw URLError(.cannotConnectToHost)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (data, response)
        }
    }
}

@MainActor
final class FakeTokens: VoiceAccessTokenProviding {
    var queue: [String]
    var error: Error?
    private(set) var calls = 0
    private(set) var rejected: [String] = []
    
    init(_ tokens: [String] = ["tok-1"]) {
        queue = tokens
    }
    
    func accessToken() async throws -> String {
        calls += 1
        if let error {
            throw error
        }
        return queue.count > 1 ? queue.removeFirst() : (queue.first ?? "tok")
    }
    
    func tokenRejected(_ token: String) {
        rejected.append(token)
    }
}

@MainActor
final class FakeTransport: VoiceCallTransport {
    var watchesSilence = false
    private(set) var requests: [URLRequest] = []
    private(set) var sent: [ClientFrame] = []
    private var continuation: AsyncStream<VoiceTransportEvent>.Continuation?
    private(set) var closeCount = 0
    
    func connect(_ request: URLRequest) -> AsyncStream<VoiceTransportEvent> {
        requests.append(request)
        return AsyncStream { self.continuation = $0 }
    }
    
    func send(_ frame: ClientFrame) async throws {
        sent.append(frame)
    }
    
    func close() {
        closeCount += 1
        continuation?.finish()
        continuation = nil
    }
    
    func yield(_ event: VoiceTransportEvent) {
        continuation?.yield(event)
    }
    
    func yield(_ message: ServerMessage) {
        continuation?.yield(.message(message))
    }
    
    func finish() {
        continuation?.finish(); continuation = nil
    }
}

extension CallAudioEnvironment {
    static let silent = CallAudioEnvironment(requestMicPermission: { true }, configureSession: { },
                                             deactivateSession: { }, makeEngine: { _, _, _, _ in nil })
}

@MainActor
func waitUntil(_ timeout: Duration = .seconds(3), file: StaticString = #filePath, line: UInt = #line,
               _ condition: @MainActor () -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline {
            XCTFail("condition not met in time", file: file, line: line)
            return
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

let testConfiguration = try! VoiceServerConfiguration(server: URL(string: "https://voice.leveragers.com/voice")!)

func freshDefaults() -> UserDefaults {
    let name = "agentvoice-tests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

// MARK: - Sons de synthèse

final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    
    init(_ value: Value) {
        _value = value
    }
    
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
    
    func change(_ body: (inout Value) -> Void) {
        lock.withLock { body(&_value) }
    }
}

/// Un micro de synthèse : des tampons d'un niveau donné, et une heure qui avance avec eux.
final class FakeMic {
    /// La durée d'un tampon du micro pendant un appel (2 048 échantillons à 24 kHz).
    static let buffer = 1365
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    
    let audio: VoiceAudio
    let time: Box<Double>
    private(set) var heard: [Int16] = []
    
    init(_ audio: VoiceAudio, time: Box<Double> = Box(100)) {
        self.audio = audio
        self.time = time
    }
    
    func hear(_ level: Double, samples: Int = FakeMic.buffer) {
        let sound = [Int16](repeating: Int16(level * 32768), count: samples)
        let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(samples))!
        buffer.frameLength = AVAudioFrameCount(samples)
        buffer.int16ChannelData![0].update(from: sound, count: samples)
        heard.append(contentsOf: sound)
        time.change { $0 += Double(samples) / 16000 }
        audio.hear(buffer)
    }
    
    /// Une voix soutenue, sans attente.
    func speak(_ seconds: Double, level: Double = 0.1) {
        for _ in 0..<Self.buffers(in: seconds) {
            hear(level)
        }
    }
    
    /// La phrase est finie : personne ne parle plus jusqu'au plafond de silence.
    func close() {
        speak(4.1, level: 0)
    }
    
    /// Un silence, pendant lequel le jugement de fin de tour a le temps de revenir.
    func pause(_ seconds: Double, judge: FakeJudge) async {
        for _ in 0..<Self.buffers(in: seconds) {
            let before = judge.heard.value.count
            hear(0)
            try? await Task.sleep(for: .milliseconds(1))
            if judge.heard.value.count > before {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
    
    static func buffers(in seconds: Double) -> Int {
        Int((seconds * 16000 / Double(buffer)).rounded(.up))
    }
}

/// Le jugement de fin de phrase, décidé par le test ; `nil` : il n'a pas pu juger.
final class FakeJudge: Sendable {
    let probability = Box<Float?>(0.9)
    let heard = Box<[[Int16]]>([])
    
    var endOfTurn: VoiceAudio.EndOfTurn {
        { [probability, heard] sound in
            heard.change { $0.append(sound) }
            return probability.value
        }
    }
}

/// Une transcription sur l'appareil dont le test décide des mots, et du moment où le texte définitif arrive.
final class FakeTranscriber: SpeechTranscribing, @unchecked Sendable {
    let isAvailable = true
    var onPartial: ((String) -> Void)?
    private(set) var begins = 0
    private(set) var buffers = 0
    var refusals: Int
    private var active = false
    private var finishing: CheckedContinuation<Transcription, Never>?
    
    init(refusals: Int = 0) {
        self.refusals = refusals
    }
    
    func beginSegment() -> Bool {
        begins += 1
        guard begins > refusals, !active else { return false }
        active = true
        return true
    }
    
    func append(_ buffer: AVAudioPCMBuffer) {
        buffers += 1
    }
    
    func finishSegment() async -> Transcription {
        await withCheckedContinuation { finishing = $0 }
    }
    
    func cancelSegment() {
        active = false
    }
    
    /// Le texte définitif arrive ; `nil` : aucun mot.
    func finish(_ text: String?, file: StaticString = #filePath, line: UInt = #line) async {
        await end(text.map { .words($0) } ?? .nothing, file: file, line: line)
    }
    
    func end(_ transcription: Transcription, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.finishing != nil }
        active = false
        finishing?.resume(returning: transcription)
        finishing = nil
    }
}

extension VoiceAudio.Config {
    /// Les réglages d'un appel (`CallModel.audioConfig`).
    static let call = Self(pushToTalk: false, threshold: 0.018, silenceTimeout: 4.0, minUtterance: 0.3,
                           maxUtterance: 480.0, bargeIn: true, bargeInOnset: 0.18)
}

extension CallAudioEnvironment {
    /// Un vrai moteur qui ne démarre jamais : ni micro ni haut-parleur.
    static func stopped(_ make: @escaping () -> VoiceAudio) -> CallAudioEnvironment {
        let configured = Box(false)
        return CallAudioEnvironment(requestMicPermission: {
                                        // Chaque essai commence ici, que la session soit restée active ou non.
                                        configured.value = false
                                        return true
                                    },
                                    configureSession: {
                                        // Avant chaque connexion, puis juste avant de démarrer : là, on refuse.
                                        if configured.value {
                                            throw CocoaError(.featureUnsupported)
                                        }
                                        configured.value = true
                                    },
                                    deactivateSession: { },
                                    makeEngine: { _, _, _, _ in make() })
    }
}
