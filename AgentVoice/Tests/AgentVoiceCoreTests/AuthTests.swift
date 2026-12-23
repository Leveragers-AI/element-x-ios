@testable import AgentVoiceCore
import XCTest

final class PKCETests: XCTestCase {
    func testChallengeMatchesRFC7636Vector() {
        XCTAssertEqual(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }
    
    func testVerifierIsBase64URLOf43Characters() {
        let v = PKCE.makeVerifier()
        XCTAssertEqual(v.count, 43)
        XCTAssertNil(v.range(of: "[^A-Za-z0-9_-]", options: .regularExpression))
        XCTAssertNotEqual(v, PKCE.makeVerifier())
    }
    
    func testBase64URLHasNoPadding() {
        XCTAssertEqual(PKCE.base64URL(Data([0xFB, 0xFF])), "-_8")
    }
}

final class AuthorizeURLTests: XCTestCase {
    func testAuthorizeURL() throws {
        let issuer = try VoiceIssuer(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), realm: "acme")
        XCTAssertEqual(issuer.url.absoluteString, "https://sign-in.leveragers.com/realms/acme")
        let url = issuer.authorizationURL(challenge: "CH", state: "ST", loginHint: "jane@leveragers.com")
        let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.scheme, "https")
        XCTAssertEqual(c.host, "sign-in.leveragers.com")
        XCTAssertEqual(c.path, "/realms/acme/protocol/openid-connect/auth")
        let q = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["client_id"], "voice")
        XCTAssertEqual(q["response_type"], "code")
        XCTAssertEqual(q["redirect_uri"], "com.leveragers.voice:/oauth/callback")
        XCTAssertEqual(q["scope"], "openid offline_access")
        XCTAssertEqual(q["code_challenge"], "CH")
        XCTAssertEqual(q["code_challenge_method"], "S256")
        XCTAssertEqual(q["state"], "ST")
        XCTAssertEqual(q["login_hint"], "jane@leveragers.com")
    }
    
    func testAuthorizeURLWithoutHint() throws {
        let issuer = try VoiceIssuer(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), realm: "acme")
        let url = issuer.authorizationURL(challenge: "CH", state: "ST", loginHint: nil)
        XCTAssertFalse(url.absoluteString.contains("login_hint"))
    }
    
    func testTokenRequestsAreFormPosts() throws {
        let issuer = try VoiceIssuer(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), realm: "acme")
        let exchange = issuer.codeExchangeRequest(code: "c+1", verifier: "v")
        XCTAssertEqual(exchange.httpMethod, "POST")
        XCTAssertEqual(exchange.url?.path, "/realms/acme/protocol/openid-connect/token")
        XCTAssertEqual(exchange.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        let body = try String(decoding: XCTUnwrap(exchange.httpBody), as: UTF8.self)
        XCTAssertEqual(body, "grant_type=authorization_code&code=c%2B1&redirect_uri=com.leveragers.voice%3A%2Foauth%2Fcallback&client_id=voice&code_verifier=v")
        let refresh = try String(decoding: XCTUnwrap(issuer.refreshRequest(refreshToken: "r").httpBody), as: UTF8.self)
        XCTAssertEqual(refresh, "grant_type=refresh_token&refresh_token=r&client_id=voice")
    }
    
    func testCallbackChecksState() throws {
        let ok = try XCTUnwrap(URL(string: "com.leveragers.voice:/oauth/callback?code=abc&state=S1"))
        XCTAssertEqual(try VoiceIssuer.code(fromCallback: ok, expectedState: "S1"), "abc")
        XCTAssertThrowsError(try VoiceIssuer.code(fromCallback: ok, expectedState: "S2"))
        let denied = try XCTUnwrap(URL(string: "com.leveragers.voice:/oauth/callback?error=access_denied&state=S1"))
        XCTAssertThrowsError(try VoiceIssuer.code(fromCallback: denied, expectedState: "S1")) {
            XCTAssertEqual($0 as? VoiceAuthError, .cancelled)
        }
    }
}

