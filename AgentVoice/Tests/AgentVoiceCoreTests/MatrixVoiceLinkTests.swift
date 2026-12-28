@testable import AgentVoiceCore
import CryptoKit
import XCTest

final class MatrixVoiceMessagesTests: XCTestCase {
    /// Sealed by another implementation of AES-GCM: the key is the bytes 0 to 31, the message has the number 258.
    private let sealed = Data(base64Encoded: "ZGVmZ2hpamtsbW5vSBveEiKSdOocWH2avxZI0WCrYiixXd9QxPOWesuTiWr4jC7idiOoedGIWkvfeOigaz72gkRobQqTlY7s3fyJ8Sr4+TT0P159/03BYXjuE9xWVD1Ywquv/O7ES+gAMTpztFP2Hx8smlKRk7rnmD+Uyk5O7j37T8RpyVvn3qrda7QQpcP1FElgX7A5Myezoizt+KDfO1BKhG/PbhybTKjhIGx5rPa6SmBdtxg=")!
    private let key = SymmetricKey(data: Data(0..<32))
    
    private func open(_ sealed: Data, session: String = "session-of-the-fixed-vector", number: Int = 258) throws -> [MatrixVoiceMessages.OpenedFrame] {
        try MatrixVoiceMessages.open(sealed, key: key, session: session, number: number)
    }
    
