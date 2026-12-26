import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "auth")

/// The token sent with each request to the Voice server.
@MainActor
public protocol VoiceAccessTokenProviding: AnyObject {
    func accessToken() async throws -> String
    /// The server refused this token: the next `accessToken()` gives another one.
    func tokenRejected(_ token: String)
}

/// The identity tokens of the account's Matrix session, asked when a request needs one: no sign-in for Voice.
/// Kept in memory only.
@MainActor
public final class MatrixVoiceTokens: VoiceAccessTokenProviding {
    public struct Token: Sendable {
        let value: String
        let lifetime: TimeInterval
        
        public init(value: String, lifetime: TimeInterval) {
            self.value = value
            self.lifetime = lifetime
        }
    }
    
    /// A token is no longer used this long before its end.
    static let margin: TimeInterval = 60
    
    private let now: () -> Date
    private let request: @MainActor () async throws -> Token
    private var kept: (value: String, end: Date)?
    private var inFlight: Task<String, Error>?
    
    public init(now: @escaping () -> Date = { .now }, request: @escaping @MainActor () async throws -> Token) {
        self.now = now
        self.request = request
    }
    
    public func accessToken() async throws -> String {
        if let kept, kept.end.timeIntervalSince(now()) > Self.margin {
            return kept.value
        }
        if let inFlight {
            return try await inFlight.value
        }
        
        let task = Task {
            defer { inFlight = nil }
            let askedAt = now()
            let token = try await request()
            kept = (token.value, askedAt.addingTimeInterval(token.lifetime))
            return token.value
        }
        inFlight = task
        return try await task.value
    }
    
    public func tokenRejected(_ token: String) {
        log.info("token refused by the Voice server")
        if kept?.value == token {
            kept = nil
        }
    }
}
