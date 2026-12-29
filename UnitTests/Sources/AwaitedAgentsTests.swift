//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDKMocks
import SwiftUI
import Testing

struct AwaitedAgentsTests {
    private let clientProxy = ClientProxyMock(.init(userID: RoomMemberProxyMock.mockMe.userID))
    private let userIndicatorController = UserIndicatorControllerMock()
    private let membersSubject = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([RoomMemberProxyMock.mockMe])
    private let timeline = TimelineProxyMock(.init())
    
    init() {
        clientProxy.roomForIdentifierClosure = { [membersSubject, timeline] roomID in
            let roomProxy = JoinedRoomProxyMock(.init(id: roomID, members: [.mockMe]))
            roomProxy.membersPublisher = membersSubject.asCurrentValuePublisher()
            roomProxy.timeline = timeline
            return .joined(roomProxy)
        }
        timeline.sendMessageEventContentReturnValue = .success(())
        waitForAgent(inRoom: "2")
    }
    
    @Test("A room can't be picked while its agent is on the way, and can be once it has joined")
    func forwardingList() async throws {
        let viewModel = makeForwardingViewModel()
        let context = viewModel.context
        
        let deferredArrival = deferFulfillment(context.$viewState) { $0.awaitedAgents["2"] != nil }
        try await deferredArrival.fulfill()
        #expect(context.viewState.awaitedAgents["2"]?.unavailableDescription == LeveragersL10n.roomAgentArrivingBar("Hibiki"))
        #expect(context.viewState.awaitedAgents.count == 1, "The other rooms are left as they were.")
        
        context.send(viewAction: .selectRoom(roomID: "2"))
        context.send(viewAction: .selectRoom(roomID: "3"))
        #expect(context.viewState.selectedRoomIDs == ["3"])
        
        let deferredJoin = deferFulfillment(context.$viewState) { $0.awaitedAgents.isEmpty }
        membersSubject.send([RoomMemberProxyMock.mockMe, RoomMemberProxyMock(with: .init(userID: "@me.agent0:matrix.org", membership: .join))])
        try await deferredJoin.fulfill()
        
        context.send(viewAction: .selectRoom(roomID: "2"))
        #expect(context.viewState.selectedRoomIDs == ["2", "3"])
    }
    
    @Test("The same goes for the rooms listed when sharing from another app")
    func shareList() async throws {
        let userSession = UserSessionMock(.init(clientProxy: clientProxy))
        clientProxy.alternateRoomSummaryProvider = RoomSummaryProviderMock(.init(state: .loaded(.mockRooms)))
        let viewModel = RoomSelectionScreenViewModel(payload: .text(roomID: nil, text: "Hello"),
                                                     userSession: userSession,
                                                     sessionsPublisher: .init([userSession]),
                                                     appMediator: AppMediatorMock(.init()),
                                                     userIndicatorController: userIndicatorController)
        
        let deferred = deferFulfillment(viewModel.context.$viewState) { $0.awaitedAgents["2"] != nil }
        try await deferred.fulfill()
        
        viewModel.context.send(viewAction: .toggleRoom(roomID: "2"))
        viewModel.context.send(viewAction: .toggleRoom(roomID: "3"))
        #expect(viewModel.context.viewState.selectedRooms.map(\.id) == ["3"])
    }
    
    @Test("A message forwarded before the list knew about the agent isn't sent, and it is said")
    func forwardingTooEarly() async {
        let viewModel = makeForwardingViewModel()
        // Before the list has heard of the agent.
        viewModel.context.send(viewAction: .selectRoom(roomID: "2"))
        #expect(viewModel.context.viewState.selectedRoomIDs == ["2"])
        
        await waitForConfirmation("The person is told") { confirmation in
            userIndicatorController.submitIndicatorDelayClosure = { indicator, _ in
                #expect(indicator.title == LeveragersL10n.roomAgentNothingSent("Hibiki"))
                confirmation()
            }
            viewModel.context.send(viewAction: .send)
        }
        #expect(!timeline.sendMessageEventContentCalled)
    }
    
    @Test("A room without a chosen agent, or whose agent is there, waits for nobody", arguments: [true, false])
    func ordinaryRoom(hasAgent: Bool) async throws {
        if hasAgent {
            membersSubject.send([RoomMemberProxyMock.mockMe, RoomMemberProxyMock(with: .init(userID: "@me.agent0:matrix.org", membership: .join))])
        } else {
            clientProxy.roomAgentStore["2"] = .noRequest
        }
        
        #expect(try await clientProxy.awaitedAgent(in: roomProxy("2")) == nil)
    }
    
    @Test("An agent that never comes stops blocking the room when the composer opens again",
          arguments: [(RoomAgentArrival.timeout + 1, true), (RoomAgentArrival.forgottenAfter + 1, false)])
    func agentThatNeverComes(age: TimeInterval, isAwaited: Bool) async throws {
        waitForAgent(inRoom: "2", age: age)
        #expect(try await (clientProxy.awaitedAgent(in: roomProxy("2")) != nil) == isAwaited)
    }
    
    // MARK: - Helpers
    
    private func waitForAgent(inRoom roomID: String, age: TimeInterval = 0) {
        clientProxy.roomAgentStore[roomID] = .request(.init(spaceID: "!space", choice: .agent(name: "agent0"), knownSince: .now.addingTimeInterval(-age)),
                                                      .mock(labels: ["Hibiki"]))
    }
    
    private func roomProxy(_ roomID: String) async throws -> JoinedRoomProxyProtocol {
        guard case .joined(let roomProxy) = await clientProxy.roomForIdentifier(roomID) else { throw ClientProxyMockError.generic }
        return roomProxy
    }
    
    private func makeForwardingViewModel() -> MessageForwardingScreenViewModel {
        clientProxy.recentlyVisitedRoomIDsReturnValue = .success([])
        return MessageForwardingScreenViewModel(forwardingPayload: .init(ids: [.randomEvent], roomID: "1", contents: [RoomMessageEventContentWithoutRelationSDKMock()]),
                                                userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                                roomSummaryProvider: RoomSummaryProviderMock(.init(state: .loaded(.mockRooms))),
                                                userIndicatorController: userIndicatorController)
    }
}
