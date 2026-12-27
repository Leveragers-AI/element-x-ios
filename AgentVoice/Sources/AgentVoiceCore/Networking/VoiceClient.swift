import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "ws")

enum VoiceTransportEvent: Sendable, Equatable {
    case connected
    case disconnected(String?)
    case rejected(httpStatus: Int)
    case message(ServerMessage)
    case audio(Data)
}

@MainActor
protocol VoiceCallTransport: AnyObject {
    /// Whether it ends by itself a call that Voice no longer answers. Through Matrix, a call outlives a long lack of network.
    var watchesSilence: Bool { get }
    
    func connect(_ request: URLRequest) -> AsyncStream<VoiceTransportEvent>
    func send(_ frame: ClientFrame) async throws
    func close()
}

func webSocketRequest(url: URL, token: String) -> URLRequest {
    var req = URLRequest(url: url)
    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    return req
}

private final class SocketOpenWatcher: RedirectRefusingDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [Int: @Sendable () -> Void] = [:]
    
    func onOpen(of task: URLSessionWebSocketTask, run handler: @escaping @Sendable () -> Void) {
        lock.lock(); defer { lock.unlock() }
        handlers[task.taskIdentifier] = handler
    }
    
    func forget(_ task: URLSessionWebSocketTask) {
        lock.lock(); defer { lock.unlock() }
        handlers[task.taskIdentifier] = nil
    }
    
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol proto: String?) {
        lock.lock()
        let handler = handlers.removeValue(forKey: webSocketTask.taskIdentifier)
        lock.unlock()
        handler?()
    }
}

@MainActor
final class VoiceClient: VoiceCallTransport {
    let watchesSilence = false
    
    private var task: URLSessionWebSocketTask?
    private let opener = SocketOpenWatcher()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = false
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg, delegate: opener, delegateQueue: nil)
    }()
    
    func connect(_ request: URLRequest) -> AsyncStream<VoiceTransportEvent> {
        AsyncStream { continuation in
            log.info("Connexion WS → \(request.url?.host ?? "?", privacy: .public)")
            let task = session.webSocketTask(with: request)
            self.task = task
            let opener = self.opener
            opener.onOpen(of: task) { continuation.yield(.connected) }
            task.resume()
            let receiver = Task { [weak self] in
                await self?.receiveLoop(task: task, continuation: continuation)
            }
            continuation.onTermination = { _ in
                opener.forget(task)
                receiver.cancel()
                task.cancel(with: .goingAway, reason: nil)
            }
        }
    }
    
    private func receiveLoop(task: URLSessionWebSocketTask,
                             continuation: AsyncStream<VoiceTransportEvent>.Continuation) async {
        do {
            while !Task.isCancelled {
                let frame = try await task.receive()
                switch frame {
                case .string(let s):
                    if let msg = ServerMessage(json: Data(s.utf8)) {
                        log.debug("← \(msg.kind, privacy: .public) (\(s.utf8.count) o)")
                        continuation.yield(.message(msg))
                    } else {
                        log.debug("← texte non décodé (\(s.utf8.count) o)")
                    }
                case .data(let d):
                    if let msg = ServerMessage(json: d) {
                        continuation.yield(.message(msg))
                    } else {
                        continuation.yield(.audio(d))
                    }
                @unknown default:
                    break
                }
            }
            continuation.finish()
        } catch {
            let e = error as NSError
            if let http = task.response as? HTTPURLResponse, http.statusCode != 101 {
                log.error("WS refusé: HTTP \(http.statusCode, privacy: .public)")
                continuation.yield(.rejected(httpStatus: http.statusCode))
            } else {
                log.error("WS coupé: domaine=\(e.domain, privacy: .public) code=\(e.code)")
                continuation.yield(.disconnected("\(e.domain) \(e.code)"))
            }
            continuation.finish()
        }
    }
    
    func send(_ frame: ClientFrame) async throws {
        guard let task else { throw URLError(.notConnectedToInternet) }
        switch frame.encoded {
        case .data(let d): try await task.send(.data(d))
        case .string(let s): try await task.send(.string(s))
        }
    }
    
    func close() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }
}
