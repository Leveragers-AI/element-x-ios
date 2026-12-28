import Foundation

/// A Matrix device message received from an account.
public struct MatrixVoiceMessage: Sendable {
    public let sender: String
    /// Its content, in JSON.
    public let content: String
    
    public init(sender: String, content: String) {
        self.sender = sender
        self.content = content
    }
}

/// The Matrix side of the link: the device messages of the person's account.
public protocol MatrixVoiceChannel: Sendable {
    /// Sends this JSON, encrypted, to the devices of the account; throws when one of them did not get it.
    /// `refreshingKeys`: the chat server is asked for those devices first.
    func send(_ content: String, to account: String, refreshingKeys: Bool) async throws
    
    /// What the person's device receives from now on.
    func messages() -> AsyncStream<MatrixVoiceMessage>
}

/// The requests and the calls of Voice, carried by Matrix device messages instead of a connection to its server.
@MainActor
public final class MatrixVoiceLink {
    private let account: String
    private let deviceID: String
    private let server: URL
    private let channel: MatrixVoiceChannel
    private let timing: Timing
    
    private var session: MatrixVoiceSession?
    private var listening: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var isOnline = true
    
    struct Timing {
        /// The waits before a message that did not leave is sent again.
        var retries: [Duration] = [.milliseconds(300), .seconds(1), .seconds(2)]
        /// The longest of these waits without a network, in case iOS doesn't tell that it is back.
        var offlineRetry = Duration.seconds(5)
        /// How long a message can be missing while later ones are there.
        var gap = Duration.seconds(5)
        /// How long Voice can say nothing before the session is left: the same as a call at its address.
        var silence = Duration.seconds(30)
        /// The same without a network.
        var absence = Duration.seconds(180)
        /// The same, once nothing is open any more.
        var doubt = Duration.seconds(3)
    }
    
    /// - Parameters:
    ///   - account: the Matrix account of Voice. Messages of anyone else are ignored.
    ///   - deviceID: the device of the person, which gets the answers.
    ///   - server: the address of Voice, which the requests start with.
    public convenience init(account: String, deviceID: String, server: URL, channel: MatrixVoiceChannel) {
        self.init(account: account, deviceID: deviceID, server: server, channel: channel, network: PhoneNetwork(), timing: Timing())
    }
    
    init(account: String, deviceID: String, server: URL, channel: MatrixVoiceChannel, network: MatrixVoiceNetwork, timing: Timing) {
        self.account = account
        self.deviceID = deviceID
        self.server = server
        self.channel = channel
        self.timing = timing
        
        let messages = channel.messages()
        listening = Task { [weak self] in
            for await message in messages {
                self?.receive(message)
            }
        }
        let changes = network.changes()
        watching = Task { [weak self] in
            for await isOnline in changes {
                self?.isOnline = isOnline
                self?.session?.networkChanged(isOnline: isOnline)
            }
        }
    }
    
    deinit {
        listening?.cancel()
        watching?.cancel()
    }
    
    public nonisolated var fetch: VoiceFetch {
        { try await self.load($0) }
    }
    
    func makeTransport() -> VoiceCallTransport {
        MatrixVoiceTransport(link: self)
    }
    
    // MARK: - Private
    
    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url, let path = path(of: url) else { throw URLError(.badURL) }
        let session = openSession()
        let id = session.makeID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(MatrixVoiceRequest(url: url, continuation: continuation), id: id)
                session.expire(id, after: request.timeoutInterval)
                
                var pieces = MatrixVoiceMessages.pieces(of: request.httpBody ?? Data())
                let first = pieces.removeFirst()
                session.send([.init(t: .req, id: id, m: request.httpMethod, p: path, a: request.value(forHTTPHeaderField: "Authorization"),
                                    b: first.base64.isEmpty ? nil : first.base64, more: first.more)]
                        + pieces.map { .init(t: .data, id: id, d: $0.base64, more: $0.more) })
            }
        } onCancel: {
            Task { @MainActor in session.giveUp(id, URLError(.cancelled)) }
        }
    }
    
    fileprivate func openCall(_ request: URLRequest, _ events: AsyncStream<VoiceTransportEvent>.Continuation) -> (MatrixVoiceSession, id: Int)? {
        guard let path = request.url.flatMap(path(of:)) else { return nil }
        let session = openSession()
        let id = session.makeID()
        session.start(MatrixVoiceCall(events: events), id: id)
        session.send([.init(t: .open, id: id, p: path, a: request.value(forHTTPHeaderField: "Authorization"))])
        return (session, id)
    }
    
    /// What follows the address of Voice, as the request writes it.
    private func path(of url: URL) -> String? {
        guard let asked = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var base = URLComponents(url: server, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return nil }
        if !base.hasSuffix("/") {
            base += "/"
        }
        guard asked.host == server.host, asked.percentEncodedPath.hasPrefix(base) else { return nil }
        return asked.percentEncodedPath.dropFirst(base.count) + (asked.percentEncodedQuery.map { "?\($0)" } ?? "")
    }
    
    private func openSession() -> MatrixVoiceSession {
        if let session, !session.isOver {
            return session
        }
        let session = MatrixVoiceSession(account: account, deviceID: deviceID, channel: channel, isOnline: isOnline, timing: timing)
        self.session = session
        return session
    }
    
    private func receive(_ message: MatrixVoiceMessage) {
        guard message.sender == account,
              let content = try? JSONDecoder().decode(MatrixVoiceMessages.Incoming.self, from: Data(message.content.utf8)),
              content.v == 1, let session, content.s == session.name else { return }
        session.receive(content)
    }
}

/// The call of `CallModel`, in the sessions of the link.
@MainActor
private final class MatrixVoiceTransport: VoiceCallTransport {
    let watchesSilence = true
    
    private let link: MatrixVoiceLink
    private var call: (session: MatrixVoiceSession, id: Int)?
    
    init(link: MatrixVoiceLink) {
        self.link = link
    }
    
    func connect(_ request: URLRequest) -> AsyncStream<VoiceTransportEvent> {
        AsyncStream { continuation in
            guard let (session, id) = link.openCall(request, continuation) else {
                continuation.yield(.disconnected("address"))
                continuation.finish()
                return
            }
            call = (session, id)
            continuation.onTermination = { _ in
                Task { @MainActor in session.giveUp(id, URLError(.cancelled)) }
            }
        }
    }
    
    func send(_ frame: ClientFrame) async throws {
        guard let call, call.session.isOpen(call.id) else { throw URLError(.notConnectedToInternet) }
        switch frame.encoded {
        case .string(let text):
            call.session.send([.init(t: .text, id: call.id, d: text)])
        case .data(let data):
            call.session.send(MatrixVoiceMessages.pieces(of: data).map {
                .init(t: .data, id: call.id, d: $0.base64, more: $0.more)
            })
        }
    }
    
    func close() {
        guard let call else { return }
        call.session.giveUp(call.id, URLError(.cancelled))
        self.call = nil
    }
}
