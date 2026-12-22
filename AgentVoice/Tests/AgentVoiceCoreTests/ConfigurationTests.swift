@testable import AgentVoiceCore
import XCTest

final class VoiceJSONValidationTests: XCTestCase {
    private func parse(_ json: String, allowLocalhost: Bool = false) throws -> VoiceServerConfiguration {
        try VoiceServerConfiguration(fileData: Data(json.utf8), allowLocalhost: allowLocalhost)
    }
    
    private func assertRefused(_ json: String, _ expected: VoiceServerConfiguration.ValidationError,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(json), file: file, line: line) {
            XCTAssertEqual($0 as? VoiceServerConfiguration.ValidationError, expected, file: file, line: line)
        }
    }
    
    func testGoodFile() throws {
        let c = try parse(#"{"v":1,"server":"https://voice.example.com/voice","auth":"https://sign-in.leveragers.com","ios":{"min_build":0,"recommended_build":0,"update_url":"https://x"}}"#)
        XCTAssertEqual(c.server.absoluteString, "https://voice.example.com/voice")
        XCTAssertEqual(c.auth.absoluteString, "https://sign-in.leveragers.com")
        XCTAssertNoThrow(try parse(#"{"v":1,"server":"https://calls.leveragers.com","auth":"https://sign-in.leveragers.com"}"#))
    }
    
    func testWrongVersion() {
        assertRefused(#"{"v":2,"server":"https://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .wrongVersion)
        assertRefused(#"{"v":"1","server":"https://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .wrongVersion)
        assertRefused(#"{"v":true,"server":"https://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .wrongVersion)
        assertRefused(#"{"server":"https://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .wrongVersion)
    }
    
    func testHTTPRefused() {
        assertRefused(#"{"v":1,"server":"http://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice","auth":"http://sign-in.leveragers.com"}"#, .insecureAuth)
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice?token=x","auth":"https://sign-in.leveragers.com"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"https://u:p@a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#, .insecureServer)
    }
    
    func testForeignHostsRefused() {
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice","auth":"https://auth.evil.com"}"#, .foreignAuthHost)
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice","auth":"https://leveragers.com"}"#, .foreignAuthHost)
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice","auth":"https://auth.example.com"}"#, .foreignAuthHost)
        assertRefused(#"{"v":1,"server":"https://a.example.com/voice","auth":"https://evilleveragers.com"}"#, .foreignAuthHost)
    }
    
    func testUnreadable() {
        assertRefused("not json", .unreadable)
        assertRefused(#"{"v":1,"auth":"https://sign-in.leveragers.com"}"#, .unreadable)
    }
    
    func testLocalhostOnlyWithDebugFlag() throws {
        let json = #"{"v":1,"server":"http://localhost:8790/voice","auth":"http://127.0.0.1:8080"}"#
        XCTAssertThrowsError(try parse(json))
        XCTAssertNoThrow(try parse(json, allowLocalhost: true))
    }
}

final class RequestBuildingTests: XCTestCase {
    private func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }
    
    func testWebSocketURL() {
        let url = testConfiguration.webSocketURL(roomID: "!abc:example.com", language: .en,
                                                 voice: .male, streamASR: true, resume: true)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "voice.example.com")
        XCTAssertEqual(url.path(percentEncoded: false), "/voice/")
        XCTAssertEqual(query(url), ["topic": "!abc:example.com", "device_id": "ios",
                                    "lang": "en", "voice": "male", "asr": "stream", "resume": "1"])
        let plain = testConfiguration.webSocketURL(roomID: "!r:x", language: .fr, voice: .female, streamASR: false, resume: false)
        XCTAssertEqual(query(plain)["voice"], "female")
        XCTAssertNil(query(plain)["asr"])
        XCTAssertNil(query(plain)["resume"])
    }
    
    func testWebSocketRequestCarriesBearerAndNoTokenInURL() throws {
        let url = testConfiguration.webSocketURL(roomID: "!r:x", language: .fr, voice: .female, streamASR: false, resume: false)
        let req = webSocketRequest(url: url, token: "secret-token")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        XCTAssertFalse(try XCTUnwrap(req.url?.absoluteString.contains("secret-token")))
        XCTAssertFalse(try XCTUnwrap(req.url?.absoluteString.contains("token=")))
    }
    
    func testHTTPRoutes() {
        let c = testConfiguration
        XCTAssertEqual(c.topicsURL.absoluteString, "https://voice.example.com/voice/topics")
        XCTAssertEqual(c.eouURL.absoluteString, "https://voice.example.com/voice/eou")
        let prewarm = c.prewarmURL(roomID: "!r:x", language: .fr, voice: .male)
        XCTAssertEqual(prewarm.path, "/voice/prewarm")
        XCTAssertEqual(query(prewarm), ["topic": "!r:x", "lang": "fr", "voice": "male"])
        let upload = c.uploadURL(roomID: "!r:x")
        XCTAssertEqual(upload.path, "/voice/upload")
        XCTAssertEqual(query(upload), ["topic": "!r:x"])
        let attachment = c.attachmentURL(roomID: "!r:x", path: "/inbox/a b.pdf", inline: true)
        XCTAssertEqual(attachment.path, "/voice/attachment")
        XCTAssertEqual(query(attachment), ["topic": "!r:x", "path": "/inbox/a b.pdf", "inline": "1"])
        for url in [c.topicsURL, c.eouURL, prewarm, upload, attachment] {
            XCTAssertFalse(url.absoluteString.contains("token"), url.absoluteString)
        }
    }
    
    func testServerWithTrailingSlash() throws {
        let c = try VoiceServerConfiguration(server: XCTUnwrap(URL(string: "https://a.example.com/voice/")),
                                             auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")))
        XCTAssertEqual(c.topicsURL.absoluteString, "https://a.example.com/voice/topics")
    }
    
    func testAuthorizedRequest() {
        let req = VoiceHTTP.authorizedRequest(testConfiguration.topicsURL, token: "T", method: "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        XCTAssertEqual(req.httpMethod, "POST")
    }
    
    func testStatusMapping() {
        XCTAssertNil(VoiceHTTP.error(forStatus: 200))
        XCTAssertEqual(VoiceHTTP.error(forStatus: 401), .signInRequired)
        XCTAssertEqual(VoiceHTTP.error(forStatus: 403), .forbidden)
        XCTAssertEqual(VoiceHTTP.error(forStatus: 502), .server(status: 502))
        XCTAssertEqual(VoiceHTTP.error(for: URLError(.cannotFindHost)), .noNetwork)
        XCTAssertEqual(VoiceRequestError.noNetwork.message, tr("Pas de connexion au serveur", "No connection to the server", "Sin conexión con el servidor"))
    }
    
    func testMultipartBody() {
        let body = String(decoding: VoiceHTTP.multipartBody(boundary: "B", fileName: "a\"b.txt", mimeType: "text/plain",
                                                            data: Data("hi".utf8)), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"a_b.txt\""))
        XCTAssertTrue(body.hasSuffix("\r\n--B--\r\n"))
    }
}

final class FrontDoorTests: XCTestCase {
    private let good = #"{"v":1,"server":"https://voice.example.com/voice","auth":"https://sign-in.leveragers.com"}"#
    
    func testRefreshKeepsGoodFile() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        fake.enqueue(status: 200, json: good)
        let door = try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), store: store, fetch: fake.fetch)
        let config = await door.refresh()
        XCTAssertEqual(config, testConfiguration)
        XCTAssertEqual(fake.requests.first?.url?.absoluteString, "https://login.leveragers.com/app/voice.json")
        XCTAssertEqual(try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), store: store).current, testConfiguration)
        fake.enqueue(error: URLError(.notConnectedToInternet))
        let offline = await door.refresh()
        XCTAssertEqual(offline, testConfiguration)
    }
    
    func testMissingOrInvalidFileMeansUnavailable() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        let door = try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), store: store, fetch: fake.fetch)
        fake.enqueue(status: 200, json: good)
        _ = await door.refresh()
        fake.enqueue(status: 404, json: "")
        let missing = await door.refresh()
        XCTAssertNil(missing)
        XCTAssertNil(door.current)
        fake.enqueue(status: 200, json: #"{"v":1,"server":"http://a.example.com/voice","auth":"https://sign-in.leveragers.com"}"#)
        let invalid = await door.refresh()
        XCTAssertNil(invalid)
    }
    
    func testServerErrorKeepsLastGoodFile() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        let door = try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), store: store, fetch: fake.fetch)
        fake.enqueue(status: 200, json: good)
        _ = await door.refresh()
        for status in [500, 502, 503, 403, 429] {
            fake.enqueue(status: status, json: "")
            let kept = await door.refresh()
            XCTAssertEqual(kept, testConfiguration, "status \(status)")
        }
        XCTAssertEqual(try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), store: store).current, testConfiguration)
        fake.enqueue(status: 410, json: "")
        let gone = await door.refresh()
        XCTAssertNil(gone)
        XCTAssertNil(door.current)
    }
}

