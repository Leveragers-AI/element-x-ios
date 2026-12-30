//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the facts the platform attaches to a message it posts in a conversation (an app someone shares, a key
/// to add, a usage limit…), next to the `body` which keeps the whole text. The app draws them as a card.
///
/// Same format and same checks as `platformNotice.ts` on Element Web.
nonisolated struct PlatformNotice: Hashable {
    enum Kind: Hashable {
        case appShared(by: String, app: String, title: String, description: String?, url: URL)
        case skillShared(by: String, title: String, url: URL)
        case keyRequest(service: String, minutes: Int?, url: URL)
        case connectRequest(service: String, minutes: Int?, url: URL)
        case integrationBroken(service: String, account: String?, url: URL)
        case claudeLogin(url: URL)
        case claudeRestored
        case usageLimit(resetsAt: Date?, willResume: Bool)
        case usageRestored
        case messageHeld(reason: HeldReason, url: URL?)
        case messageUnread
        case messageFailed
        case secret(Secret)
    }
    
    /// A secret to show for a while. Its value stays out of whatever prints it (a log, a crash report).
    struct Secret: Hashable, CustomStringConvertible, CustomReflectable {
        let title: String
        let value: String
        let expiresAt: Date
        
        var description: String {
            "Secret"
        }
        
        var customMirror: Mirror {
            Mirror(self, children: [:])
        }
    }
    
    enum HeldReason: String {
        case limit
        case claudeLogin = "claude_login"
    }
    
    static let contentKey = "com.leveragers.notice"
    
    let kind: Kind
    /// The Matrix ID of the person the message is about, in a room several people share. `nil` when it's the reader.
    let personID: String?
    
    init(kind: Kind, personID: String? = nil) {
        self.kind = kind
        self.personID = personID
    }
    
    /// The facts in an event's JSON, or `nil` when it has none, or not all of them: the message then shows as its text.
    init?(eventJSON: String?) {
        // Runs for every text message, most of them stop here.
        guard let eventJSON, eventJSON.contains(Self.contentKey),
              let event = try? JSONSerialization.jsonObject(with: Data(eventJSON.utf8)) as? [String: Any],
              let content = event["content"] as? [String: Any],
              let facts = (content["m.new_content"] as? [String: Any] ?? content)[Self.contentKey] as? [String: Any] else {
            return nil
        }
        
        let personID = Self.text(facts["for"])
        // Saying "you" to the wrong person is worse than showing the text.
        if facts["for"] != nil, personID == nil {
            return nil
        }
        
        guard let kind = Self.kind(from: facts) else { return nil }
        self.init(kind: kind, personID: personID)
    }
    
    // MARK: - Private
    
    private static func kind(from facts: [String: Any]) -> Kind? {
        let sharer = text(facts["by"])
        let title = text(facts["title"])
        let service = text(facts["service"])
        let kind = facts["kind"] as? String
        // Anyone can publish an app on leveragers.app: only the card of a shared app leads there.
        let url = trustedURL(facts["url"], domains: kind == "app_shared" ? ["leveragers.com", "leveragers.app"] : ["leveragers.com"])
        let minutes = positive(facts["minutes"]).flatMap { Int(exactly: $0.rounded(.up)) }
        
        switch kind {
        case "app_shared":
            guard let sharer, let title, let url else { return nil }
            return .appShared(by: sharer, app: text(facts["app"]) ?? title, title: title, description: text(facts["description"]), url: url)
        case "skill_shared":
            guard let sharer, let title, let url else { return nil }
            return .skillShared(by: sharer, title: title, url: url)
        case "key_request":
            guard let service, let url else { return nil }
            return .keyRequest(service: service, minutes: minutes, url: url)
        case "connect_request":
            guard let service, let url else { return nil }
            return .connectRequest(service: service, minutes: minutes, url: url)
        case "integration_broken":
            guard let service, let url else { return nil }
            return .integrationBroken(service: service, account: text(facts["account"]), url: url)
        case "claude_login":
            guard let url else { return nil }
            return .claudeLogin(url: url)
        case "claude_restored":
            return .claudeRestored
        case "usage_limit":
            return .usageLimit(resetsAt: positive(facts["resets_at"]).map { Date(timeIntervalSince1970: $0 / 1000) },
                               willResume: isTrue(facts["will_resume"]))
        case "usage_restored":
            return .usageRestored
        case "message_held":
            guard let reason = text(facts["reason"]).flatMap(HeldReason.init) else { return nil }
            if facts["url"] != nil, url == nil {
                return nil
            }
            return .messageHeld(reason: reason, url: url)
        case "message_unread":
            return .messageUnread
        case "message_failed":
            return .messageFailed
        case "secret":
            // Always for the reader: with someone else's name, the message shows as its text.
            guard facts["for"] == nil, let secret = Self.secret(from: facts) else { return nil }
            return .secret(secret)
        default:
            return nil
        }
    }
    
    private static func secret(from facts: [String: Any]) -> Secret? {
        // Read as it is, unlike the other texts: a space or a line break may be part of it.
        guard let title = text(facts["title"]), let value = facts["value"] as? String, !value.isEmpty,
              // The limits of the web, which counts UTF-16 units.
              title.utf16.count <= 120, value.utf16.count <= 4096,
              let expiresAt = positive(facts["expires_at"]).flatMap(Int.init(exactly:)) else {
            return nil
        }
        return Secret(title: title, value: value, expiresAt: Date(timeIntervalSince1970: Double(expiresAt) / 1000))
    }
    
    /// A card looks like it comes from the platform: its button only ever leads to ours.
    private static func trustedURL(_ value: Any?, domains: [String]) -> URL? {
        guard let string = value as? String,
              // Browsers read a backslash as a slash, which would change the host.
              !string.contains(where: { $0 == "\\" || $0.isWhitespace }),
              let url = URL(string: string),
              url.scheme?.lowercased() == "https",
              url.user() == nil, url.password() == nil,
              let host = url.host()?.lowercased() else {
            return nil
        }
        return domains.contains { host == $0 || host.hasSuffix(".\($0)") } ? url : nil
    }
    
    private static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    
    private static func positive(_ value: Any?) -> Double? {
        // JSON booleans are numbers too for Foundation.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue > 0 else { return nil }
        return number.doubleValue
    }
    
    private static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
}
