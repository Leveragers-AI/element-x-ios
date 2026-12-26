@testable import AgentVoiceCore
import XCTest

@MainActor
final class MatrixVoiceTokensTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var requests = 0
    
    private func makeTokens(lifetime: TimeInterval = 300) -> MatrixVoiceTokens {
        MatrixVoiceTokens(now: { [unowned self] in now }) { [unowned self] in
            requests += 1
            return MatrixVoiceTokens.Token(value: "tok-\(requests)", lifetime: lifetime)
        }
    }
    
    func testKeptUntilOneMinuteBeforeItsEnd() async throws {
        let tokens = makeTokens(lifetime: 300)
        let first = try await tokens.accessToken()
        now += 239
        let reused = try await tokens.accessToken()
        XCTAssertEqual([first, reused], ["tok-1", "tok-1"])
        XCTAssertEqual(requests, 1)
        now += 1
        let renewed = try await tokens.accessToken()
        XCTAssertEqual(renewed, "tok-2", "60 s left: a new one")
        XCTAssertEqual(requests, 2)
    }
    
    func testSimultaneousCallersShareOneRequest() async throws {
        let gate = AsyncStream.makeStream(of: Void.self)
        let tokens = MatrixVoiceTokens { [unowned self] in
            requests += 1
            for await _ in gate.stream {
                break
            }
            return MatrixVoiceTokens.Token(value: "tok-\(requests)", lifetime: 300)
        }
        let callers = (0..<5).map { _ in Task { try await tokens.accessToken() } }
        await waitUntil { self.requests == 1 }
        gate.continuation.finish()
        for caller in callers {
            let token = try await caller.value
            XCTAssertEqual(token, "tok-1")
        }
        XCTAssertEqual(requests, 1)
    }
    
    func testAFailedRequestIsNotKept() async throws {
        let tokens = MatrixVoiceTokens { [unowned self] in
            requests += 1
            if requests == 1 {
                throw URLError(.notConnectedToInternet)
            }
            return MatrixVoiceTokens.Token(value: "tok-\(requests)", lifetime: 300)
        }
        await assertThrows(URLError(.notConnectedToInternet)) { _ = try await tokens.accessToken() }
        let token = try await tokens.accessToken()
        XCTAssertEqual(token, "tok-2")
    }
    
    func testARefusedTokenIsDropped() async throws {
        let tokens = makeTokens()
        let refused = try await tokens.accessToken()
        tokens.tokenRejected(refused)
        let fresh = try await tokens.accessToken()
        XCTAssertEqual(fresh, "tok-2")
        tokens.tokenRejected(refused)
        let kept = try await tokens.accessToken()
        XCTAssertEqual(kept, "tok-2", "the late refusal of the old one leaves the new one")
        XCTAssertEqual(requests, 2)
    }
}

@MainActor
final class RetryAfterRefusalTests: XCTestCase {
    private let request = VoiceHTTP.request(testConfiguration.topicsURL)
    
    private func bearers(_ fake: FakeFetch) -> [String?] {
        fake.requests.map { $0.value(forHTTPHeaderField: "Authorization") }
    }
    
    func testRefusedOnceSendsOnceMoreWithANewToken() async throws {
        let fake = FakeFetch()
        fake.enqueue(status: 401, json: "{}")
        fake.enqueue(status: 200, json: "ok")
        let tokens = FakeTokens(["tok-1", "tok-2"])
        let data = try await VoiceHTTP.load(request, with: tokens, fetch: fake.fetch)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "ok")
        XCTAssertEqual(bearers(fake), ["Bearer tok-1", "Bearer tok-2"])
        XCTAssertEqual(tokens.rejected, ["tok-1"])
        XCTAssertTrue(fake.requests.allSatisfy { $0.url?.absoluteString.contains("tok-") == false })
    }
    
    func testRefusedTwiceIsNoAccessAndStops() async {
        let fake = FakeFetch()
        fake.handler = { _ in (401, Data()) }
        let tokens = FakeTokens(["tok-1", "tok-2", "tok-3"])
        await assertThrows(VoiceRequestError.forbidden) { _ = try await VoiceHTTP.load(self.request, with: tokens, fetch: fake.fetch) }
        XCTAssertEqual(bearers(fake), ["Bearer tok-1", "Bearer tok-2"])
        XCTAssertEqual(tokens.rejected, ["tok-1", "tok-2"])
        XCTAssertEqual(VoiceRequestError.forbidden.message,
                       tr("Ce compte n'a pas accès aux agents.", "This account has no access to the agents.", "Esta cuenta no tiene acceso a los agentes."))
    }
    
    func testForbiddenIsNotRetried() async {
        let fake = FakeFetch()
        fake.handler = { _ in (403, Data()) }
        let tokens = FakeTokens()
        await assertThrows(VoiceRequestError.forbidden) { _ = try await VoiceHTTP.load(self.request, with: tokens, fetch: fake.fetch) }
        XCTAssertEqual(fake.requests.count, 1)
        XCTAssertEqual(tokens.rejected, [])
    }
    
    func testNoTokenMeansNoRequest() async {
        let fake = FakeFetch()
        let tokens = FakeTokens()
        tokens.error = URLError(.notConnectedToInternet)
        await assertThrows(VoiceRequestError.noNetwork) { _ = try await VoiceHTTP.load(self.request, with: tokens, fetch: fake.fetch) }
        XCTAssertTrue(fake.requests.isEmpty)
    }
    
    func testEndOfTurnAlsoTriesOnceMore() async {
        let fake = FakeFetch()
        fake.enqueue(status: 401, json: "{}")
        fake.enqueue(status: 200, json: #"{"prob":0.75,"finalize":true,"ms":12}"#)
        let tokens = FakeTokens(["tok-1", "tok-2"])
        let detector = EndOfTurnDetector(url: testConfiguration.eouURL, tokens: tokens, fetch: fake.fetch)
        let probability = await detector.endOfTurnProbability(int16: [0, 1, 2])
        XCTAssertEqual(probability, 0.75)
        XCTAssertEqual(bearers(fake), ["Bearer tok-1", "Bearer tok-2"])
        XCTAssertEqual(fake.requests.last?.httpBody?.count, 6)
        
        fake.handler = { _ in (401, Data()) }
        let refused = await detector.endOfTurnProbability(int16: [0])
        XCTAssertNil(refused)
        XCTAssertEqual(fake.requests.count, 4)
    }
}

func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                        _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? E, expected, file: file, line: line)
    }
}
