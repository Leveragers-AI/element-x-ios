import AuthenticationServices
import CryptoKit
import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "auth")

@MainActor
public protocol VoiceAccessTokenProviding: AnyObject {
    func accessToken() async throws -> String
    func tokenRejected()
}

public enum VoiceAuthError: Error, Equatable, Sendable {
    case signInRequired
    case unknownDomain
    case ambiguousDomain
    case invalidEmail
    case cancelled
    case network
    case invalidResponse
    
    public var message: String {
        switch self {
        case .signInRequired: return tr("Connexion requise", "Sign-in required", "Inicio de sesión necesario")
        case .unknownDomain, .ambiguousDomain:
            return tr("Cette adresse n'est rattachée à aucun espace Leveragers.", "This address isn't linked to any Leveragers space.", "Esta dirección no está vinculada a ningún espacio Leveragers.")
        case .invalidEmail: return tr("Saisissez votre adresse e-mail professionnelle.", "Enter your work email address.", "Introduce tu correo profesional.")
        case .cancelled: return tr("Connexion annulée.", "Sign-in cancelled.", "Inicio de sesión cancelado.")
        case .network: return tr("Le serveur ne répond pas. Vérifiez votre connexion, puis réessayez.", "The server isn't answering. Check your connection, then try again.", "El servidor no responde. Revisa tu conexión e inténtalo de nuevo.")
        case .invalidResponse: return tr("La connexion a échoué. Réessayez.", "Sign-in failed. Try again.", "El inicio de sesión falló. Inténtalo de nuevo.")
        }
    }
}

// MARK: - Sign-in constants

public enum VoiceOIDC {
    public static let clientID = "voice"
    public static let callbackScheme = "com.leveragers.voice"
    public static let redirectURI = "com.leveragers.voice:/oauth/callback"
    public static let scope = "openid offline_access"
}

// MARK: - PKCE (RFC 7636, S256)

public enum PKCE {
    public static func makeVerifier() -> String {
        base64URL(randomBytes(32))
    }
    
    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
    
    public static func makeState() -> String {
        base64URL(randomBytes(16))
    }
    
    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }
    
    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Realm lookup

public enum RealmLookup {
    public enum Answer: Equatable, Sendable {
        case match(realm: String)
        case unknown
        case ambiguous
    }
    
    public static func domain(ofEmail email: String) -> String? {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        let domain = String(parts[1])
        let label = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
        guard domain.range(of: "^\(label)(?:\\.\(label))+$", options: .regularExpression) != nil else { return nil }
        return domain
    }
    
    public static func url(auth: URL, domain: String) -> URL {
        var c = URLComponents(url: auth.appending(path: "realm"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "domain", value: domain)]
        return c.url!
    }
    
    public static func decode(_ data: Data) throws -> Answer {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["kind"] as? String else { throw VoiceAuthError.invalidResponse }
        switch kind {
        case "match":
            guard let realm = obj["realm"] as? String,
                  realm.range(of: "^[a-z0-9-]{2,32}$", options: .regularExpression) != nil else {
                throw VoiceAuthError.invalidResponse
            }
            return .match(realm: realm)
        case "unknown": return .unknown
        case "ambiguous": return .ambiguous
        default: throw VoiceAuthError.invalidResponse
        }
    }
}

// MARK: - Sign-in requests

public struct VoiceIssuer: Equatable, Sendable {
    public let url: URL
    
    public init(auth: URL, realm: String) {
        url = auth.appending(path: "realms").appending(path: realm)
    }
    
    public var authorizationEndpoint: URL {
        url.appending(path: "protocol/openid-connect/auth")
    }
    
    public var tokenEndpoint: URL {
        url.appending(path: "protocol/openid-connect/token")
    }
    
    public var logoutEndpoint: URL {
        url.appending(path: "protocol/openid-connect/logout")
    }
    
