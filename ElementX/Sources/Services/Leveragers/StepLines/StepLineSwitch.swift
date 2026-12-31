//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: whether our server shows the steps of the agents to the person signed in, as it says in their Space.
final class StepLineSwitch {
    /// The one of the active account.
    private static var current: (switch: StepLineSwitch, clientProxy: ClientProxyProtocol)?
    /// Between two readings: our server itself takes ten minutes to write a change.
    private static let readingInterval: TimeInterval = 300
    
    /// The rooms opened since the app started, by ID.
    var rooms: [String: StepLineRoom] = [:]
    
    private let userID: String
    /// The whole `LeveragersFeatures` event of a Space, `nil` when it has none.
    private let event: (_ spaceID: String) async -> Result<Data?, ClientProxyError>
    private let spaceIDs: () -> [String]
    private var known: (mainAgent: AgentAccount?, date: Date)?
    
    static func shared(for userSession: UserSessionProtocol) -> StepLineSwitch {
        let clientProxy = userSession.clientProxy
        if let current, current.clientProxy === clientProxy {
            return current.switch
        }
        let new = StepLineSwitch(userID: clientProxy.userID) { [weak clientProxy] in
            clientProxy?.spaceService.topLevelSpacesPublisher.value.map(\.id) ?? []
        } event: { [weak clientProxy] in
            await clientProxy?.leveragersStateEvent(roomID: $0, eventType: LeveragersFeatures.eventType, stateKey: "") ?? .success(nil)
        }
        current = (new, clientProxy)
        return new
    }
    
    init(userID: String, spaceIDs: @escaping () -> [String], event: @escaping (_ spaceID: String) async -> Result<Data?, ClientProxyError>) {
        self.userID = userID
        self.spaceIDs = spaceIDs
        self.event = event
    }
    
    /// The main agent that says it is on, `nil` when it is off or was never told.
    func mainAgent() async -> AgentAccount? {
        if let known, Date().timeIntervalSince(known.date) < Self.readingInterval {
            return known.mainAgent
        }
        let spaceIDs = spaceIDs()
        var isCertain = !spaceIDs.isEmpty
        for spaceID in spaceIDs {
            switch await event(spaceID) {
            case .success(let event):
                guard let mainAgent = event.flatMap(mainAgent(inEventJSON:)) else { continue }
                known = (mainAgent, .now)
                return mainAgent
            case .failure:
                isCertain = false
            }
        }
        // A Space that can't be read for a moment changes nothing to what was known.
        guard isCertain else { return known?.mainAgent }
        known = (nil, .now)
        return nil
    }
    
    /// Anyone else may write in a Space the person joined: only their own agent is believed.
    private func mainAgent(inEventJSON eventJSON: Data) -> AgentAccount? {
        guard let event = try? JSONSerialization.jsonObject(with: eventJSON) as? [String: Any],
              let sender = (event["sender"] as? String).flatMap(AgentAccount.init(userID:)), sender.isMain(of: userID),
              let content = event["content"] as? [String: Any],
              content["v"] as? Int == 1,
              content["steps"] as? Bool == true,
              (content["users"] as? [Any])?.contains(where: { $0 as? String == userID }) == true else { return nil }
        return sender
    }
}