final class TopicsTests: XCTestCase {
    private let body = #"{"topics":[{"label":"!a:example.com","chat_id":"!a:example.com","name":"General","agent":"atlas","lastTs":1733300000000},{"label":"!b:example.com","chat_id":"!b:example.com","name":"Ops","agent":"nova","iconKind":"emoji","icon":"🚀","lastTs":0},{"name":"broken"}]}"#
    
    func testDecodeList() throws {
        let list = try VoiceTopic.decodeList(Data(body.utf8))
        XCTAssertEqual(list.map(\.roomID), ["!a:example.com", "!b:example.com"])
        XCTAssertEqual(list[0].name, "General")
        XCTAssertEqual(list[0].agentID, "atlas")
        XCTAssertEqual(list[0].lastActivityAt, Date(timeIntervalSince1970: 1_733_300_000))
        XCTAssertNil(list[1].lastActivityAt)
        XCTAssertEqual(list[1].icon, "🚀")
    }
    
    @MainActor
    func testFetchedOnceWithBearer() async throws {
        let fake = FakeFetch()
        let json = body
        fake.handler = { _ in (200, Data(json.utf8)) }
        let tokens = FakeTokens(["T1"])
        let client = VoiceTopicsClient(configuration: testConfiguration, tokens: tokens, fetch: fake.fetch)
        let first = try await client.topics()
        let second = try await client.topics()
        XCTAssertEqual(first, second)
        XCTAssertEqual(fake.requests.count, 1)
        XCTAssertEqual(fake.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer T1")
        XCTAssertEqual(fake.requests[0].url, testConfiguration.topicsURL)
        XCTAssertTrue(client.isCallable(roomID: "!b:example.com"))
        XCTAssertFalse(client.isCallable(roomID: "!z:x"))
    }
    
    @MainActor
    func testErrors() async {
        let fake = FakeFetch()
        let tokens = FakeTokens()
        let client = VoiceTopicsClient(configuration: testConfiguration, tokens: tokens, fetch: fake.fetch)
        fake.enqueue(status: 401, json: "{}")
        await assertThrows(VoiceRequestError.signInRequired) { _ = try await client.topics() }
        XCTAssertEqual(tokens.rejected, 1)
        fake.enqueue(status: 403, json: "{}")
        await assertThrows(VoiceRequestError.forbidden) { _ = try await client.topics() }
        fake.enqueue(error: URLError(.cannotFindHost))
        await assertThrows(VoiceRequestError.noNetwork) { _ = try await client.topics() }
        tokens.error = VoiceAuthError.signInRequired
        await assertThrows(VoiceRequestError.signInRequired) { _ = try await client.topics() }
    }
}
