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

/// Leveragers: choosing who answers in a room when creating it.
struct CreateRoomScreenAgentTests {
    private let me = "@camille:chat.example"
    private var viewModel: CreateRoomScreenViewModel!
    private var clientProxy: ClientProxyMock!
    private var spaceService: SpaceServiceProxyMock!
    
    private var context: CreateRoomScreenViewModel.Context {
        viewModel.context
    }
    
    @Test("Without a list the screen and the calls are the ones of before")
    mutating func noList() async throws {
        setupViewModel(offerEvent: nil)
        try await waitForSpace()
        context.send(viewAction: .updateRoomName("A"))
        context.roomTopic = "Topic"
        
        let deferred = deferFulfillment(viewModel.actions) { $0.createdRoomID == "1" }
        context.send(viewAction: .createRoom)
        try await deferred.fulfill()
        
        #expect(context.viewState.agentOffer == nil)
        #expect(spaceService.addChildToCallsCount == 1)
        #expect(!clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONCalled)
        #expect(clientProxy.createRoomReceivedParameters?.topic == "Topic")
    }
    
    @Test("The main agent is chosen from the start, and the choice leaves in the first event")
    mutating func defaultChoice() async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: ["Hibiki"], userID: me))
        try await waitForOffer()
        #expect(context.agentChoice == .agent(name: "main"))
        #expect(!context.viewState.canCreateRoom)
        context.send(viewAction: .updateRoomName("A"))
        #expect(context.viewState.canCreateRoom)
        
        try await createRoomWithAgent()
        
        let sent = clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReceivedInvocations
        #expect(sent.count == 2)
        #expect(sent.first?.roomID == context.selectedSpace?.id)
        #expect(sent.first?.eventType == "m.space.child")
        #expect(sent.first?.stateKey == "1")
        #expect(sent.first?.contentJSON == #"{"com.leveragers.agent":{"name":"main","v":1},"suggested":false,"via":["chat.example"]}"#)
        #expect(sent.last?.roomID == "1")
        #expect(sent.last?.eventType == "m.space.parent")
        #expect(sent.last?.stateKey == context.selectedSpace?.id)
        #expect(sent.last?.contentJSON == #"{"canonical":true,"via":["chat.example"]}"#)
        #expect(!spaceService.addChildToCalled)
    }
    
    @Test("Another agent can be chosen")
    mutating func otherAgent() async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: ["Hibiki"], userID: me))
        try await waitForOffer()
        context.send(viewAction: .updateRoomName("A"))
        context.agentChoice = .agent(name: "agent0")
        
        try await createRoomWithAgent()
        #expect(firstSentContent?.contains(#""com.leveragers.agent":{"name":"agent0","v":1}"#) == true)
    }
    
    @Test("The room of a new agent can go without a name", arguments: [
        ("", "\"new\":true,\"unnamed\":true,\"v\":1"),
        ("A", "\"new\":true,\"v\":1")
    ])
    mutating func newAgent(name: String, request: String) async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: ["Hibiki"], userID: me))
        try await waitForOffer()
        context.send(viewAction: .updateRoomName(name))
        context.agentChoice = .new
        #expect(context.viewState.isNameOptional)
        #expect(context.viewState.canCreateRoom)
        
        try await createRoomWithAgent()
        #expect(clientProxy.createRoomReceivedParameters?.name == (name.isEmpty ? LeveragersL10n.roomAgentUnnamedRoom : name))
        #expect(firstSentContent?.contains(request) == true)
    }
    
    @Test("With a single agent, the room of a new one is created at once")
    mutating func singleAgent() async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: [], userID: me))
        try await waitForOffer()
        
        try await createRoomWithAgent(action: .createRoomWithNewAgent)
        #expect(firstSentContent?.contains(#""new":true"#) == true)
    }
    
    @Test("Only the event that failed is sent again")
    mutating func parentRetried() async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: ["Hibiki"], userID: me))
        try await waitForOffer()
        context.send(viewAction: .updateRoomName("A"))
        var failures = 2
        clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONClosure = { _, eventType, _, _ in
            guard eventType == "m.space.parent", failures > 0 else { return .success(()) }
            failures -= 1
            return .failure(.forbiddenAccess)
        }
        
        try await createRoomWithAgent()
        #expect(clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReceivedInvocations.map(\.eventType)
            == ["m.space.child", "m.space.parent", "m.space.parent", "m.space.parent"])
    }
    
    @Test("A room that can't be added to its space is taken out of it and left")
    mutating func addFailure() async throws {
        setupViewModel(offerEvent: AgentOffer.mockEventJSON(labels: ["Hibiki"], userID: me))
        try await waitForOffer()
        context.send(viewAction: .updateRoomName("A"))
        clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReturnValue = .failure(.forbiddenAccess)
        
        let deferred = deferFulfillment(context.$viewState) { $0.bindings.alertInfo?.id == .failedAddingRoomToSpace }
        context.send(viewAction: .createRoom)
        try await deferred.fulfill()
        
        #expect(clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONCallsCount == 3)
        #expect(spaceService.removeChildFromCalled)
        #expect(clientProxy.roomAgentStore["1"] == nil)
    }
    
    // MARK: - Helpers
    
    private var firstSentContent: String? {
        clientProxy.leveragersSendStateEventRoomIDEventTypeStateKeyContentJSONReceivedInvocations.first?.contentJSON
    }
    
    private func waitForSpace() async throws {
        try await deferFulfillment(context.$viewState) { !$0.isLoadingEditableSpaces && $0.bindings.selectedSpace != nil }.fulfill()
    }
    
    private func waitForOffer() async throws {
        try await deferFulfillment(context.$viewState) { $0.agentOffer != nil && $0.bindings.agentChoice != nil }.fulfill()
    }
    
    private func createRoomWithAgent(action: CreateRoomScreenViewAction = .createRoom) async throws {
        let deferred = deferFulfillment(viewModel.actions) { $0.createdRoomWithAgentID == "1" }
        context.send(viewAction: action)
        try await deferred.fulfill()
        guard case .request = clientProxy.roomAgentStore["1"] else {
            Issue.record("The request should be known when the room opens.")
            return
        }
    }
    
    private mutating func setupViewModel(offerEvent: String?) {
        let spaces = [SpaceServiceRoom].mockJoinedSpaces2
        spaceService = SpaceServiceProxyMock(.init(editableSpaces: spaces))
        var stateEvents = [[String]: String]()
        stateEvents[[spaces[0].id, AgentOffer.eventType, ""]] = offerEvent
        clientProxy = ClientProxyMock(.init(userIDServerName: "chat.example", userID: me, stateEvents: stateEvents))
        clientProxy.spaceService = spaceService
        clientProxy.createRoomReturnValue = .success("1")
        let roomProxy = JoinedRoomProxyMock(.init(id: "1"))
        roomProxy.leaveRoomReturnValue = .success(())
        clientProxy.roomForIdentifierClosure = { _ in .joined(roomProxy) }
        viewModel = CreateRoomScreenViewModel(isSpace: false,
                                              spaceSelectionMode: .editableSpacesList(preSelectedSpace: nil),
                                              shouldShowCancelButton: false,
                                              userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                              appMediator: AppMediatorMock(.init()),
                                              analytics: AnalyticsServiceMock(.init()),
                                              userIndicatorController: UserIndicatorControllerMock())
        viewModel.addToSpaceRetryDelay = .zero
    }
}

private extension CreateRoomScreenViewModelAction {
    var createdRoomID: String? {
        if case .createdRoom(let roomProxy, _) = self {
            roomProxy.id
        } else {
            nil
        }
    }
    
    var createdRoomWithAgentID: String? {
        if case .createdRoomWithAgent(let roomID) = self {
            roomID
        } else {
            nil
        }
    }
}