    func testFixedVector() throws {
        let opened = try open(sealed)
        XCTAssertEqual(opened.map(\.frame), [.init(t: "res", id: 1, c: 200, len: 13), .init(t: "opened", id: 2),
                                             .init(t: "text", id: 2, len: 15), .init(t: "data", id: 2, len: 6)])
        XCTAssertEqual(opened.map(\.bytes), [Data(#"{"topics":[]}"#.utf8), Data(), Data(#"{"type":"pong"}"#.utf8), Data([0, 1, 2, 253, 254, 255])])
    }
    
    func testNothingElseOpens() {
        var wrongTag = sealed
        wrongTag[wrongTag.count - 1] ^= 1
        XCTAssertThrowsError(try open(wrongTag))
        XCTAssertThrowsError(try open(sealed, number: 259))
        XCTAssertThrowsError(try open(sealed, session: "another-session"))
        XCTAssertThrowsError(try open(Data(count: 3)))
    }
}

@MainActor
final class MatrixVoiceLinkTests: XCTestCase {
    private let voice = FakeVoice()
    private let network = FakeNetwork()
    private lazy var link = makeLink()
    
    private func makeLink(gap: Duration = .seconds(5), silence: Duration = .seconds(30), doubt: Duration = .seconds(3), offlineRetry: Duration = .seconds(60),
                          absence: Duration = .seconds(60)) -> MatrixVoiceLink {
        MatrixVoiceLink(account: FakeVoice.account, deviceID: "PHONE", server: testConfiguration.server, channel: voice, network: network,
                        timing: .init(retries: [.milliseconds(10), .milliseconds(10)], offlineRetry: offlineRetry, gap: gap,
                                      silence: silence, absence: absence, doubt: doubt))
    }
    
    private func get(_ url: URL = testConfiguration.topicsURL, timeout: TimeInterval = 5) -> Task<(Data, URLResponse), Error> {
        let fetch = link.fetch
        let request = VoiceHTTP.authorized(VoiceHTTP.request(url, timeout: timeout), token: "T")
        return Task { try await fetch(request) }
    }
    
    private func assertFails(_ task: Task<(Data, URLResponse), Error>, _ code: URLError.Code, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await task.value
            XCTFail("an answer", file: file, line: line)
        } catch {
            XCTAssertEqual((error as? URLError)?.code, code, file: file, line: line)
        }
    }
    
    private func assertAnswers(_ task: Task<(Data, URLResponse), Error>, _ status: Int, _ body: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let (data, response) = try await task.value
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, status, file: file, line: line)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), body, file: file, line: line)
    }
    
    /// The call, opened, and what it has received so far.
    private func openCall() async throws -> (transport: VoiceCallTransport, events: Box<[VoiceTransportEvent]>, session: FakeVoice.Session, id: Int) {
        let (transport, events) = connect()
        await waitUntil { self.voice.frames("open").count == 1 }
        let id = try XCTUnwrap(voice.frames("open").first?.id)
        let session = try XCTUnwrap(voice.lastSession)
        session.send(0, [("opened", id, [:], Data())])
        await waitUntil { events.value == [.connected] }
        return (transport, events, session, id)
    }
    
    private func connect() -> (VoiceCallTransport, Box<[VoiceTransportEvent]>) {
        let transport = link.makeTransport()
        let events = Box<[VoiceTransportEvent]>([])
        let url = testConfiguration.webSocketURL(roomID: "!r:x", language: .fr, voice: .female, streamASR: false, resume: false)
        let stream = transport.connect(webSocketRequest(url: url, token: "T"))
        Task {
            for await event in stream {
                events.change { $0.append(event) }
            }
        }
        return (transport, events)
    }
    
    // MARK: - Requests
    
    func testARequestAndItsAnswer() async throws {
        let url = testConfiguration.attachmentURL(roomID: "!r:x", path: "/inbox/a b.pdf")
        let answer = get(url)
        await waitUntil { self.voice.sent.count == 1 }
        let message = try XCTUnwrap(voice.sent.first)
        XCTAssertEqual(message.object["v"] as? Int, 1)
        XCTAssertEqual(message.object["n"] as? Int, 0)
        XCTAssertEqual(message.object["device"] as? String, "PHONE")
        XCTAssertEqual(Data(base64Encoded: message.object["key"] as? String ?? "")?.count, 32)
        XCTAssertNotNil(message.session.range(of: "^[A-Za-z0-9_-]{22,64}$", options: .regularExpression))
        XCTAssertTrue(message.refreshingKeys)
        XCTAssertEqual(message.account, FakeVoice.account)
        let frame = try XCTUnwrap(message.frames.first as NSDictionary?)
        XCTAssertEqual(frame, ["t": "req", "id": 1, "m": "GET", "a": "Bearer T", "p": "attachment?" + (url.query(percentEncoded: true) ?? "")])
        
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 404], Data("no".utf8))])
        try await assertAnswers(answer, 404, "no")
        
        let next = get()
        await waitUntil { self.voice.sent.count == 2 }
        XCTAssertEqual(voice.sent[1].session, message.session)
        XCTAssertEqual(voice.sent[1].object["n"] as? Int, 1)
        XCTAssertNil(voice.sent[1].object["key"])
        XCTAssertEqual(voice.sent[1].object["device"] as? String, "PHONE")
        XCTAssertFalse(voice.sent[1].refreshingKeys)
        next.cancel()
        await assertFails(next, .cancelled)
        await waitUntil { self.voice.frames("close").map(\.id) == [2] }
    }
    
    func testAnswersComeInAnyOrderAndTwice() async throws {
        let answer = get()
        await waitUntil { self.voice.sent.count == 1 }
        let session = try XCTUnwrap(voice.lastSession)
        session.send(2, [("data", 1, [:], Data("c".utf8))])
        session.send(1, [("data", 1, ["more": true], Data("b".utf8))])
        session.send(1, [("data", 1, ["more": true], Data("b".utf8))])
        session.send(0, [("res", 1, ["c": 200, "more": true], Data("a".utf8))])
        session.send(0, [("res", 1, ["c": 200, "more": true], Data("a".utf8))])
        try await assertAnswers(answer, 200, "abc")
    }
    
    func testALongBodyIsCutAndEightMessagesLeaveAtOnce() async throws {
        let first = get()
        await waitUntil { self.voice.sent.count == 1 }
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 200], Data())])
        _ = try await first.value
        
        voice.holds = true
        let body = Data((0..<256_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        var request = try VoiceHTTP.request(XCTUnwrap(URL(string: "https://voice.leveragers.com/voice/upload?topic=!r:x")), method: "POST")
        request.httpBody = body
        let fetch = link.fetch
        let answer = Task { [request] in try await fetch(request) }
        await waitUntil { self.voice.held == 8 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(voice.held, 8)
        voice.holds = false
        await waitUntil { self.voice.frames("data").contains { $0.object["more"] == nil } }
        
        XCTAssertEqual(voice.mostHeld, 8)
        XCTAssertTrue(voice.sent.allSatisfy { $0.size <= 40000 })
        XCTAssertEqual(voice.sent.compactMap { $0.object["n"] as? Int }.sorted(), Array(0..<voice.sent.count))
        let pieces = voice.orderedFrames.filter { $0.id == 2 }
        XCTAssertEqual(pieces.first?.object["t"] as? String, "req")
        XCTAssertEqual(pieces.dropLast().filter { $0.object["more"] as? Bool != true }.count, 0)
        XCTAssertEqual(pieces.reduce(Data()) { $0 + (Data(base64Encoded: ($1.object["b"] ?? $1.object["d"]) as? String ?? "") ?? Data()) }, body)
        try XCTUnwrap(voice.lastSession).send(1, [("res", 2, ["c": 200], Data("ok".utf8))])
        try await assertAnswers(answer, 200, "ok")
    }
    
    func testTheFirstMessageLeavesAloneAndTheOthersAreGrouped() async throws {
        voice.holds = true
        let answers = (0..<450).map { _ in get() }
        await waitUntil { self.voice.held == 1 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(voice.held, 1)
        voice.holds = false
        await waitUntil { self.voice.frames("req").count == 450 }
        XCTAssertEqual(voice.sent.map(\.frames.count).sorted(), [1, 49, 200, 200])
        XCTAssertTrue(voice.sent.allSatisfy { $0.size <= 40000 })
        answers.forEach { $0.cancel() }
    }
    
    func testAFrameThatNoMessageCanHoldFails() async throws {
        let answer = try get(XCTUnwrap(URL(string: "https://voice.leveragers.com/voice/x?" + String(repeating: "a", count: 40000))))
        await assertFails(answer, .dataLengthExceedsMaximum)
    }
    
    func testNoRequestForAnotherAddress() async throws {
        for url in ["https://voice.leveragers.com/other", "https://evil.com/voice/topics"] {
            try await assertFails(get(XCTUnwrap(URL(string: url))), .badURL)
        }
        XCTAssertTrue(voice.sent.isEmpty)
    }
    
    func testARequestKeepsItsTimeout() async throws {
        let first = get()
        await waitUntil { self.voice.sent.count == 1 }
        let session = try XCTUnwrap(voice.lastSession)
        session.send(0, [("res", 1, ["c": 200], Data())])
        _ = try await first.value
        
        await assertFails(get(timeout: 0.1), .timedOut)
        await waitUntil { self.voice.frames("close").map(\.id) == [2] }
        session.send(1, [("res", 2, ["c": 200], Data("late".utf8))])
        let next = get()
        await waitUntil { self.voice.frames("req").count == 3 }
        XCTAssertEqual(voice.sessions.count, 1)
        session.send(2, [("res", 3, ["c": 200], Data("ok".utf8))])
        try await assertAnswers(next, 200, "ok")
    }
    
    func testWithoutAnyAnswerTheNextRequestAsksForTheKeysAgain() async throws {
        link = makeLink(doubt: .milliseconds(50))
        let first = get()
        await waitUntil { self.voice.sent.count == 1 }
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 200], Data())])
        _ = try await first.value
        
        await assertFails(get(timeout: 0.1), .timedOut)
        let next = get()
        await waitUntil { self.voice.sessions.count == 2 }
        XCTAssertEqual(voice.sent.last?.refreshingKeys, true)
        next.cancel()
    }
    
    func testASilentCallEndsAndTheNextOneAsksForTheKeysAgain() async throws {
        link = makeLink(silence: .milliseconds(200))
        let (transport, events, session, _) = try await openCall()
        for number in 1...3 {
            try await transport.send(.ping)
            try await Task.sleep(for: .milliseconds(100))
            session.send(number, [("text", 1, [:], Data(#"{"type":"pong"}"#.utf8))])
        }
        await waitUntil { events.value.count == 4 }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(events.value, [.connected, .message(.pong), .message(.pong), .message(.pong)], "nothing was asked meanwhile")
        
        try await transport.send(.ping)
        await waitUntil { events.value.count == 5 }
        XCTAssertEqual(events.value.last, .disconnected("NSURLErrorDomain -1005"))
        _ = connect()
        await waitUntil { self.voice.sessions.count == 2 }
        XCTAssertEqual(voice.sent.last?.refreshingKeys, true)
    }
    
    func testAnUnansweredRequestLeavesTheCallAlone() async throws {
        link = makeLink(doubt: .zero)
        let (transport, events, _, _) = try await openCall()
        await assertFails(get(timeout: 0.1), .timedOut)
        try await transport.send(.ping)
        await waitUntil { !self.voice.frames("text").isEmpty }
        XCTAssertEqual(events.value, [.connected])
        XCTAssertEqual(voice.sessions.count, 1)
    }
    
    func testAnAnswerThatDoesNotOpenIsIgnored() async throws {
        let answer = get()
        await waitUntil { self.voice.sent.count == 1 }
        let session = try XCTUnwrap(voice.lastSession)
        session.send(0, [("res", 1, ["c": 200], Data("forged".utf8))], key: SymmetricKey(size: .bits256))
        session.send(0, [("res", 1, ["c": 200], Data("real".utf8))])
        try await assertAnswers(answer, 200, "real")
    }
    
    func testOnlyVoiceIsRead() async throws {
        let answer = get()
        await waitUntil { self.voice.sent.count == 1 }
        let session = try XCTUnwrap(voice.lastSession)
        session.send(0, [("res", 1, ["c": 200], Data("mallory's".utf8))], from: "@mallory:example.com")
        session.gone(from: "@mallory:example.com")
        session.send(0, [("res", 1, ["c": 200], Data("real".utf8))])
        try await assertAnswers(answer, 200, "real")
    }
    
    // MARK: - Failed messages
    
    func testAFailedMessageIsSentAgainWithTheSameNumber() async throws {
        voice.failures = 2
        let answer = get()
        await waitUntil { self.voice.sent.count == 1 }
        XCTAssertEqual(voice.attempts, 3)
        XCTAssertEqual(voice.sent[0].object["n"] as? Int, 0)
        XCTAssertTrue(voice.sent[0].refreshingKeys)
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 200], Data("ok".utf8))])
        try await assertAnswers(answer, 200, "ok")
    }
    
    func testAMessageThatNeverLeavesFailsTheSession() async throws {
        voice.failures = 3
        await assertFails(get(), .networkConnectionLost)
        XCTAssertTrue(voice.sent.isEmpty)
        let next = get()
        await waitUntil { self.voice.sent.count == 1 }
        XCTAssertNotNil(voice.sent[0].object["key"])
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 200], Data("ok".utf8))])
        try await assertAnswers(next, 200, "ok")
    }
    
    func testGoneFailsTheRequestsAndTheCall() async throws {
        let (_, events, session, _) = try await openCall()
        let request = get()
        await waitUntil { self.voice.frames("req").count == 1 }
        session.gone()
        await assertFails(request, .networkConnectionLost)
        await waitUntil { events.value.count == 2 }
        guard case .disconnected = events.value.last else { return XCTFail("still connected") }
        
        let next = get()
        await waitUntil { self.voice.sessions.count == 2 }
        session.gone()
        try XCTUnwrap(voice.lastSession).send(0, [("res", 1, ["c": 200], Data("ok".utf8))])
        try await assertAnswers(next, 200, "ok")
    }
    
    func testAMessageLostForGoodEndsTheSession() async throws {
        link = makeLink(gap: .milliseconds(100))
        let (_, events, session, id) = try await openCall()
        session.send(2, [("text", id, [:], Data(#"{"type":"pong"}"#.utf8))])
        await waitUntil { events.value.count == 2 }
        guard case .disconnected = events.value.last else { return XCTFail("still connected") }
        await waitUntil { self.voice.frames("close").map(\.id) == [id] }
        
        let next = get()
        await waitUntil { self.voice.sessions.count == 2 }
        next.cancel()
    }
    
    // MARK: - Without a network
    
    private func cutNetwork() async {
        voice.failures = .max
        network.change(isOnline: false)
        try? await Task.sleep(for: .milliseconds(50))
    }
    
    private func restoreNetwork() {
        voice.failures = 0
        network.change(isOnline: true)
    }
    
    func testWithoutANetworkNothingIsGivenUpAndItsReturnSendsAtOnce() async throws {
        let (transport, events, session, id) = try await openCall()
        await cutNetwork()
        try await transport.send(.utterance("Bonjour"))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(events.value, [.connected])
        XCTAssertTrue(voice.frames("text").isEmpty)
        
        restoreNetwork()
        await waitUntil { self.voice.frames("text").count == 1 }
        XCTAssertEqual(voice.sent.last?.refreshingKeys, false, "the devices of Voice are the same")
        session.send(1, [("text", id, [:], Data(#"{"type":"pong"}"#.utf8))])
        await waitUntil { events.value == [.connected, .message(.pong)] }
        XCTAssertEqual(voice.sessions.count, 1)
    }
    
    func testANetworkThatComesBackDuringATryCountsForNothing() async throws {
        let (transport, events, _, _) = try await openCall()
        await cutNetwork()
        voice.holds = true
        try await transport.send(.ping)
        await waitUntil { self.voice.held == 1 }
        network.change(isOnline: true)
        try await Task.sleep(for: .milliseconds(50))
        voice.failures = 3
        voice.holds = false
        await waitUntil { self.voice.frames("text").count == 1 }
        XCTAssertEqual(events.value, [.connected])
    }
    
    func testWithoutNewsOfTheNetworkMessagesAreStillTried() async throws {
        link = makeLink(offlineRetry: .milliseconds(20))
        let (transport, _, _, _) = try await openCall()
        await cutNetwork()
        try await transport.send(.ping)
        try await Task.sleep(for: .milliseconds(100))
        voice.failures = 0
        await waitUntil { self.voice.frames("text").count == 1 }
    }
    
    func testTheSoundOfARequestGivenUpDoesNotHoldBackTheSentence() async throws {
        let (transport, events, _, _) = try await openCall()
        await cutNetwork()
        var request = try VoiceHTTP.request(XCTUnwrap(URL(string: "https://voice.leveragers.com/voice/upload?topic=!r:x")), method: "POST", timeout: 0.1)
        request.httpBody = Data(count: 256_000)
        let fetch = link.fetch
        await assertFails(Task { [request] in try await fetch(request) }, .timedOut)
        try await transport.send(.utterance("Bonjour"))
        
        restoreNetwork()
        await waitUntil { self.voice.frames("text").count == 1 }
        XCTAssertTrue(voice.frames("req").isEmpty)
        XCTAssertTrue(voice.frames("data").isEmpty)
        XCTAssertTrue(voice.sent.allSatisfy { $0.size < 1000 })
        await waitUntil { self.voice.sent.compactMap { $0.object["n"] as? Int }.sorted() == Array(0..<self.voice.sent.count) }
        XCTAssertEqual(voice.frames("close").count, 1)
        XCTAssertEqual(events.value, [.connected])
    }
    
    func testTheLastWordsOfACallAreKept() async throws {
        let (transport, _, _, id) = try await openCall()
        voice.failures = 1
        try await transport.send(.resync)
        transport.close()
        await waitUntil { self.voice.frames("close").map(\.id) == [id] && self.voice.frames("text").count == 1 }
    }
    
    func testAfterHangingUpWithoutANetworkNothingIsTriedForever() async throws {
        let (transport, _, _, _) = try await openCall()
        await cutNetwork()
        transport.close()
        try await Task.sleep(for: .milliseconds(100))
        let attempts = voice.attempts
        XCTAssertEqual(attempts, 4, "the opening, then three tries")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(voice.attempts, attempts)
    }
    
    func testVoiceIsNotSilentWithoutANetwork() async throws {
        link = makeLink(silence: .milliseconds(150))
        let (transport, events, _, _) = try await openCall()
        try await transport.send(.ping)
        await cutNetwork()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(events.value, [.connected])
        
        restoreNetwork()
        await waitUntil { events.value.count == 2 }
        XCTAssertEqual(events.value.last, .disconnected("NSURLErrorDomain -1005"), "still no answer")
    }
    
    func testAnEndlessAbsenceEndsTheCall() async throws {
        link = makeLink(absence: .milliseconds(150))
        let (transport, events, _, _) = try await openCall()
        await cutNetwork()
        try await transport.send(.ping)
        await waitUntil { events.value.count == 2 }
        XCTAssertEqual(events.value.last, .disconnected("NSURLErrorDomain -1005"))
    }
    
    // MARK: - The call
    
    func testACall() async throws {
        let (transport, events, session, id) = try await openCall()
        XCTAssertEqual(voice.frames("open").first?.object as NSDictionary?, ["t": "open", "id": id, "a": "Bearer T", "p": "?topic=!r:x&device_id=ios&lang=fr&voice=female&audio=opus"])
        try await transport.send(.ping)
        let sound = Data((0..<60000).map { UInt8(truncatingIfNeeded: $0) })
        try await transport.send(.audioChunk(sound))
        await waitUntil { self.voice.frames("data").count == 3 }
        XCTAssertEqual(voice.frames("text").first?.object["d"] as? String, #"{"type":"ping"}"#)
        let pieces = voice.orderedFrames.filter { $0.object["t"] as? String == "data" }
        XCTAssertEqual(pieces.map { $0.object["more"] as? Bool }, [true, true, nil])
        XCTAssertEqual(pieces.reduce(Data()) { $0 + (Data(base64Encoded: $1.object["d"] as? String ?? "") ?? Data()) }, sound)
        
        session.send(1, [("text", id, [:], Data(#"{"type":"pong"}"#.utf8)),
                         ("data", id, ["more": true], Data([1, 2])), ("data", id, [:], Data([3])), ("data", id, [:], Data([4]))])
        session.send(2, [("close", id, ["c": 1000], Data())])
        await waitUntil { events.value.count == 5 }
        XCTAssertEqual(events.value, [.connected, .message(.pong), .audio(Data([1, 2, 3])), .audio(Data([4])), .disconnected("closed 1000")])
        do {
            try await transport.send(.ping)
            XCTFail("sent after the end")
        } catch { }
        XCTAssertTrue(voice.frames("close").isEmpty)
    }
    
    func testARefusedCall() async throws {
        let (_, events) = connect()
        await waitUntil { self.voice.frames("open").count == 1 }
        try XCTUnwrap(voice.lastSession).send(0, [("refused", 1, ["c": 403], Data())])
        await waitUntil { events.value == [.rejected(httpStatus: 403)] }
    }
    
    func testHangingUpClosesTheCallOnce() async throws {
        let (transport, _, _, id) = try await openCall()
        transport.close()
        transport.close()
        await waitUntil { !self.voice.frames("close").isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(voice.frames("close").map(\.id), [id])
    }
    
    func testNothingIsReadOnceTheLinkIsDropped() async {
        XCTAssertNotNil(link)
        XCTAssertTrue(voice.isListenedTo)
        link = makeLink()
        await waitUntil { self.voice.endedStreams == 1 }
    }
}

private final class FakeNetwork: MatrixVoiceNetwork, @unchecked Sendable {
    private let streams = Box<[AsyncStream<Bool>.Continuation]>([])
    
    func change(isOnline: Bool) {
        streams.value.forEach { $0.yield(isOnline) }
    }
    
    func changes() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        streams.change { $0.append(continuation) }
        return stream
    }
}

/// The Matrix side, with Voice at the other end.
private final class FakeVoice: MatrixVoiceChannel, @unchecked Sendable {
    static let account = "@voice:chat.example.com"
    
    struct Message {
        let account: String
        let refreshingKeys: Bool
        let size: Int
        let object: [String: Any]
        
        var session: String {
            object["s"] as? String ?? ""
        }
        
        var frames: [[String: Any]] {
            object["f"] as? [[String: Any]] ?? []
        }
    }
    
    struct Frame {
        let object: [String: Any]
        var id: Int {
            object["id"] as? Int ?? 0
        }
    }
    
    /// Voice's side of a session.
    struct Session {
        let voice: FakeVoice
        let name: String
        let key: SymmetricKey
        
        func send(_ number: Int, _ frames: [(t: String, id: Int, more: [String: Any], bytes: Data)], key: SymmetricKey? = nil, from sender: String = account) {
            let list = frames.map { frame in
                ["t": frame.t, "id": frame.id, "len": frame.bytes.count].merging(frame.more) { $1 }
            }
            guard let json = try? JSONSerialization.data(withJSONObject: list) else { return XCTFail("message") }
            let plain = Data([0, 0, UInt8(json.count >> 8), UInt8(json.count & 255)]) + json + frames.reduce(Data()) { $0 + $1.bytes }
            guard let sealed = try? AES.GCM.seal(plain, using: key ?? self.key, authenticating: Data("\(name):\(number)".utf8)).combined else { return XCTFail("seal") }
            voice.deliver(#"{"v":1,"s":"\#(name)","n":\#(number),"x":"\#(sealed.base64EncodedString())"}"#, from: sender)
        }
        
        func gone(from sender: String = account) {
            voice.deliver(#"{"v":1,"s":"\#(name)","gone":true}"#, from: sender)
        }
    }
    
    private struct State {
        var messages: [Message] = []
        var attempts = 0
        var failures = 0
        var holds = false
        var held = 0
        var mostHeld = 0
        var streams: [AsyncStream<MatrixVoiceMessage>.Continuation] = []
        var endedStreams = 0
    }
    
    private let state = Box(State())
    
    /// The messages that have left, in the order they did.
    var sent: [Message] {
        state.value.messages
    }
    
    var attempts: Int {
        state.value.attempts
    }
    
    var held: Int {
        state.value.held
    }
    
    var mostHeld: Int {
        state.value.mostHeld
    }
    
    var isListenedTo: Bool {
        !state.value.streams.isEmpty
    }
    
    var endedStreams: Int {
        state.value.endedStreams
    }
    
    /// How many of the next messages fail to leave.
    var failures: Int {
        get { state.value.failures }
        set { state.change { $0.failures = newValue } }
    }
    
    /// Whether messages wait before they leave.
    var holds: Bool {
        get { state.value.holds }
        set { state.change { $0.holds = newValue } }
    }
    
    var orderedFrames: [Frame] {
        sent.sorted { ($0.object["n"] as? Int ?? 0) < ($1.object["n"] as? Int ?? 0) }.flatMap(\.frames).map(Frame.init)
    }
    
    func frames(_ kind: String) -> [Frame] {
        sent.flatMap(\.frames).filter { $0["t"] as? String == kind }.map(Frame.init)
    }
    
    var sessions: [Session] {
        sent.compactMap { message in
            (message.object["key"] as? String).flatMap { Data(base64Encoded: $0) }
                .map { Session(voice: self, name: message.session, key: SymmetricKey(data: $0)) }
        }
    }
    
    var lastSession: Session? {
        sessions.last
    }
    
    func deliver(_ content: String, from sender: String) {
        state.value.streams.forEach { $0.yield(MatrixVoiceMessage(sender: sender, content: content)) }
    }
    
    func send(_ content: String, to account: String, refreshingKeys: Bool) async throws {
        state.change {
            $0.attempts += 1
            $0.held += 1
            $0.mostHeld = max($0.mostHeld, $0.held)
        }
        defer { state.change { $0.held -= 1 } }
        while holds {
            try await Task.sleep(for: .milliseconds(5))
        }
        
        let data = Data(content.utf8)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var fails = false
        state.change {
            fails = $0.failures > 0
            if fails {
                $0.failures -= 1
            } else {
                $0.messages.append(Message(account: account, refreshingKeys: refreshingKeys, size: data.count, object: object))
            }
        }
        if fails {
            throw URLError(.cannotConnectToHost)
        }
    }
    
    func messages() -> AsyncStream<MatrixVoiceMessage> {
        let (stream, continuation) = AsyncStream<MatrixVoiceMessage>.makeStream()
        continuation.onTermination = { [state] _ in state.change { $0.endedStreams += 1 } }
        state.change { $0.streams.append(continuation) }
        return stream
    }
}