    public func authorizationURL(challenge: String, state: String, loginHint: String?) -> URL {
        var c = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: VoiceOIDC.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: VoiceOIDC.redirectURI),
            URLQueryItem(name: "scope", value: VoiceOIDC.scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        if let loginHint, !loginHint.isEmpty {
            items.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        c.queryItems = items
        return c.url!
    }
    
    func tokenRequest(_ form: [(String, String)]) -> URLRequest {
        var req = URLRequest(url: tokenEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(Self.formEncode(form).utf8)
        return req
    }
    
    func codeExchangeRequest(code: String, verifier: String) -> URLRequest {
        tokenRequest([("grant_type", "authorization_code"), ("code", code),
                      ("redirect_uri", VoiceOIDC.redirectURI), ("client_id", VoiceOIDC.clientID),
                      ("code_verifier", verifier)])
    }
    
    func refreshRequest(refreshToken: String) -> URLRequest {
        tokenRequest([("grant_type", "refresh_token"), ("refresh_token", refreshToken),
                      ("client_id", VoiceOIDC.clientID)])
    }
    
    func logoutRequest(refreshToken: String) -> URLRequest {
        var req = URLRequest(url: logoutEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(Self.formEncode([("client_id", VoiceOIDC.clientID), ("refresh_token", refreshToken)]).utf8)
        return req
    }
    
    static func formEncode(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return pairs.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
    }
    
    static func code(fromCallback url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard value("state") == expectedState else { throw VoiceAuthError.invalidResponse }
        if value("error") == "access_denied" {
            throw VoiceAuthError.cancelled
        }
        guard let code = value("code"), !code.isEmpty else { throw VoiceAuthError.invalidResponse }
        return code
    }
}

// MARK: - Tokens

public struct VoiceTokenSet: Codable, Equatable, Sendable {
    public var accessToken: String
    public var accessExpiresAt: Date
    public var refreshToken: String?
    public var refreshExpiresAt: Date?
    public var realm: String
    public var email: String?
    
    public enum Action: Equatable, Sendable { case use, refresh, signIn }
    
    public static let leeway: TimeInterval = 60
    
    public func action(now: Date = .now) -> Action {
        if accessExpiresAt.timeIntervalSince(now) > Self.leeway {
            return .use
        }
        guard let refreshToken, !refreshToken.isEmpty else { return .signIn }
        if let refreshExpiresAt, refreshExpiresAt <= now {
            return .signIn
        }
        return .refresh
    }
    
    static func decode(_ data: Data, realm: String, email: String?, previous: VoiceTokenSet? = nil,
                       now: Date = .now) throws -> VoiceTokenSet {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = obj["access_token"] as? String, !access.isEmpty else {
            throw VoiceAuthError.invalidResponse
        }
        let expiresIn = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 60
        let refresh = (obj["refresh_token"] as? String) ?? previous?.refreshToken
        let refreshExpiresIn = (obj["refresh_expires_in"] as? NSNumber)?.doubleValue ?? 0
        let refreshExpiresAt: Date? = obj["refresh_token"] == nil ? previous?.refreshExpiresAt
            : (refreshExpiresIn > 0 ? now.addingTimeInterval(refreshExpiresIn) : nil)
        return VoiceTokenSet(accessToken: access, accessExpiresAt: now.addingTimeInterval(expiresIn),
                             refreshToken: refresh, refreshExpiresAt: refreshExpiresAt,
                             realm: realm, email: email)
    }
}

public protocol VoiceTokenStore: AnyObject, Sendable {
    func load() -> VoiceTokenSet?
    func save(_ tokens: VoiceTokenSet)
    func clear()
}

public final class InMemoryVoiceTokenStore: VoiceTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: VoiceTokenSet?
    public init(_ tokens: VoiceTokenSet? = nil) {
        self.tokens = tokens
    }
    
    public func load() -> VoiceTokenSet? {
        lock.withLock { tokens }
    }
    
    public func save(_ tokens: VoiceTokenSet) {
        lock.withLock { self.tokens = tokens }
    }
    
    public func clear() {
        lock.withLock { tokens = nil }
    }
}

public final class KeychainVoiceTokenStore: VoiceTokenStore, @unchecked Sendable {
    private let service = "com.leveragers.voice.tokens"
    private let account = "voice"
    private let accessGroup: String?
    
    public init(accessGroup: String?) {
        self.accessGroup = accessGroup
    }
    
    private var query: [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if let accessGroup {
            q[kSecAttrAccessGroup as String] = accessGroup
        }
        return q
    }
    
    public func load() -> VoiceTokenSet? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(VoiceTokenSet.self, from: data)
    }
    
    public func save(_ tokens: VoiceTokenSet) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add.merge(attrs) { $1 }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            if addStatus != errSecSuccess {
                log.error("keychain add failed: \(addStatus, privacy: .public)")
            }
        } else if status != errSecSuccess {
            log.error("keychain update failed: \(status, privacy: .public)")
        }
    }
    
    public func clear() {
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - VoiceAuth

@MainActor
public final class VoiceAuth: VoiceAccessTokenProviding {
    private let auth: URL
    private let store: VoiceTokenStore
    private let fetch: VoiceFetch
    private let presentationAnchor: @MainActor () -> ASPresentationAnchor
    private var refreshTask: Task<VoiceTokenSet, Error>?
    private var webSession: ASWebAuthenticationSession?
    private let contextProvider = PresentationContextProvider()
    
    public convenience init(configuration: VoiceServerConfiguration, keychainAccessGroup: String?,
                            presentationAnchor: @escaping @MainActor () -> ASPresentationAnchor) {
        self.init(auth: configuration.auth, store: KeychainVoiceTokenStore(accessGroup: keychainAccessGroup),
                  fetch: VoiceHTTP.urlSessionFetch, presentationAnchor: presentationAnchor)
    }
    
    public init(auth: URL, store: VoiceTokenStore, fetch: @escaping VoiceFetch,
                presentationAnchor: @escaping @MainActor () -> ASPresentationAnchor) {
        self.auth = auth
        self.store = store
        self.fetch = fetch
        self.presentationAnchor = presentationAnchor
    }
    
    public var isSignedIn: Bool {
        store.load() != nil
    }
    
    public var signedInEmail: String? {
        store.load()?.email
    }
    
    // MARK: Token for a request
    
    public func accessToken() async throws -> String {
        guard let tokens = store.load() else { throw VoiceAuthError.signInRequired }
        switch tokens.action() {
        case .use:
            return tokens.accessToken
        case .signIn:
            store.clear()
            throw VoiceAuthError.signInRequired
        case .refresh:
            return try await refreshed(tokens).accessToken
        }
    }
    
    public func tokenRejected() {
        log.info("access token rejected by the Voice server, sign-in required")
        refreshTask?.cancel(); refreshTask = nil
        store.clear()
    }
    
    private func refreshed(_ tokens: VoiceTokenSet) async throws -> VoiceTokenSet {
        if let refreshTask {
            return try await refreshTask.value
        }
        let issuer = VoiceIssuer(auth: auth, realm: tokens.realm)
        let fetch = fetch
        let task = Task<VoiceTokenSet, Error> {
            guard let refreshToken = tokens.refreshToken else { throw VoiceAuthError.signInRequired }
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await fetch(issuer.refreshRequest(refreshToken: refreshToken))
            } catch {
                throw VoiceAuthError.network
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                throw (400...401).contains(status) ? VoiceAuthError.signInRequired : VoiceAuthError.invalidResponse
            }
            return try VoiceTokenSet.decode(data, realm: tokens.realm, email: tokens.email, previous: tokens)
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let fresh = try await task.value
            store.save(fresh)
            return fresh
        } catch VoiceAuthError.signInRequired {
            log.info("refresh refused, web sign-in needed")
            store.clear()
            throw VoiceAuthError.signInRequired
        }
    }
    
    // MARK: Web sign-in
    
    public func signIn(email: String) async throws {
        guard let domain = RealmLookup.domain(ofEmail: email) else { throw VoiceAuthError.invalidEmail }
        let realm = try await lookUpRealm(domain: domain)
        let issuer = VoiceIssuer(auth: auth, realm: realm)
        let verifier = PKCE.makeVerifier()
        let state = PKCE.makeState()
        let authorizeURL = issuer.authorizationURL(challenge: PKCE.challenge(for: verifier), state: state,
                                                   loginHint: email.trimmingCharacters(in: .whitespacesAndNewlines))
        let callback = try await presentWebSession(url: authorizeURL)
        let code = try VoiceIssuer.code(fromCallback: callback, expectedState: state)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await fetch(issuer.codeExchangeRequest(code: code, verifier: verifier))
        } catch {
            throw VoiceAuthError.network
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw VoiceAuthError.invalidResponse }
        let tokens = try VoiceTokenSet.decode(data, realm: realm, email: email.trimmingCharacters(in: .whitespacesAndNewlines))
        store.save(tokens)
        log.info("signed in to Voice (realm \(realm, privacy: .public))")
    }
    
    func lookUpRealm(domain: String) async throws -> String {
        let request = URLRequest(url: RealmLookup.url(auth: auth, domain: domain),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw VoiceAuthError.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard [200, 400].contains(status) else {
            throw status == 429 ? VoiceAuthError.network : VoiceAuthError.invalidResponse
        }
        switch try RealmLookup.decode(data) {
        case .match(let realm): return realm
        case .unknown: throw VoiceAuthError.unknownDomain
        case .ambiguous: throw VoiceAuthError.ambiguousDomain
        }
    }
    
    private func presentWebSession(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(VoiceOIDC.callbackScheme)) { [weak self] callbackURL, error in
                Task { @MainActor in self?.webSession = nil }
                if let callbackURL {
                    cont.resume(returning: callbackURL)
                } else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(throwing: VoiceAuthError.cancelled)
                } else {
                    cont.resume(throwing: VoiceAuthError.invalidResponse)
                }
            }
            session.prefersEphemeralWebBrowserSession = false
            contextProvider.anchor = presentationAnchor()
            session.presentationContextProvider = contextProvider
            webSession = session
            if !session.start() {
                webSession = nil
                cont.resume(throwing: VoiceAuthError.invalidResponse)
            }
        }
    }
    
    // MARK: Sign-out
    
    public func signOut() async {
        let tokens = store.load()
        store.clear()
        refreshTask?.cancel(); refreshTask = nil
        guard let tokens, let refreshToken = tokens.refreshToken else { return }
        let issuer = VoiceIssuer(auth: auth, realm: tokens.realm)
        _ = try? await fetch(issuer.logoutRequest(refreshToken: refreshToken))
    }
}

private final class PresentationContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    var anchor: ASPresentationAnchor?
    
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }
}
