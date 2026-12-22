import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "topics")

public struct VoiceTopic: Codable, Hashable, Identifiable, Sendable {
    public let roomID: String
    public let name: String
    public let agentID: String?
    public let agentName: String?
    public let iconKind: String?
    public let icon: String?
    public let lastActivityAt: Date?
    
    public var id: String {
        roomID
    }
    
    public init(roomID: String, name: String, agentID: String? = nil, agentName: String? = nil,
                iconKind: String? = nil, icon: String? = nil, lastActivityAt: Date? = nil) {
        self.roomID = roomID
        self.name = name
        self.agentID = agentID
        self.agentName = agentName
        self.iconKind = iconKind
        self.icon = icon
        self.lastActivityAt = lastActivityAt
    }
    
    private enum CodingKeys: String, CodingKey {
        case label, roomId, name, agent, agentName, iconKind, icon, lastTs
    }
    
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let room = try c.decodeIfPresent(String.self, forKey: .label) ?? c.decodeIfPresent(String.self, forKey: .roomId),
              !room.isEmpty else {
            throw DecodingError.keyNotFound(CodingKeys.label, .init(codingPath: c.codingPath, debugDescription: "label"))
        }
        roomID = room
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        agentID = try c.decodeIfPresent(String.self, forKey: .agent)
        agentName = try c.decodeIfPresent(String.self, forKey: .agentName)
        iconKind = try c.decodeIfPresent(String.self, forKey: .iconKind)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        let ts = try c.decodeIfPresent(Double.self, forKey: .lastTs) ?? 0
        lastActivityAt = ts > 0 ? Date(timeIntervalSince1970: ts / 1000) : nil
    }
    
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(roomID, forKey: .label)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(agentID, forKey: .agent)
        try c.encodeIfPresent(agentName, forKey: .agentName)
        try c.encodeIfPresent(iconKind, forKey: .iconKind)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encode((lastActivityAt?.timeIntervalSince1970 ?? 0) * 1000, forKey: .lastTs)
    }
    
    public static func decodeList(_ data: Data) throws -> [VoiceTopic] {
        struct Lenient: Decodable {
            let topic: VoiceTopic?
            init(from decoder: Decoder) throws {
                topic = try? VoiceTopic(from: decoder)
            }
        }
        struct Response: Decodable { let topics: [Lenient] }
        return try JSONDecoder().decode(Response.self, from: data).topics.compactMap(\.topic)
    }
}

@MainActor
public final class VoiceTopicsClient {
    private let configuration: VoiceServerConfiguration
    private let tokens: VoiceAccessTokenProviding
    private let fetch: VoiceFetch
    private var inFlight: Task<[VoiceTopic], Error>?
    
    public private(set) var cached: [VoiceTopic]?
    
    public init(configuration: VoiceServerConfiguration, tokens: VoiceAccessTokenProviding,
                fetch: @escaping VoiceFetch = VoiceHTTP.urlSessionFetch) {
        self.configuration = configuration
        self.tokens = tokens
        self.fetch = fetch
    }
    
    public func topics(forceRefresh: Bool = false) async throws -> [VoiceTopic] {
        if !forceRefresh, let cached {
            return cached
        }
        if let inFlight {
            return try await inFlight.value
        }
        let url = configuration.topicsURL
        let fetch = fetch
        let tokens = tokens
        let task = Task<[VoiceTopic], Error> { @MainActor in
            let token: String
            do { token = try await tokens.accessToken() } catch { throw VoiceHTTP.error(for: error) }
            let data = try await VoiceHTTP.load(VoiceHTTP.authorizedRequest(url, token: token), fetch: fetch)
            do { return try VoiceTopic.decodeList(data) } catch { throw VoiceRequestError.badResponse }
        }
        inFlight = task
        defer { inFlight = nil }
        do {
            let list = try await task.value
            cached = list
            log.info("topics: \(list.count, privacy: .public) room(s)")
            return list
        } catch VoiceRequestError.signInRequired {
            tokens.tokenRejected()
            throw VoiceRequestError.signInRequired
        }
    }
    
    public func isCallable(roomID: String) -> Bool {
        cached?.contains { $0.roomID == roomID } ?? false
    }
    
    public func invalidate() {
        cached = nil
    }
}
