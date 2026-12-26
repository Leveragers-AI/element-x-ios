//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: an agent that can answer in a room.
nonisolated struct SpaceAgent: Identifiable, Equatable {
    let name: String
    let label: String
    let mxid: String
    let description: String?
    let isMain: Bool
    var avatarURL: URL?
    
    var id: String {
        name
    }
}

/// Leveragers: who answers in a room about to be created.
nonisolated enum AgentChoice: Equatable {
    /// An agent of the list.
    case agent(name: String)
    /// A new agent, that the main one creates with the person.
    case new
}

/// Leveragers: the agents our server lists in a Space for a person. Its formats are in LEVERAGERS.md.
nonisolated struct AgentOffer: Equatable {
    static let eventType = "com.leveragers.agents"
    
    /// The main agent first, then the others in alphabetical order. Never empty.
    private(set) var agents: [SpaceAgent]
    /// Whether a room can be opened to create a new agent.
    let canCreate: Bool
    
    var main: SpaceAgent {
        agents[0]
    }
    
    /// Whether the list is long enough for a search field.
    var isSearchable: Bool {
        agents.count >= 7
    }
    
    func agent(for choice: AgentChoice) -> SpaceAgent? {
        switch choice {
        case .agent(let name): agents.first { $0.name == name }
        case .new: main
        }
    }
    
    func withAvatars(_ avatarURLs: [String: URL]) -> AgentOffer {
        var offer = self
        for index in offer.agents.indices {
            offer.agents[index].avatarURL = avatarURLs[offer.agents[index].mxid]
        }
        return offer
    }
    
    /// The agents whose name or description has the query, then the chosen one: the room is created with it.
    func agents(matching query: String, choice: AgentChoice?) -> (matches: [SpaceAgent], chosen: SpaceAgent?) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return (agents, nil) }
        let matches = agents.filter { agent in
            "\(agent.label) \(agent.description ?? "")"
                .range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) != nil
        }
        let chosen = agents.first { choice == .agent(name: $0.name) && !matches.contains($0) }
        return (matches, chosen)
    }
}

nonisolated extension AgentOffer {
    /// The list in this state event, `nil` when there is nothing to choose from.
    init?(eventJSON: Data, userID: String) {
        guard let event = try? JSONSerialization.jsonObject(with: eventJSON) as? [String: Any],
              let sender = event["sender"] as? String,
              let content = event["content"] as? [String: Any],
              content["v"] as? Int == 1,
              // Anyone else may write in a Space they joined.
              Self.isMainAgent(sender, of: userID),
              (content["users"] as? [Any])?.contains(where: { $0 as? String == userID }) == true,
              let entries = content["agents"] as? [Any] else { return nil }
        
        var agents = [SpaceAgent]()
        for case let entry as [String: Any] in entries {
            guard let name = Self.text(entry["name"]),
                  let mxid = Self.text(entry["mxid"]),
                  !agents.contains(where: { $0.name == name }) else { continue }
            agents.append(SpaceAgent(name: name,
                                     label: Self.text(entry["label"]) ?? name,
                                     mxid: mxid,
                                     description: Self.text(entry["description"]),
                                     isMain: mxid == sender))
        }
        
        guard let main = agents.first(where: \.isMain) else { return nil }
        let others = agents
            .filter { $0 != main }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        self.init(agents: [main] + others, canCreate: content["create"] as? Bool == true)
    }
    
    /// Whether this is the account `@person.main:server`. The oldest bear the first part of the person's name only.
    private static func isMainAgent(_ sender: String, of userID: String) -> Bool {
        guard let match = sender.wholeMatch(of: /(@[^:]+)\.main(:.+)/) else { return false }
        let (person, server) = (match.1, match.2)
        return userID == person + server || (userID.hasPrefix(person + ".") && userID.hasSuffix(server))
    }
    
    fileprivate static func text(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}

/// Leveragers: the choice written in the event that adds a room to its Space, the one our server waits for to send
/// an agent in.
nonisolated struct RoomAgentRequest: Equatable {
    static let spaceChildEventType = "m.space.child"
    static let spaceParentEventType = "m.space.parent"
    static let contentKey = "com.leveragers.agent"
    
    let spaceID: String
    let choice: AgentChoice
    /// The date given by the server, when the event was read from it.
    var serverDate: Date?
    /// When this device sent the request, or read it.
    let knownSince: Date
    
    /// How old the request is. The clock of the phone may be wrong: the older of the two ages is the right one.
    func age(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(knownSince), serverDate.map { now.timeIntervalSince($0) } ?? 0)
    }
}

