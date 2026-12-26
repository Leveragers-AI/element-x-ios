//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

struct RoomAgentTrackerTests {
    private let me = RoomMemberProxyMock.mockMe.userID
    private let spaceID = "!space"
    private let childKey = ["!space", "m.space.child", "!room"]
    private let membersSubject = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([RoomMemberProxyMock.mockMe])
    
    private var clientProxy: ClientProxyMock!
    private var tracker: RoomAgentTracker!
    
    @Test("A room just created waits for its agent, and opens once it has joined")
    mutating func agentJoins() async throws {
        setupTracker(record: .request(request(.agent(name: "agent0")), .mock(labels: ["Hibiki"])))
        #expect(tracker.arrivalPublisher.value?.status == .arriving)
        
        let deferred = deferFulfillment(tracker.arrivalPublisher) { $0?.status == .here }
        membersSubject.send([RoomMemberProxyMock.mockMe, agentMember("agent0")])
        try await deferred.fulfill()
        #expect(tracker.arrivalPublisher.value?.agent.label == "Hibiki")
        #expect(!clientProxy.leveragersStateEventRoomIDEventTypeStateKeyCalled)
    }
    
    @Test("The agent is said to be missing without anything else happening")
    mutating func timeout() async throws {
        setupTracker(record: .request(request(.agent(name: "agent0"), age: 29.5), .mock(labels: ["Hibiki"])))
        #expect(tracker.arrivalPublisher.value?.status == .arriving)
        
        let deferred = deferFulfillment(tracker.arrivalPublisher) { $0?.status == .missing }
        try await deferred.fulfill()
    }
    
    @Test("Asking for the main agent instead updates the event and starts the wait again")
    mutating func continueWithMainAgent() async {
        setupTracker(record: .request(request(.agent(name: "agent0"), age: 60), .mock(labels: ["Hibiki"])),
                     stateEvents: [childKey: childEvent()])
        #expect(tracker.arrivalPublisher.value?.status == .missing)
        
        #expect(await tracker.continueWithMainAgent())
        
        #expect(tracker.arrivalPublisher.value?.status == .arriving)
        #expect(tracker.arrivalPublisher.value?.agent.label == "Nagomi")
        let sent = clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReceivedArguments
        #expect(sent?.roomID == spaceID)
        #expect(sent?.stateKey == "!room")
        #expect(sent?.contentJSON.contains(#""name":"main""#) == true)
        #expect(sent?.contentJSON.contains(#""at":"#) == true)
    }
    
    @Test("A request that can't be sent changes nothing")
    mutating func askAgainFailure() async {
        setupTracker(record: .request(request(.agent(name: "agent0"), age: 60), .mock(labels: ["Hibiki"])),
                     stateEvents: [childKey: childEvent()])
        clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReturnValue = .failure(.forbiddenAccess)
        
        #expect(await !tracker.askAgain())
        #expect(tracker.arrivalPublisher.value?.status == .missing)
    }
    
    @Test("The request of a room created on another device is read from its space")
    mutating func lookUp() async throws {
        setupTracker(stateEvents: [childKey: childEvent(),
                                   [spaceID, AgentOffer.eventType, ""]: AgentOffer.mockEventJSON(labels: ["Hibiki"])])
        #expect(tracker.arrivalPublisher.value == nil)
        
        let deferred = deferFulfillment(tracker.arrivalPublisher) { $0?.status == .arriving }
        try await deferred.fulfill()
        #expect(tracker.arrivalPublisher.value?.agent.label == "Hibiki")
    }
    
    @Test("A room stays open when its request can't be read")
    mutating func lookUpFailure() async throws {
        setupTracker()
        clientProxy.leveragersStateEventRoomIDEventTypeStateKeyClosure = { _, _, _ in .failure(.forbiddenAccess) }
        
        let deferred = deferFailure(tracker.arrivalPublisher, timeout: .milliseconds(300)) { $0 != nil }
        try await deferred.fulfill()
        #expect(clientProxy.roomAgentStore["!room"] == nil)
    }
    
    @Test("An agent that was just created is found by reading the list again")
    mutating func newAgentJoins() async throws {
        setupTracker(record: .request(request(.new), .mock(labels: [])),
                     stateEvents: [[spaceID, AgentOffer.eventType, ""]: AgentOffer.mockEventJSON(labels: ["Hibiki"])])
        #expect(tracker.arrivalPublisher.value?.isCreating == true)
        
        let deferred = deferFulfillment(tracker.arrivalPublisher) { $0?.status == .here && $0?.agent.label == "Hibiki" }
        membersSubject.send([RoomMemberProxyMock.mockMe, agentMember("agent0")])
        try await deferred.fulfill()
    }
    
    // MARK: - Helpers
    
    private mutating func setupTracker(record: RoomAgentStore.Record? = nil, stateEvents: [[String]: String] = [:]) {
        clientProxy = ClientProxyMock(.init(userID: me,
                                            spaceServiceConfiguration: .init(joinedParentSpaces: [.mock(id: spaceID, isSpace: true)]),
                                            stateEvents: stateEvents))
        clientProxy.roomAgentStore["!room"] = record
        let roomProxy = JoinedRoomProxyMock(.init(id: "!room", members: [.mockMe]))
        roomProxy.membersPublisher = membersSubject.asCurrentValuePublisher()
        tracker = RoomAgentTracker(roomProxy: roomProxy, clientProxy: clientProxy)
    }
    
    private func request(_ choice: AgentChoice, age: TimeInterval = 0) -> RoomAgentRequest {
        .init(spaceID: spaceID, choice: choice, knownSince: .now.addingTimeInterval(-age))
    }
    
    private func childEvent() -> String {
        let timestamp = Int(Date.now.timeIntervalSince1970 * 1000)
        return #"{"sender":"\#(me)","origin_server_ts":\#(timestamp),"content":{"via":["matrix.org"],"com.leveragers.agent":{"v":1,"name":"agent0"}}}"#
    }
    
    private func agentMember(_ name: String) -> RoomMemberProxyMock {
        RoomMemberProxyMock(with: .init(userID: "@me.\(name):matrix.org", membership: .join))
    }
}
