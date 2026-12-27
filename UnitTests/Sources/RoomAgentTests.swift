//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing

struct RoomAgentTests {
    private let me = "@camille:chat.example"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    
    // MARK: - List
    
    @Test("The main agent comes first, then the others by the name shown, whatever the order of the server")
    func agentOrder() throws {
        let labels = ["Veille", "écriture", "Agent 10", "Finance", "Agent 2", "Dev"]
        let offer = try #require(AgentOffer(eventJSON: Data(AgentOffer.mockEventJSON(labels: labels, userID: me).utf8), userID: me))
        
        #expect(offer.agents.map(\.label) == ["Nagomi", "Agent 2", "Agent 10", "Dev", "écriture", "Finance", "Veille"])
        #expect(offer.main.name == "main")
        #expect(offer.canCreate)
    }
    
    @Test("A list that isn't valid for this person is ignored", arguments: [
        #"{"sender":"@camille.hibiki:chat.example","content":{"v":1,"users":["@camille:chat.example"],"agents":[{"name":"hibiki","mxid":"@camille.hibiki:chat.example"}]}}"#,
        #"{"sender":"@lea.main:chat.example","content":{"v":1,"users":["@camille:chat.example"],"agents":[{"name":"main","mxid":"@lea.main:chat.example"}]}}"#,
        #"{"sender":"@camille.main:chat.example","content":{"v":2,"users":["@camille:chat.example"],"agents":[{"name":"main","mxid":"@camille.main:chat.example"}]}}"#,
        #"{"sender":"@camille.main:chat.example","content":{"v":1,"users":["@lea:chat.example"],"agents":[{"name":"main","mxid":"@camille.main:chat.example"}]}}"#,
        #"{"sender":"@camille.main:chat.example","content":{"v":1,"users":["@camille:chat.example"],"agents":[{"name":"hibiki","mxid":"@camille.hibiki:chat.example"}]}}"#,
        #"{"sender":"@camille.main:chat.example","content":{"v":1,"users":["@camille:chat.example"],"agents":"main"}}"#,
        #"{"sender":"@camille.main:chat.example","content":{}}"#
    ])
    func invalidList(eventJSON: String) {
        #expect(AgentOffer(eventJSON: Data(eventJSON.utf8), userID: me) == nil)
    }
    
    @Test("Broken and repeated entries are skipped, and an agent without a label shows its name")
    func brokenEntries() throws {
        let agents = #"[null,3,{"name":"x"},{"mxid":"@y:z"},{"name":"main","mxid":"@camille.main:chat.example"},{"name":"main","label":"Copie","mxid":"@camille.copie:chat.example"}]"#
        let json = #"{"sender":"@camille.main:chat.example","content":{"v":1,"users":["@camille:chat.example"],"agents":\#(agents)}}"#
        let offer = try #require(AgentOffer(eventJSON: Data(json.utf8), userID: me))
        
        #expect(offer.agents.map(\.label) == ["main"])
        #expect(!offer.canCreate)
    }
    
    @Test("The main agent of an older account bears the first part of the person's name only")
    func olderAccount() {
        let json = #"{"sender":"@camille.main:chat.example","content":{"v":1,"users":["@camille.durand:chat.example"],"agents":[{"name":"main","mxid":"@camille.main:chat.example"}]}}"#
        #expect(AgentOffer(eventJSON: Data(json.utf8), userID: "@camille.durand:chat.example") != nil)
    }
    
    @Test("The search ignores case and accents, keeps the order, and the chosen agent stays in sight")
    func search() {
        let offer = AgentOffer.mock(labels: ["Veille", "écriture", "Agent 10", "Agent 2"])
        
        #expect(offer.agents(matching: " ECRI ", choice: nil).matches.map(\.label) == ["écriture"])
        #expect(offer.agents(matching: "agent", choice: nil).matches.map(\.label) == ["Agent 2", "Agent 10"])
        
        let (matches, chosen) = offer.agents(matching: "agent", choice: .agent(name: "main"))
        #expect(matches.map(\.label) == ["Agent 2", "Agent 10"])
        #expect(chosen?.label == "Nagomi")
        #expect(offer.agents(matching: "nagomi", choice: .agent(name: "main")).chosen == nil)
        #expect(offer.agents(matching: "zzz", choice: .new).matches.isEmpty)
    }
    
    @Test("The search field shows from 7 agents", arguments: [(6, false), (7, true)])
    func searchField(count: Int, isSearchable: Bool) {
        let offer = AgentOffer.mock(labels: (1..<count).map { "Agent \($0)" })
        #expect(offer.agents.count == count)
        #expect(offer.isSearchable == isSearchable)
    }
    
    // MARK: - Request
    