nonisolated extension RoomAgentRequest {
    /// The choice in this `m.space.child`, `nil` when there is none or when somebody else wrote it.
    init?(eventJSON: Data, spaceID: String, userID: String, now: Date) {
        guard let event = try? JSONSerialization.jsonObject(with: eventJSON) as? [String: Any],
              event["sender"] as? String == userID,
              let content = event["content"] as? [String: Any],
              let asked = content[Self.contentKey] as? [String: Any],
              let timestamp = event["origin_server_ts"] as? Double else { return nil }
        
        let choice: AgentChoice
        if asked["new"] as? Bool == true {
            choice = .new
        } else if let name = AgentOffer.text(asked["name"]) {
            choice = .agent(name: name)
        } else {
            return nil
        }
        self.init(spaceID: spaceID, choice: choice, serverDate: Date(timeIntervalSince1970: timestamp / 1000), knownSince: now)
    }
    
    /// The `m.space.child` of a new room. `isUnnamed`: the room is to take the name of the new agent.
    static func childContent(choice: AgentChoice, isUnnamed: Bool, serverName: String) -> String? {
        json(["via": [serverName],
              "suggested": false,
              contentKey: requestContent(choice: choice, isUnnamed: isUnnamed)])
    }
    
    /// The `m.space.parent` of a new room.
    static func parentContent(serverName: String) -> String? {
        json(["via": [serverName], "canonical": true])
    }
    
    /// The current `m.space.child` of a room with another request, everything else in it being kept.
    static func childContent(askingAgain choice: AgentChoice, eventJSON: Data, now: Date) -> String? {
        guard let event = try? JSONSerialization.jsonObject(with: eventJSON) as? [String: Any],
              var content = event["content"] as? [String: Any],
              // Without it the room was taken out of the Space.
              content["via"] != nil else { return nil }
        let isUnnamed = (content[contentKey] as? [String: Any])?["unnamed"] as? Bool == true
        var request = requestContent(choice: choice, isUnnamed: isUnnamed)
        // The server drops a state event identical to the current one: the date makes each request a new one.
        request["at"] = Int(now.timeIntervalSince1970 * 1000)
        content[contentKey] = request
        return json(content)
    }
    
    private static func requestContent(choice: AgentChoice, isUnnamed: Bool) -> [String: Any] {
        switch choice {
        case .agent(let name): ["v": 1, "name": name]
        case .new: isUnnamed ? ["v": 1, "new": true, "unnamed": true] : ["v": 1, "new": true]
        }
    }
    
    private static func json(_ content: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: content, options: .sortedKeys) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Leveragers: where the agent chosen for a room is.
nonisolated struct RoomAgentArrival: Equatable {
    enum Status: Equatable {
        case arriving
        /// It should have joined by now.
        case missing
        case here
    }
    
    /// Past this, an agent that has not joined is said to be missing.
    static let timeout: TimeInterval = 30
    /// Past this, the room is an ordinary one again: nobody stays in front of a closed composer.
    static let forgottenAfter: TimeInterval = 600
    
    let status: Status
    let agent: SpaceAgent
    let main: SpaceAgent
    /// Whether the main agent is there to create a new one.
    let isCreating: Bool
    /// When the status changes by itself, in seconds.
    var nextChange: TimeInterval?
    
    /// The room is encrypted: what is written before the agent has joined would never reach it.
    var isComposerClosed: Bool {
        status != .here
    }
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.status == rhs.status && lhs.agent == rhs.agent && lhs.main == rhs.main && lhs.isCreating == rhs.isCreating
    }
}

nonisolated extension RoomAgentArrival {
    /// `nil` when the room is an ordinary one.
    init?(request: RoomAgentRequest, offer: AgentOffer, members: [RoomMemberProxyProtocol], ownUserID: String, now: Date) {
        let wantsNew = request.choice == .new
        let wanted = offer.agent(for: request.choice)
        
        let joinedIDs = Set(members.filter { $0.membership == .join }.map(\.userID))
        let joined = offer.agents.filter { joinedIDs.contains($0.mxid) }
        // While a room changes hands both agents are in it: the one asked for, or the one that was just created.
        let asked = wantsNew ? nil : joined.first { $0 == wanted }
        if var agent = asked ?? joined.first(where: { !$0.isMain }) ?? joined.first {
            agent.avatarURL = members.first { $0.userID == agent.mxid }?.avatarURL ?? agent.avatarURL
            self.init(status: .here, agent: agent, main: offer.main, isCreating: wantsNew && agent.isMain)
            return
        }
        
        // Somebody else is there or was there: whatever happened since, this is no longer an arrival.
        let hasOthers = members.contains { $0.userID != ownUserID && $0.membership != .invite }
        let age = request.age(at: now)
        guard let wanted, !hasOthers, age < Self.forgottenAfter else { return nil }
        
        let isMissing = age >= Self.timeout
        self.init(status: isMissing ? .missing : .arriving,
                  agent: wanted,
                  main: offer.main,
                  isCreating: wantsNew,
                  nextChange: (isMissing ? Self.forgottenAfter : Self.timeout) - age)
    }
}
