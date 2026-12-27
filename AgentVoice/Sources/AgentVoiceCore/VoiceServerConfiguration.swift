import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "frontdoor")

public struct VoiceServerConfiguration: Sendable, Equatable {
    public let server: URL
    /// The Matrix account of Voice, when it is reached by device messages rather than at its address.
    public let account: String?
    
    /// The person's token is sent to no other host. A build can name one more domain, `voiceHostDomain` in its Info.plist.
    private static let allowedDomains = domains(adding: Bundle.main.object(forInfoDictionaryKey: "voiceHostDomain") as? String)
    
    public enum ValidationError: Error, Equatable {
        case unreadable
        case wrongVersion
        case insecureServer
        case foreignServerHost
        case foreignAccount
    }
    
    public init(server: URL, account: String? = nil, allowLocalhost: Bool = false) throws {
        if !(allowLocalhost && Self.isLocalhost(server)) {
            guard Self.isPlainHTTPS(server) else { throw ValidationError.insecureServer }
            guard Self.isAccepted(server, domains: Self.allowedDomains) else { throw ValidationError.foreignServerHost }
        }
        self.server = server
        self.account = account
    }
    
    /// `chatServer`: the one of the person's account, which the account of Voice has to be on too.
    public init(fileData: Data, chatServer: String, allowLocalhost: Bool = false) throws {
        guard let obj = try? JSONSerialization.jsonObject(with: fileData) as? [String: Any] else {
            throw ValidationError.unreadable
        }
        guard let v = obj["v"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), v.doubleValue == 1 else {
            throw ValidationError.wrongVersion
        }
        guard let serverString = obj["server"] as? String, let server = URL(string: serverString) else {
            throw ValidationError.unreadable
        }
        if let account = obj["account"], !Self.isUserID(account, of: chatServer) {
            throw ValidationError.foreignAccount
        }
        try self.init(server: server, account: obj["account"] as? String, allowLocalhost: allowLocalhost)
    }
    
    // MARK: - Validation helpers
    
    static func domains(adding extra: String?) -> [String] {
        ["leveragers.com", extra ?? ""].filter { !$0.isEmpty }
    }
    
    static func isAccepted(_ server: URL, domains: [String]) -> Bool {
        domains.contains { host(server, isUnder: $0) }
    }
    
    private static func isUserID(_ account: Any, of chatServer: String) -> Bool {
        guard let account = account as? String, account.utf8.count <= 255 else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: chatServer)
        return account.range(of: "^@[a-z0-9._=/+-]+:\(escaped)\\z", options: .regularExpression) != nil
    }
    
    private static func isPlainHTTPS(_ url: URL) -> Bool {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return c.scheme?.lowercased() == "https" && c.user == nil && c.password == nil
            && c.query == nil && c.fragment == nil && !(c.host ?? "").isEmpty
    }
    
    private static func host(_ url: URL, isUnder suffix: String) -> Bool {
        guard let host = url.host?.lowercased(), host == url.host else { return false }
        let label = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
        let escaped = NSRegularExpression.escapedPattern(for: suffix)
        return host.range(of: "^(?:\(label)\\.)+\(escaped)\\z", options: .regularExpression) != nil
    }
    
    private static func isLocalhost(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return ["localhost", "127.0.0.1"].contains(url.host?.lowercased() ?? "")
    }
    
    // MARK: - Voice server URLs (never a token in any of them)
    
    func url(_ path: String, _ items: [URLQueryItem] = [], scheme: String? = nil) -> URL {
        var c = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        var base = c.path
        while base.hasSuffix("/") { base.removeLast() }
        c.path = base + "/" + path
        if let scheme { c.scheme = scheme }
        c.queryItems = items.isEmpty ? nil : items
        return c.url!
    }
    
    public func webSocketURL(roomID: String, language: AppLanguage, streamASR: Bool, resume: Bool) -> URL {
        var items = [
            URLQueryItem(name: "topic", value: roomID),
            URLQueryItem(name: "device_id", value: "ios"),
            URLQueryItem(name: "lang", value: language.rawValue)
        ]
        if ReplyDecoder.readsOpus { items.append(URLQueryItem(name: "audio", value: "opus")) }
        if streamASR { items.append(URLQueryItem(name: "asr", value: "stream")) }
        if resume { items.append(URLQueryItem(name: "resume", value: "1")) }
        let wsScheme = server.scheme?.lowercased() == "http" ? "ws" : "wss"
        return url("", items, scheme: wsScheme)
    }
    
    public var topicsURL: URL { url("topics") }
    
    public func prewarmURL(roomID: String, language: AppLanguage) -> URL {
        url("prewarm", [URLQueryItem(name: "topic", value: roomID),
                        URLQueryItem(name: "lang", value: language.rawValue)])
    }
    
    public func uploadURL(roomID: String) -> URL {
        url("upload", [URLQueryItem(name: "topic", value: roomID)])
    }
    
    public func attachmentURL(roomID: String, path: String, inline: Bool = false) -> URL {
        var items = [URLQueryItem(name: "topic", value: roomID), URLQueryItem(name: "path", value: path)]
        if inline { items.append(URLQueryItem(name: "inline", value: "1")) }
        return url("attachment", items)
    }
}