final class RealmLookupTests: XCTestCase {
    func testDecodeAnswers() throws {
        XCTAssertEqual(try RealmLookup.decode(Data(#"{"kind":"match","realm":"acme"}"#.utf8)), .match(realm: "acme"))
        XCTAssertEqual(try RealmLookup.decode(Data(#"{"kind":"unknown"}\#n"#.utf8)), .unknown)
        XCTAssertEqual(try RealmLookup.decode(Data(#"{"kind":"ambiguous"}"#.utf8)), .ambiguous)
    }
    
    func testDecodeErrors() {
        XCTAssertThrowsError(try RealmLookup.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try RealmLookup.decode(Data(#"{"kind":"match"}"#.utf8)))
        XCTAssertThrowsError(try RealmLookup.decode(Data(#"{"kind":"match","realm":"../x"}"#.utf8)))
        XCTAssertThrowsError(try RealmLookup.decode(Data(#"{"kind":"other"}"#.utf8)))
    }
    
    func testDomainOfEmail() {
        XCTAssertEqual(RealmLookup.domain(ofEmail: " Jane@Leveragers.COM "), "leveragers.com")
        XCTAssertNil(RealmLookup.domain(ofEmail: "jane"))
        XCTAssertNil(RealmLookup.domain(ofEmail: "@leveragers.com"))
        XCTAssertNil(RealmLookup.domain(ofEmail: "a@b@c.com"))
        XCTAssertNil(RealmLookup.domain(ofEmail: "a@localhost"))
    }
    
    func testLookupURL() throws {
        let url = try RealmLookup.url(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), domain: "leveragers.com")
        XCTAssertEqual(url.absoluteString, "https://sign-in.leveragers.com/realm?domain=leveragers.com")
    }
    
    @MainActor
    func testLookUpRealmOverHTTP() async throws {
        let fake = FakeFetch()
        let auth = try VoiceAuth(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), store: InMemoryVoiceTokenStore(),
                                 fetch: fake.fetch, presentationAnchor: { fatalError("no UI in tests") })
        fake.enqueue(status: 200, json: #"{"kind":"match","realm":"acme"}"#)
        let realm = try await auth.lookUpRealm(domain: "leveragers.com")
        XCTAssertEqual(realm, "acme")
        
        fake.enqueue(status: 200, json: #"{"kind":"unknown"}"#)
        await assertThrows(VoiceAuthError.unknownDomain) { _ = try await auth.lookUpRealm(domain: "x.com") }
        fake.enqueue(status: 200, json: #"{"kind":"ambiguous"}"#)
        await assertThrows(VoiceAuthError.ambiguousDomain) { _ = try await auth.lookUpRealm(domain: "x.com") }
        fake.enqueue(status: 400, json: #"{"kind":"unknown"}"#)
        await assertThrows(VoiceAuthError.unknownDomain) { _ = try await auth.lookUpRealm(domain: "x.com") }
        fake.enqueue(status: 429, json: #"{"kind":"unknown"}"#)
        await assertThrows(VoiceAuthError.network) { _ = try await auth.lookUpRealm(domain: "x.com") }
        fake.enqueue(status: 500, json: "oops")
        await assertThrows(VoiceAuthError.invalidResponse) { _ = try await auth.lookUpRealm(domain: "x.com") }
        fake.enqueue(error: URLError(.notConnectedToInternet))
        await assertThrows(VoiceAuthError.network) { _ = try await auth.lookUpRealm(domain: "x.com") }
        XCTAssertNil(fake.requests.first?.value(forHTTPHeaderField: "Authorization"))
    }
}

final class TokenRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    
    private func tokens(accessIn: TimeInterval, refresh: String? = "r", refreshIn: TimeInterval? = 3600) -> VoiceTokenSet {
        VoiceTokenSet(accessToken: "a", accessExpiresAt: now.addingTimeInterval(accessIn), refreshToken: refresh,
                      refreshExpiresAt: refreshIn.map { now.addingTimeInterval($0) }, realm: "acme", email: nil)
    }
    
    func testRefreshDecision() {
        XCTAssertEqual(tokens(accessIn: 300).action(now: now), .use)
        XCTAssertEqual(tokens(accessIn: 30).action(now: now), .refresh, "near expiry")
        XCTAssertEqual(tokens(accessIn: -10).action(now: now), .refresh, "expired")
        XCTAssertEqual(tokens(accessIn: -10, refresh: nil).action(now: now), .signIn)
        XCTAssertEqual(tokens(accessIn: -10, refreshIn: -1).action(now: now), .signIn, "refresh token expired")
        XCTAssertEqual(tokens(accessIn: -10, refreshIn: nil).action(now: now), .refresh, "offline token never expires")
    }
    
    func testDecodeTokenResponse() throws {
        let json = #"{"access_token":"A","expires_in":300,"refresh_token":"R","refresh_expires_in":0,"token_type":"Bearer"}"#
        let t = try VoiceTokenSet.decode(Data(json.utf8), realm: "acme", email: "a@b.com", now: now)
        XCTAssertEqual(t.accessToken, "A")
        XCTAssertEqual(t.accessExpiresAt, now.addingTimeInterval(300))
        XCTAssertEqual(t.refreshToken, "R")
        XCTAssertNil(t.refreshExpiresAt)
        XCTAssertEqual(t.realm, "acme")
        XCTAssertThrowsError(try VoiceTokenSet.decode(Data(#"{"error":"invalid_grant"}"#.utf8), realm: "g", email: nil))
    }
    
    @MainActor
    func testAccessTokenRefreshesAndSaves() async throws {
        let store = InMemoryVoiceTokenStore(VoiceTokenSet(accessToken: "old", accessExpiresAt: .now.addingTimeInterval(10),
                                                          refreshToken: "R1", refreshExpiresAt: nil, realm: "acme", email: "a@b.com"))
        let fake = FakeFetch()
        fake.enqueue(status: 200, json: #"{"access_token":"new","expires_in":300,"refresh_token":"R2","refresh_expires_in":0}"#)
        let auth = try VoiceAuth(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), store: store, fetch: fake.fetch,
                                 presentationAnchor: { fatalError() })
        let token = try await auth.accessToken()
        XCTAssertEqual(token, "new")
        XCTAssertEqual(store.load()?.refreshToken, "R2")
        XCTAssertEqual(fake.requests.count, 1)
        XCTAssertEqual(fake.requests[0].url?.path, "/realms/acme/protocol/openid-connect/token")
        _ = try await auth.accessToken()
        XCTAssertEqual(fake.requests.count, 1)
    }
    
    @MainActor
    func testRefreshRefusedNeedsSignIn() async throws {
        let store = InMemoryVoiceTokenStore(VoiceTokenSet(accessToken: "old", accessExpiresAt: .distantPast,
                                                          refreshToken: "R1", refreshExpiresAt: nil, realm: "acme", email: nil))
        let fake = FakeFetch()
        fake.enqueue(status: 400, json: #"{"error":"invalid_grant"}"#)
        let auth = try VoiceAuth(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), store: store, fetch: fake.fetch,
                                 presentationAnchor: { fatalError() })
        await assertThrows(VoiceAuthError.signInRequired) { _ = try await auth.accessToken() }
        XCTAssertNil(store.load(), "tokens dropped: the next attempt is a web sign-in")
        await assertThrows(VoiceAuthError.signInRequired) { _ = try await auth.accessToken() }
    }
    
    @MainActor
    func testRefreshNetworkFailureKeepsTokens() async throws {
        let store = InMemoryVoiceTokenStore(VoiceTokenSet(accessToken: "old", accessExpiresAt: .distantPast,
                                                          refreshToken: "R1", refreshExpiresAt: nil, realm: "acme", email: nil))
        let fake = FakeFetch()
        fake.enqueue(error: URLError(.timedOut))
        let auth = try VoiceAuth(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), store: store, fetch: fake.fetch,
                                 presentationAnchor: { fatalError() })
        await assertThrows(VoiceAuthError.network) { _ = try await auth.accessToken() }
        XCTAssertNotNil(store.load())
    }
    
    @MainActor
    func testTokenRejectedAndSignOutClear() async throws {
        let store = InMemoryVoiceTokenStore(VoiceTokenSet(accessToken: "a", accessExpiresAt: .distantFuture,
                                                          refreshToken: "R", refreshExpiresAt: nil, realm: "acme", email: nil))
        let fake = FakeFetch()
        fake.handler = { _ in (204, Data()) }
        let auth = try VoiceAuth(auth: XCTUnwrap(URL(string: "https://sign-in.leveragers.com")), store: store, fetch: fake.fetch,
                                 presentationAnchor: { fatalError() })
        XCTAssertTrue(auth.isSignedIn)
        auth.tokenRejected()
        XCTAssertFalse(auth.isSignedIn)
        store.save(VoiceTokenSet(accessToken: "a", accessExpiresAt: .distantFuture, refreshToken: "R",
                                 refreshExpiresAt: nil, realm: "acme", email: nil))
        await auth.signOut()
        XCTAssertFalse(auth.isSignedIn)
        XCTAssertEqual(fake.requests.last?.url?.path, "/realms/acme/protocol/openid-connect/logout")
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
