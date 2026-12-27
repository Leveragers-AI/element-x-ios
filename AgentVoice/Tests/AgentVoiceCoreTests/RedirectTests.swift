@testable import AgentVoiceCore
import Network
import XCTest

/// Over the real network stack, against a server of this process.
@MainActor
final class RedirectTests: XCTestCase {
    private var server: RedirectingServer!
    
    override func setUp() async throws {
        server = try await RedirectingServer()
    }
    
    override func tearDown() async throws {
        server.stop()
    }
    
    func testWhatThePersonSendsIsNotSentElsewhere() async throws {
        var request = try VoiceHTTP.request(XCTUnwrap(URL(string: "http://localhost:\(server.port)/voice/upload")), method: "POST")
        request.httpBody = Data([1, 2, 3])
        let upload = request
        await assertThrows(VoiceRequestError.server(status: 307)) {
            _ = try await VoiceHTTP.load(upload, with: FakeTokens(), fetch: VoiceHTTP.urlSessionFetch)
        }
        XCTAssertEqual(server.requests, ["POST /voice/upload"])
    }
    
    func testARedirectIsAnError() async throws {
        let url = try XCTUnwrap(URL(string: "http://localhost:\(server.port)/voice/topics"))
        await assertThrows(VoiceRequestError.server(status: 302)) {
            _ = try await VoiceHTTP.load(VoiceHTTP.request(url), with: FakeTokens(), fetch: VoiceHTTP.urlSessionFetch)
        }
        XCTAssertEqual(server.requests, ["GET /voice/topics"])
    }
    
    func testTheCallIsNotOpenedElsewhere() async throws {
        let url = try XCTUnwrap(URL(string: "ws://localhost:\(server.port)/voice/"))
        let client = VoiceClient()
        var opened = false
        var ended = false
        Task {
            for await event in client.connect(webSocketRequest(url: url, token: "tok-1")) where event == .connected {
                opened = true
            }
            ended = true
        }
        await waitUntil { ended }
        XCTAssertFalse(opened)
        XCTAssertEqual(server.requests, ["GET /voice/"])
        client.close()
    }
}

/// Sends every request to its own `/elsewhere`, which answers, and remembers what was asked.
private final class RedirectingServer: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener
    private let queue = DispatchQueue(label: "redirecting-server")
    private var received: [String] = []
    /// Kept open after an answer, as a real server does.
    private var connections: [NWConnection] = []
    
    var requests: [String] {
        queue.sync { received }
    }
    
    init() async throws {
        let listener = try NWListener(using: .tcp)
        self.listener = listener
        let queue = queue
        port = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { _ in }
            listener.start(queue: queue)
        }
        listener.newConnectionHandler = { [weak self] in self?.answer($0) }
    }
    
    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }
    
    private func answer(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data else { return }
            let request = String(decoding: data, as: UTF8.self).split(separator: " ", maxSplits: 2).prefix(2).joined(separator: " ")
            received.append(request)
            let body = #"{"prob":0.9,"finalize":true,"ms":1}"#
            let head = request.hasSuffix(" /elsewhere")
                ? "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
                : "HTTP/1.1 \(request.hasPrefix("POST") ? "307 Temporary Redirect" : "302 Found")\r\nLocation: http://127.0.0.1:\(port)/elsewhere\r\nContent-Length: 0\r\n\r\n"
            connection.send(content: Data(head.utf8), completion: .idempotent)
        }
    }
}
