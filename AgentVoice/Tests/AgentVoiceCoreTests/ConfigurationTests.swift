@testable import AgentVoiceCore
import XCTest

final class VoiceFileValidationTests: XCTestCase {
    private func parse(_ json: String, allowLocalhost: Bool = false) throws -> VoiceServerConfiguration {
        try VoiceServerConfiguration(fileData: Data(json.utf8), chatServer: "chat.example.com", allowLocalhost: allowLocalhost)
    }
    
    private func assertRefused(_ json: String, _ expected: VoiceServerConfiguration.ValidationError,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(json), file: file, line: line) {
            XCTAssertEqual($0 as? VoiceServerConfiguration.ValidationError, expected, file: file, line: line)
        }
    }
    
    func testGoodFile() throws {
        let c = try parse(#"{"v":1,"server":"https://voice.leveragers.com/voice"}"#)
        XCTAssertEqual(c.server.absoluteString, "https://voice.leveragers.com/voice")
        XCTAssertNoThrow(try parse(#"{"v":1,"server":"https://calls.eu.leveragers.com"}"#))
        XCTAssertNoThrow(try parse(#"{"v":1,"server":"https://calls.leveragers.com:8443/voice"}"#))
    }
    
    func testWrongVersion() {
        assertRefused(#"{"v":2,"server":"https://voice.leveragers.com/voice"}"#, .wrongVersion)
        assertRefused(#"{"v":"1","server":"https://voice.leveragers.com/voice"}"#, .wrongVersion)
        assertRefused(#"{"v":true,"server":"https://voice.leveragers.com/voice"}"#, .wrongVersion)
        assertRefused(#"{"server":"https://voice.leveragers.com/voice"}"#, .wrongVersion)
    }
    
    func testOnlyPlainHTTPS() {
        assertRefused(#"{"v":1,"server":"http://voice.leveragers.com/voice"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"wss://voice.leveragers.com/voice"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"https://voice.leveragers.com/voice?token=x"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"https://u:p@voice.leveragers.com/voice"}"#, .insecureServer)
        assertRefused(#"{"v":1,"server":"https://voice.leveragers.com@evil.com/voice"}"#, .insecureServer)
    }
    
    func testOnlyOurHosts() {
        for host in ["evil.com", "voice.example.com", "evilleveragers.com", "voice.leveragers.com.evil.com", "leveragers.com", "leveragers.com.",
                     "voice.leveragers.com%0A", "evil.com%2F.leveragers.com", "127.0.0.1", "localhost"] {
            assertRefused(#"{"v":1,"server":"https://\#(host)/voice"}"#, .foreignServerHost)
        }
    }
    
    func testOneMoreDomainForABuild() throws {
        let domains = VoiceServerConfiguration.domains(adding: "calls.example")
        for (host, accepted) in [("one.calls.example", true), ("voice.leveragers.com", true), ("calls.example", false), ("evilcalls.example", false),
                                 ("one.calls.example.evil.com", false)] {
            XCTAssertEqual(try VoiceServerConfiguration.isAccepted(XCTUnwrap(URL(string: "https://\(host)/voice")), domains: domains), accepted, host)
        }
        XCTAssertEqual(VoiceServerConfiguration.domains(adding: ""), ["leveragers.com"])
        XCTAssertEqual(VoiceServerConfiguration.domains(adding: nil), ["leveragers.com"])
    }
    
    func testAccountOfTheSameChatServer() throws {
        func file(_ account: String) -> String { #"{"v":1,"server":"https://voice.leveragers.com/voice","account":\#(account)}"# }
        XCTAssertNil(try parse(#"{"v":1,"server":"https://voice.leveragers.com/voice"}"#).account)
        XCTAssertEqual(try parse(file(#""@voice:chat.example.com""#)).account, "@voice:chat.example.com")
        for account in [#""@voice:evil.com""#, #""@voice:chat.example.com.evil.com""#, #""@voice:chatXexample.com""#, #""@voice:evil.com:chat.example.com""#,
                        #""@:chat.example.com""#, #""voice:chat.example.com""#, #""@voice:chat.example.com\n""#, #""""#, "1", "null"] {
            assertRefused(file(account), .foreignAccount)
        }
    }
    
    func testUnreadable() {
        assertRefused("not json", .unreadable)
        assertRefused(#"{"v":1}"#, .unreadable)
    }
    
    func testLocalhostOnlyWithDebugFlag() throws {
        let json = #"{"v":1,"server":"http://localhost:8790/voice"}"#
        XCTAssertThrowsError(try parse(json))
        XCTAssertNoThrow(try parse(json, allowLocalhost: true))
        XCTAssertThrowsError(try parse(#"{"v":1,"server":"https://evil.com/voice"}"#, allowLocalhost: true))
    }
}

final class RequestBuildingTests: XCTestCase {
    private func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }
    
    func testWebSocketURL() {
        let url = testConfiguration.webSocketURL(roomID: "!abc:example.com", language: .en,
                                                 streamASR: true, resume: true)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "voice.leveragers.com")
        XCTAssertEqual(url.path(percentEncoded: false), "/voice/")
        XCTAssertEqual(query(url), ["topic": "!abc:example.com", "device_id": "ios",
                                    "lang": "en", "audio": "opus", "asr": "stream", "resume": "1"])
        let plain = testConfiguration.webSocketURL(roomID: "!r:x", language: .fr, streamASR: false, resume: false)
        XCTAssertNil(query(plain)["asr"])
        XCTAssertNil(query(plain)["resume"])
    }
    
    func testWebSocketRequestCarriesBearerAndNoTokenInURL() throws {
        let url = testConfiguration.webSocketURL(roomID: "!r:x", language: .fr, streamASR: false, resume: false)
        let req = webSocketRequest(url: url, token: "secret-token")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        XCTAssertFalse(try XCTUnwrap(req.url?.absoluteString.contains("secret-token")))
        XCTAssertFalse(try XCTUnwrap(req.url?.absoluteString.contains("token=")))
    }
    
    func testHTTPRoutes() {
        let c = testConfiguration
        XCTAssertEqual(c.topicsURL.absoluteString, "https://voice.leveragers.com/voice/topics")
        let prewarm = c.prewarmURL(roomID: "!r:x", language: .fr)
        XCTAssertEqual(prewarm.path, "/voice/prewarm")
        XCTAssertEqual(query(prewarm), ["topic": "!r:x", "lang": "fr"])
        let upload = c.uploadURL(roomID: "!r:x")
        XCTAssertEqual(upload.path, "/voice/upload")
        XCTAssertEqual(query(upload), ["topic": "!r:x"])
        let attachment = c.attachmentURL(roomID: "!r:x", path: "/inbox/a b.pdf", inline: true)
        XCTAssertEqual(attachment.path, "/voice/attachment")
        XCTAssertEqual(query(attachment), ["topic": "!r:x", "path": "/inbox/a b.pdf", "inline": "1"])
        for url in [c.topicsURL, prewarm, upload, attachment] {
            XCTAssertFalse(url.absoluteString.contains("token"), url.absoluteString)
        }
    }
    
    func testServerWithTrailingSlash() throws {
        let c = try VoiceServerConfiguration(server: XCTUnwrap(URL(string: "https://a.leveragers.com/voice/")))
        XCTAssertEqual(c.topicsURL.absoluteString, "https://a.leveragers.com/voice/topics")
    }
    
    func testAuthorizedRequest() {
        let req = VoiceHTTP.authorized(VoiceHTTP.request(testConfiguration.topicsURL, method: "POST"), token: "T")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url, testConfiguration.topicsURL)
    }
    
    func testStatusMapping() {
        XCTAssertNil(VoiceHTTP.error(forStatus: 200))
        XCTAssertEqual(VoiceHTTP.error(forStatus: 401), .forbidden)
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
    private let good = #"{"v":1,"server":"https://voice.leveragers.com/voice"}"#
    
    private func makeDoor(_ chatServer: String = "chat.example.com", store: UserDefaults, fetch: @escaping VoiceFetch) throws -> VoiceFrontDoor {
        try VoiceFrontDoor(frontDoorURL: XCTUnwrap(URL(string: "https://login.leveragers.com")), chatServer: chatServer, store: store, fetch: fetch)
    }
    
    func testRefreshKeepsGoodFile() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        fake.enqueue(status: 200, json: good)
        let door = try makeDoor(store: store, fetch: fake.fetch)
        XCTAssertNil(door.current)
        let config = await door.refresh()
        XCTAssertEqual(config, testConfiguration)
        XCTAssertEqual(fake.requests.first?.url?.absoluteString, "https://login.leveragers.com/v/chat.example.com.json")
        XCTAssertNil(fake.requests.first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(try makeDoor(store: store, fetch: fake.fetch).current, testConfiguration)
        fake.enqueue(error: URLError(.notConnectedToInternet))
        let offline = await door.refresh()
        XCTAssertEqual(offline, testConfiguration)
    }
    
    func testEachChatServerHasItsOwnCopy() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        fake.enqueue(status: 200, json: good)
        try await makeDoor("one.example.com", store: store, fetch: fake.fetch).refresh()
        let other = try makeDoor("two.example.com", store: store, fetch: fake.fetch)
        XCTAssertNil(other.current, "never the address of another chat server")
        fake.enqueue(status: 404, json: "")
        await other.refresh()
        XCTAssertEqual(fake.requests.last?.url?.absoluteString, "https://login.leveragers.com/v/two.example.com.json")
        XCTAssertEqual(try makeDoor("one.example.com", store: store, fetch: fake.fetch).current, testConfiguration)
    }
    
    func testAChatServerNameStaysOnePathComponent() async throws {
        let fake = FakeFetch()
        fake.handler = { _ in (404, Data()) }
        try await makeDoor("a/../b?c#d", store: freshDefaults(), fetch: fake.fetch).refresh()
        XCTAssertEqual(fake.requests.first?.url?.absoluteString, "https://login.leveragers.com/v/a%2F..%2Fb%3Fc%23d.json")
    }
    
    func testMissingOrInvalidFileMeansUnavailable() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        let door = try makeDoor(store: store, fetch: fake.fetch)
        for (status, json) in [(404, ""), (410, ""), (200, #"{"v":1,"server":"http://voice.leveragers.com/voice"}"#), (200, #"{"v":1,"server":"https://voice.example.com/voice"}"#)] {
            fake.enqueue(status: 200, json: good)
            await door.refresh()
            XCTAssertNotNil(door.current)
            fake.enqueue(status: status, json: json)
            let missing = await door.refresh()
            XCTAssertNil(missing)
            XCTAssertNil(door.current)
            XCTAssertNil(try makeDoor(store: store, fetch: fake.fetch).current, "nor at the next launch")
        }
    }
    
    func testServerErrorKeepsLastGoodFile() async throws {
        let fake = FakeFetch()
        let store = freshDefaults()
        let door = try makeDoor(store: store, fetch: fake.fetch)
        fake.enqueue(status: 200, json: good)
        await door.refresh()
        for status in [500, 502, 503, 403, 429] {
            fake.enqueue(status: status, json: "")
            let kept = await door.refresh()
            XCTAssertEqual(kept, testConfiguration, "status \(status)")
        }
        XCTAssertEqual(try makeDoor(store: store, fetch: fake.fetch).current, testConfiguration)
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
        fake.enqueue(status: 401, json: "{}")
        await assertThrows(VoiceRequestError.forbidden) { _ = try await client.topics() }
        XCTAssertEqual(fake.requests.count, 2)
        fake.enqueue(status: 403, json: "{}")
        await assertThrows(VoiceRequestError.forbidden) { _ = try await client.topics() }
        fake.enqueue(error: URLError(.cannotFindHost))
        await assertThrows(VoiceRequestError.noNetwork) { _ = try await client.topics() }
        tokens.error = URLError(.notConnectedToInternet)
        await assertThrows(VoiceRequestError.noNetwork) { _ = try await client.topics() }
        XCTAssertNil(client.cached)
    }
}
