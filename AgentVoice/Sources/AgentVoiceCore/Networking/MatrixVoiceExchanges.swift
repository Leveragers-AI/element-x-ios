import Foundation

/// A request or a call of a session, until its end.
@MainActor
protocol MatrixVoiceExchange: AnyObject {
    /// Returns whether it goes on.
    func receive(_ frame: MatrixVoiceMessages.IncomingFrame, _ bytes: Data) -> Bool
    
    func fail(_ error: URLError)
}

final class MatrixVoiceRequest: MatrixVoiceExchange {
    private let url: URL
    private let continuation: CheckedContinuation<(Data, URLResponse), Error>
    private var status = 0
    private var body = Data()
    
    init(url: URL, continuation: CheckedContinuation<(Data, URLResponse), Error>) {
        self.url = url
        self.continuation = continuation
    }
    
    func receive(_ frame: MatrixVoiceMessages.IncomingFrame, _ bytes: Data) -> Bool {
        guard frame.t == "res" || frame.t == "data" else { return true }
        status = frame.c ?? status
        body.append(bytes)
        guard frame.more != true else { return true }
        
        if let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) {
            continuation.resume(returning: (body, response))
        } else {
            fail(URLError(.badServerResponse))
        }
        return false
    }
    
    func fail(_ error: URLError) {
        continuation.resume(throwing: error)
    }
}

final class MatrixVoiceCall: MatrixVoiceExchange {
    private let events: AsyncStream<VoiceTransportEvent>.Continuation
    private var message = Data()
    
    init(events: AsyncStream<VoiceTransportEvent>.Continuation) {
        self.events = events
    }
    
    func receive(_ frame: MatrixVoiceMessages.IncomingFrame, _ bytes: Data) -> Bool {
        switch frame.t {
        case "opened":
            events.yield(.connected)
        case "refused":
            events.yield(.rejected(httpStatus: frame.c ?? 0))
            events.finish()
            return false
        case "text", "data":
            message.append(bytes)
            guard frame.more != true else { return true }
            if let decoded = ServerMessage(json: message) {
                events.yield(.message(decoded))
            } else if frame.t == "data" {
                events.yield(.audio(message))
            }
            message = Data()
        case "close":
            events.yield(.disconnected("closed \(frame.c ?? 0)"))
            events.finish()
            return false
        default:
            break
        }
        return true
    }
    
    func fail(_ error: URLError) {
        events.yield(.disconnected("\(URLError.errorDomain) \(error.errorCode)"))
        events.finish()
    }
}
