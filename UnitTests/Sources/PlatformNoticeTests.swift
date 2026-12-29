//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct PlatformNoticeTests {
    private static let url = "https://ventes-lea.leveragers.app"
    private static let pageURL = "https://app.leveragers.com/x"
    private let app: [String: Any] = ["kind": "app_shared", "by": "Léa", "app": "ventes", "title": "Ventes", "url": url]
    
    @Test("The facts of a shared app are read, a blank description is none and its name defaults to its title")
    func sharedApp() throws {
        let url = try #require(URL(string: Self.url))
        #expect(notice(app.merging(["v": 1, "description": " "]) { $1 })
            == PlatformNotice(kind: .appShared(by: "Léa", app: "ventes", title: "Ventes", description: nil, url: url)))
        #expect(notice(app.merging(["app": ""]) { $1 })?.kind
            == .appShared(by: "Léa", app: "Ventes", title: "Ventes", description: nil, url: url))
    }
    
    @Test("Some cards need nothing more than their kind", arguments: [("claude_restored", PlatformNotice.Kind.claudeRestored),
                                                                      ("usage_restored", .usageRestored),
                                                                      ("message_unread", .messageUnread),
                                                                      ("message_failed", .messageFailed)])
    func kindOnly(name: String, kind: PlatformNotice.Kind) {
        #expect(notice(["kind": name]) == PlatformNotice(kind: kind))
    }
    
    @Test("The person a message is about is read on any card, and the text shows when it can't be")
    func personConcerned() {
        #expect(notice(["kind": "message_failed", "for": "@lea:example.org"]) == PlatformNotice(kind: .messageFailed, personID: "@lea:example.org"))
        #expect(notice(app.merging(["for": "@lea:example.org"]) { $1 })?.personID == "@lea:example.org")
        #expect(notice(["kind": "message_failed", "for": 12]) == nil)
        #expect(notice(["kind": "message_failed", "for": ""]) == nil)
        #expect(notice(["kind": "message_failed", "for": NSNull()]) == nil)
    }
    
    @Test("A message without facts, or with missing ones, is left to its text")
    func missingFacts() {
        #expect(PlatformNotice(eventJSON: nil) == nil)
        #expect(PlatformNotice(eventJSON: #"{"content":{"msgtype":"m.text","body":"com.leveragers.notice"}}"#) == nil)
        #expect(PlatformNotice(eventJSON: #"{"content":{"com.leveragers.notice":"app_shared"}}"#) == nil)
        #expect(notice(app.merging(["by": ""]) { $1 }) == nil)
        #expect(notice(app.merging(["title": 12]) { $1 }) == nil)
        #expect(notice(["kind": "something_new"]) == nil)
        for kind in ["key_request", "connect_request", "integration_broken"] {
            #expect(notice(["kind": kind, "url": Self.pageURL]) == nil)
        }
        #expect(notice(["kind": "message_held"]) == nil)
        #expect(notice(["kind": "message_held", "reason": "mood"]) == nil)
    }
    
    @Test("No card is drawn whose button would lead elsewhere than to us", arguments: ["http://ventes-lea.leveragers.app",
                                                                                       "https://leveragers.app.example.org",
                                                                                       "https://leveragers.com.exemple.fr",
                                                                                       "https://fauxleveragers.com",
                                                                                       "https://leveragers.com@example.org",
                                                                                       "https://example.org\\@leveragers.com",
                                                                                       "https://user:pass@app.leveragers.com",
                                                                                       "javascript:alert(1)",
                                                                                       "/agents",
                                                                                       nil])
    func untrustedURL(url: String?) {
        let facts: [[String: Any]] = [app,
                                      ["kind": "key_request", "service": "Axonaut"],
                                      ["kind": "skill_shared", "by": "Léa", "title": "relances"],
                                      ["kind": "connect_request", "service": "Gmail"],
                                      ["kind": "integration_broken", "service": "Gmail"],
                                      ["kind": "claude_login"]]
        for var facts in facts {
            facts["url"] = Self.pageURL
            #expect(notice(facts) != nil)
            facts["url"] = url
            #expect(notice(facts) == nil)
        }
    }
    
    @Test("Only the card of a shared app leads to an app, which anyone can publish")
    func appURL() {
        #expect(notice(app) != nil)
        for facts in [["kind": "key_request", "service": "Axonaut"],
                      ["kind": "skill_shared", "by": "Léa", "title": "relances"],
                      ["kind": "connect_request", "service": "Gmail"],
                      ["kind": "integration_broken", "service": "Gmail"],
                      ["kind": "claude_login"],
                      ["kind": "message_held", "reason": "claude_login"]] {
            #expect(notice(facts.merging(["url": Self.pageURL]) { $1 }) != nil)
            #expect(notice(facts.merging(["url": Self.url]) { $1 }) == nil)
        }
    }
    
    @Test("A held message needs no address, but refuses one that isn't ours")
    func heldMessage() {
        #expect(notice(["kind": "message_held", "reason": "claude_login"])?.kind == .messageHeld(reason: .claudeLogin, url: nil))
        #expect(notice(["kind": "message_held", "reason": "limit"])?.kind == .messageHeld(reason: .limit, url: nil))
        #expect(notice(["kind": "message_held", "reason": "claude_login", "url": Self.pageURL])?.kind
            == .messageHeld(reason: .claudeLogin, url: URL(string: Self.pageURL)))
        #expect(notice(["kind": "message_held", "reason": "claude_login", "url": "https://example.org"]) == nil)
    }
    
    @Test("A usage limit is read with or without its reset time")
    func usageLimit() {
        #expect(notice(["kind": "usage_limit", "resets_at": 1000, "will_resume": true])?.kind
            == .usageLimit(resetsAt: Date(timeIntervalSince1970: 1), willResume: true))
        #expect(notice(["kind": "usage_limit", "resets_at": "soon", "will_resume": 1])?.kind == .usageLimit(resetsAt: nil, willResume: false))
    }
    
    @Test("The facts of an edited message are those of its new content")
    func editedMessage() {
        let edit = #"{"content":{"body":"* text","m.new_content":{"body":"text","com.leveragers.notice":{"kind":"usage_restored"}}}}"#
        #expect(PlatformNotice(eventJSON: edit)?.kind == .usageRestored)
        let editWithoutFacts = #"{"content":{"com.leveragers.notice":{"kind":"usage_restored"},"m.new_content":{"body":"text"}}}"#
        #expect(PlatformNotice(eventJSON: editWithoutFacts) == nil)
    }
    
    // MARK: - Secrets
    
    private let secret: [String: Any] = ["v": 1, "kind": "secret", "title": "Example key", "value": "example", "expires_at": 1_798_550_640_000]
    
    @Test("A secret's value is read as it is, with its spaces and its lines")
    func secretValue() {
        for value in ["example", "  two  words \n\n\tand a line \n", " ", String(repeating: "a", count: 4096)] {
            #expect(notice(secret.merging(["value": value]) { $1 })
                == PlatformNotice(kind: .secret(.init(title: "Example key", value: value, expiresAt: Date(timeIntervalSince1970: 1_798_550_640)))))
        }
    }
    
    @Test("A secret with a missing or invalid fact is left to its text")
    func invalidSecret() {
        for key in ["title", "value", "expires_at"] {
            #expect(notice(secret.filter { $0.key != key }) == nil, "\(key)")
        }
        let invalidFacts: [(String, Any)] = [("title", " "), ("title", 12), ("title", String(repeating: "a", count: 121)),
                                             ("value", ""), ("value", 12), ("value", String(repeating: "a", count: 4097)),
                                             ("expires_at", "1798550640000"), ("expires_at", 0), ("expires_at", -1), ("expires_at", 1.5),
                                             ("expires_at", 1e300), ("expires_at", true), ("for", "@lea:example.org")]
        for (key, value) in invalidFacts {
            #expect(notice(secret.merging([key: value]) { $1 }) == nil, "\(key): \(value)")
        }
    }
    
    @Test("Printing a secret, or anything that holds it, never gives its value")
    func printedSecret() throws {
        let notice = try #require(notice(secret.merging(["value": "never-printed"]) { $1 }))
        var dumped = ""
        dump(notice, to: &dumped)
        for text in [String(describing: notice), String(reflecting: notice), dumped] {
            #expect(!text.contains("never-printed"))
        }
    }
    
    // MARK: - Helpers
    
    private func notice(_ facts: [String: Any]) -> PlatformNotice? {
        let event = ["content": ["msgtype": "m.notice", "body": "text", PlatformNotice.contentKey: facts]]
        guard let data = try? JSONSerialization.data(withJSONObject: event) else { return nil }
        return PlatformNotice(eventJSON: String(data: data, encoding: .utf8))
    }
}
