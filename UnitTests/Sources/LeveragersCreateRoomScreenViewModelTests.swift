//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Testing

/// Leveragers: every room is created in a space.
@MainActor
final class LeveragersCreateRoomScreenViewModelTests {
    var viewModel: CreateRoomScreenViewModel!
    var clientProxy: ClientProxyMock!
    var spaceService: SpaceServiceProxyMock!
    var roomProxy: JoinedRoomProxyMock!
    
    var context: CreateRoomScreenViewModel.Context {
        viewModel.context
    }
    
    isolated deinit {
        viewModel = nil
        clientProxy = nil
        spaceService = nil
        roomProxy = nil
    }
    
    @Test("Create waits for the spaces to load and does nothing when tapped before")
    func createBeforeSpacesLoad() async throws {
        let (spacesStream, spacesContinuation) = AsyncStream<[SpaceServiceRoom]>.makeStream()
        setup { spaceService in
            spaceService.editableSpacesClosure = {
                for await spaces in spacesStream {
                    return spaces
                }
                return []
            }
        }
        context.send(viewAction: .updateRoomName("A"))
        
        #expect(context.viewState.isLoadingEditableSpaces)
        #expect(!context.viewState.canCreateRoom)
        
        let deferredFailure = deferFailure(viewModel.actions, timeout: .milliseconds(300)) { action in
            guard case .createdRoom = action else { return false }
            return true
        }
        context.send(viewAction: .createRoom)
        try await deferredFailure.fulfill()
        #expect(!clientProxy.createRoomCalled)
        
        let deferred = deferFulfillment(context.$viewState) { !$0.isLoadingEditableSpaces }
        spacesContinuation.yield(.mockJoinedSpaces2)
        try await deferred.fulfill()
        
        #expect(context.selectedSpace?.id == [SpaceServiceRoom].mockJoinedSpaces2.first?.id)
        #expect(context.viewState.canCreateRoom)
    }
    
    @Test("A name made only of spaces can't create a room")
    func blankName() async throws {
        setup()
        let deferred = deferFulfillment(context.$viewState) { !$0.isLoadingEditableSpaces && $0.bindings.selectedSpace != nil }
        try await deferred.fulfill()
        
        context.send(viewAction: .updateRoomName("   "))
        #expect(!context.viewState.canCreateRoom)
        context.send(viewAction: .updateRoomName(" A "))
        #expect(context.viewState.canCreateRoom)
    }
    
    @Test("A user without any space to add a room to is told so and can't create one")
    func noEditableSpace() async throws {
        setup { $0.editableSpacesReturnValue = [] }
        context.send(viewAction: .updateRoomName("A"))
        
        let deferred = deferFulfillment(context.$viewState) { !$0.isLoadingEditableSpaces }
        try await deferred.fulfill()
        
        #expect(context.viewState.hasNoSpaceToCreateIn)
        #expect(!context.viewState.canCreateRoom)
        
        let deferredFailure = deferFailure(viewModel.actions, timeout: .milliseconds(300)) { action in
            guard case .createdRoom = action else { return false }
            return true
        }
        context.send(viewAction: .createRoom)
        try await deferredFailure.fulfill()
        #expect(!clientProxy.createRoomCalled)
    }
    
    @Test("A failure to add the room to its space is retried")
    func addChildRetried() async throws {
        setup()
        viewModel.addToSpaceRetryDelay = .zero
        var failures = 2
        spaceService.addChildToClosure = { _, _ in
            failures -= 1
            return failures < 0 ? .success(()) : .failure(.missingSpace)
        }
        try await loadSpacesAndName()
        
        let deferred = deferFulfillment(viewModel.actions) { action in
            guard case .createdRoom(let roomProxy, nil) = action, roomProxy.id == "1" else { return false }
            return true
        }
        context.send(viewAction: .createRoom)
        try await deferred.fulfill()
        
        #expect(spaceService.addChildToCallsCount == 3)
        #expect(!roomProxy.leaveRoomCalled)
    }
    