    @Test("Asking again keeps the rest of the event, adds the date, and keeps unnamed for a new agent only")
    func askingAgain() throws {
        let event = Data(#"{"content":{"via":["chat.example"],"order":"a","com.leveragers.agent":{"v":1,"new":true,"unnamed":true}}}"#.utf8)
        
        let retried = try content(#require(RoomAgentRequest.childContent(askingAgain: .new, eventJSON: event, now: now)))
        #expect(retried == ["via": ["chat.example"], "order": "a",
                            "com.leveragers.agent": ["v": 1, "new": true, "unnamed": true, "at": 1_800_000_000_000]] as NSDictionary)
        
        let main = try content(#require(RoomAgentRequest.childContent(askingAgain: .agent(name: "main"), eventJSON: event, now: now)))
        #expect(main == ["via": ["chat.example"], "order": "a",
                         "com.leveragers.agent": ["v": 1, "name": "main", "at": 1_800_000_000_000]] as NSDictionary)
    }
    
    @Test("A room without a choice, or with one written by somebody else, has no request", arguments: [
        #"{"sender":"@camille:chat.example","origin_server_ts":1,"content":{"via":["chat.example"]}}"#,
        #"{"sender":"@camille.main:chat.example","origin_server_ts":1,"content":{"com.leveragers.agent":{"v":1,"name":"agent0"}}}"#
    ])
    func noRequest(eventJSON: String) {
        #expect(RoomAgentRequest(eventJSON: Data(eventJSON.utf8), spaceID: "!space", userID: me, now: now) == nil)
    }
    
    // MARK: - Arrival
    
    @Test("The agent is on its way, then missing after 30 seconds, then forgotten after 10 minutes",
          arguments: [(0.0, RoomAgentArrival.Status.arriving), (29, .arriving), (30, .missing), (599, .missing), (600, nil)])
    func delays(age: TimeInterval, status: RoomAgentArrival.Status?) {
        let arrival = arrival(.agent(name: "agent0"), age: age)
        #expect(arrival?.status == status)
        #expect(arrival?.agent.label == (status == nil ? nil : "Hibiki"))
    }
    
    @Test("The older of the two ages counts, whether the clock of the phone is ahead or behind")
    func wrongClock() {
        #expect(arrival(.agent(name: "agent0"), age: 0, serverAge: -3600)?.status == .arriving)
        #expect(arrival(.agent(name: "agent0"), age: 30, serverAge: -3600)?.status == .missing)
        #expect(arrival(.agent(name: "agent0"), age: 0, serverAge: 3600) == nil)
    }
    
    @Test("The agent asked for answers, even next to the main one")
    func here() {
        let alone = arrival(.agent(name: "agent0"), others: [("agent0", .join)])
        #expect(alone?.status == .here)
        #expect(alone?.isComposerClosed == false)
        #expect(arrival(.agent(name: "agent0"), others: [("main", .join), ("agent0", .join)])?.agent.label == "Hibiki")
        #expect(arrival(.agent(name: "main"), others: [("main", .join), ("agent0", .join)])?.agent.label == "Nagomi")
        #expect(arrival(.agent(name: "agent0"), others: [("agent0", .invite)])?.status == .arriving)
    }
    
    @Test("For a new agent the main one comes first, then the new one takes over")
    func newAgent() {
        #expect(arrival(.new)?.agent.label == "Nagomi")
        #expect(arrival(.new, others: [("main", .join)])?.isCreating == true)
        
        let created = arrival(.new, others: [("main", .join), ("agent0", .join)])
        #expect(created?.agent.label == "Hibiki")
        #expect(created?.isCreating == false)
    }
    
    @Test("The room is an ordinary one when the agent left the list, or somebody else is or was there")
    func ordinaryRoom() {
        #expect(arrival(.agent(name: "retired")) == nil)
        #expect(arrival(.agent(name: "agent0"), others: [("lea", .join)]) == nil)
        #expect(arrival(.agent(name: "agent0"), others: [("lea", .leave)]) == nil)
        #expect(arrival(.agent(name: "agent0"), others: [("agent0", .leave)]) == nil)
    }
    
    // MARK: - Helpers
    
    private func arrival(_ choice: AgentChoice,
                         age: TimeInterval = 0,
                         serverAge: TimeInterval? = nil,
                         others: [(name: String, membership: MembershipState)] = []) -> RoomAgentArrival? {
        let request = RoomAgentRequest(spaceID: "!space",
                                       choice: choice,
                                       serverDate: serverAge.map { now.addingTimeInterval(-$0) },
                                       knownSince: now.addingTimeInterval(-age))
        let members = [RoomMemberProxyMock(with: .init(userID: me, membership: .join))] + others.map {
            RoomMemberProxyMock(with: .init(userID: "@camille.\($0.name):chat.example", membership: $0.membership))
        }
        return RoomAgentArrival(request: request,
                                offer: .mock(labels: ["Hibiki"], userID: me),
                                members: members,
                                ownUserID: me,
                                now: now)
    }
    
    private func content(_ json: String) throws -> NSDictionary {
        try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }
}