/// Where the Voice server of a chat server is, published in `v/<chat server>.json`. No file: no Voice there.
/// The last good copy is kept for each chat server.
public final class VoiceFrontDoor: @unchecked Sendable {
    public static let fetchTimeout: TimeInterval = 8
    public static let debugOverrideKey = "voice.debugFrontDoorURL"
    
    private let fileURL: URL
    private let chatServer: String
    private let storeKey: String
    private let store: UserDefaults
    private let fetch: VoiceFetch
    private let lock = NSLock()
    private var _current: VoiceServerConfiguration?
    
    public init(frontDoorURL: URL, chatServer: String, store: UserDefaults = .standard, fetch: @escaping VoiceFetch = VoiceHTTP.urlSessionFetch) {
        fileURL = frontDoorURL.appending(components: "v", "\(chatServer).json")
        self.chatServer = chatServer
        storeKey = "voice.address.\(chatServer)"
        self.store = store
        self.fetch = fetch
        #if DEBUG
        guard Self.debugOverride() == nil else { return }
        #endif
        if let data = store.data(forKey: storeKey) {
            _current = try? VoiceServerConfiguration(fileData: data, chatServer: chatServer)
        }
    }
    
    public var current: VoiceServerConfiguration? {
        lock.withLock { _current }
    }
    
    @discardableResult
    public func refresh() async -> VoiceServerConfiguration? {
        #if DEBUG
        if let override = Self.debugOverride() {
            let config = await Self.loadOverride(override, chatServer: chatServer, fetch: fetch)
            lock.withLock { _current = config }
            return config
        }
        #endif
        let request = URLRequest(url: fileURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.fetchTimeout)
        do {
            let (data, response) = try await fetch(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                if status == 404 || status == 410 {
                    log.info("address: status \(status, privacy: .public), Voice unavailable")
                    drop()
                    return nil
                }
                log.info("address: status \(status, privacy: .public), the last good copy stays")
                return current
            }
            do {
                let config = try VoiceServerConfiguration(fileData: data, chatServer: chatServer)
                store.set(data, forKey: storeKey)
                lock.withLock { _current = config }
                return config
            } catch {
                log.error("address refused: \(String(describing: error), privacy: .public)")
                drop()
                return nil
            }
        } catch {
            log.info("address: fetch failed, the last good copy stays")
            return current
        }
    }
    
    private func drop() {
        store.removeObject(forKey: storeKey)
        lock.withLock { _current = nil }
    }
    
    #if DEBUG
    static func debugOverride(defaults: UserDefaults = .standard,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let raw = defaults.string(forKey: debugOverrideKey) ?? environment["VOICE_DEBUG_FRONT_DOOR_URL"]
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }
    
    static func loadOverride(_ value: String, chatServer: String, fetch: VoiceFetch) async -> VoiceServerConfiguration? {
        let data: Data?
        if value.hasPrefix("/") {
            data = FileManager.default.contents(atPath: value)
        } else if let url = URL(string: value), url.scheme != nil {
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                let response = try? await fetch(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: fetchTimeout))
                data = (response?.1 as? HTTPURLResponse)?.statusCode == 200 ? response?.0 : nil
            }
        } else {
            data = nil
        }
        guard let data else {
            log.error("address: DEBUG override unreadable")
            return nil
        }
        log.info("address: from the DEBUG override")
        return try? VoiceServerConfiguration(fileData: data, chatServer: chatServer, allowLocalhost: true)
    }
    #endif
}