    @Test("A room that can't be added to its space, even late, is left and an explicit error is shown",
          arguments: [false, true])
    func addChildFailure(timesOut: Bool) async throws {
        setup()
        viewModel.addToSpaceRetryDelay = .zero
        viewModel.addToSpaceTimeout = .milliseconds(100)
        if timesOut {
            let roomInfo = RoomInfoProxyMock(JoinedRoomProxyMockConfiguration(id: "1"))
            roomInfo.powerLevels = nil
            roomProxy.infoPublisher = CurrentValueSubject(roomInfo).asCurrentValuePublisher()
        }
        spaceService.addChildToReturnValue = .failure(.missingSpace)
        try await loadSpacesAndName()
        
        let deferredFailure = deferFailure(viewModel.actions, timeout: .milliseconds(500)) { action in
            guard case .createdRoom = action else { return false }
            return true
        }
        let deferredAlert = deferFulfillment(context.$viewState) { $0.bindings.alertInfo?.id == .failedAddingRoomToSpace }
        context.send(viewAction: .createRoom)
        try await deferredAlert.fulfill()
        try await deferredFailure.fulfill()
        
        #expect(clientProxy.createRoomCalled)
        #expect(spaceService.addChildToCallsCount == 3)
        #expect(roomProxy.leaveRoomCalled)
        #expect(context.alertInfo?.message == LeveragersL10n.createRoomErrorAddingToSpace)
    }
    
    @Test("A room the space may list despite the failure is taken out of the space before being left")
    func addChildFailureRemovesChild() async throws {
        setup()
        viewModel.addToSpaceRetryDelay = .zero
        spaceService.addChildToReturnValue = .failure(.missingSpace)
        // Leaving only works once the room is out of the space, which shows the order.
        let spaceService = try #require(spaceService)
        roomProxy.leaveRoomClosure = {
            spaceService.removeChildFromCalled ? .success(()) : .failure(.eventNotFound)
        }
        try await loadSpacesAndName()
        
        let deferredAlert = deferFulfillment(context.$viewState) { $0.bindings.alertInfo?.id == .failedAddingRoomToSpace }
        context.send(viewAction: .createRoom)
        try await deferredAlert.fulfill()
        
        #expect(spaceService.removeChildFromReceivedArguments?.childID == "1")
        #expect(spaceService.removeChildFromReceivedArguments?.spaceID == context.selectedSpace?.id)
        #expect(roomProxy.leaveRoomCallsCount == 1)
        #expect(context.alertInfo?.message == LeveragersL10n.createRoomErrorAddingToSpace)
    }
    
    @Test("A room that can't be left either gets its own error, as it still exists")
    func leaveFailure() async throws {
        setup()
        viewModel.addToSpaceRetryDelay = .zero
        spaceService.addChildToReturnValue = .failure(.missingSpace)
        roomProxy.leaveRoomReturnValue = .failure(.eventNotFound)
        try await loadSpacesAndName()
        
        let deferredAlert = deferFulfillment(context.$viewState) { $0.bindings.alertInfo?.id == .failedAddingRoomToSpace }
        context.send(viewAction: .createRoom)
        try await deferredAlert.fulfill()
        
        #expect(roomProxy.leaveRoomCallsCount == 3)
        #expect(context.alertInfo?.message == LeveragersL10n.createRoomErrorLeavingRoomOutsideSpace)
    }
    
    // MARK: - Helpers
    
    private func loadSpacesAndName() async throws {
        let deferred = deferFulfillment(context.$viewState) { !$0.isLoadingEditableSpaces && $0.bindings.selectedSpace != nil }
        try await deferred.fulfill()
        context.send(viewAction: .updateRoomName("A"))
        #expect(context.viewState.canCreateRoom)
    }
    
    private func setup(configureSpaceService: (SpaceServiceProxyMock) -> Void = { _ in }) {
        spaceService = SpaceServiceProxyMock(.init(editableSpaces: .mockJoinedSpaces2))
        configureSpaceService(spaceService)
        clientProxy = ClientProxyMock(.init(userIDServerName: "b.com", userID: "@a:b.com"))
        clientProxy.spaceService = spaceService
        clientProxy.createRoomReturnValue = .success("1")
        let roomProxy = JoinedRoomProxyMock(.init(id: "1"))
        roomProxy.leaveRoomReturnValue = .success(())
        clientProxy.roomForIdentifierClosure = { _ in .joined(roomProxy) }
        self.roomProxy = roomProxy
        let userSession = UserSessionMock(.init(clientProxy: clientProxy, userSettings: UserSettings.mock()))
        viewModel = CreateRoomScreenViewModel(isSpace: false,
                                              spaceSelectionMode: .editableSpacesList(preSelectedSpace: nil),
                                              shouldShowCancelButton: false,
                                              userSession: userSession,
                                              appMediator: AppMediatorMock(.init()),
                                              analytics: AnalyticsServiceMock(.init()),
                                              userIndicatorController: UserIndicatorControllerMock())
    }
}
