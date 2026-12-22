@testable import AgentVoiceCore
import Foundation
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
    private(set) var rejected = 0
    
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
    
    func tokenRejected() {
        rejected += 1
    }
}

@MainActor
final class FakeTransport: VoiceCallTransport {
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
                                             deactivateSession: { }, makeEngine: { _, _, _, _, _, _ in nil })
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

let testConfiguration = try! VoiceServerConfiguration(server: URL(string: "https://voice.example.com/voice")!,
                                                      auth: URL(string: "https://sign-in.leveragers.com")!)

func freshDefaults() -> UserDefaults {
    let name = "agentvoice-tests-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}
