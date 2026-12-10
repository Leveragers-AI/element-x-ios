//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import MatrixRustSDK
import Testing

final class LeveragersRoomScreenIdentityTests {
    private var clientProxy: ClientProxyMock!
    private var identityStatusChanges: CurrentValueSubject<[IdentityStatusChange], Never>!
    private var viewModel: RoomScreenViewModel!
    
    init() {
        clientProxy = ClientProxyMock(.init())
        clientProxy.pinUserIdentityReturnValue = .success(())
        
        let roomProxy = JoinedRoomProxyMock(.init(members: [.mockMe, .mockAlice, .mockBob]))
        identityStatusChanges = .init([])
        roomProxy.identityStatusChangesPublisher = identityStatusChanges.asCurrentValuePublisher()
        
        viewModel = RoomScreenViewModel(userSession: UserSessionMock(.init(clientProxy: clientProxy)),
                                        roomProxy: roomProxy,
                                        initialSelectedPinnedEventID: nil,
                                        analyticsService: AnalyticsServiceMock(.init()),
                                        userIndicatorController: UserIndicatorControllerMock())
    }
    
    @Test("A member's reset identity is accepted without a banner")
    func pinViolationAccepted() async throws {
        let deferred = deferFailure(viewModel.context.$viewState, timeout: .seconds(1)) { $0.footerDetails != nil }
        
        identityStatusChanges.send([IdentityStatusChange(userId: RoomMemberProxyMock.mockAlice.userID, changedTo: .pinViolation)])
        
        try await deferred.fulfill()
        #expect(clientProxy.pinUserIdentityReceivedUserID == RoomMemberProxyMock.mockAlice.userID)
        #expect(clientProxy.pinUserIdentityCallsCount == 1)
    }
    
    @Test("A verified member whose identity changed still shows the banner")
    func verificationViolationShown() async throws {
        let deferred = deferFulfillment(viewModel.context.$viewState) { state in
            if case .verificationViolation(let member, _) = state.footerDetails {
                return member.userID == RoomMemberProxyMock.mockBob.userID
            }
            return false
        }
        
        identityStatusChanges.send([IdentityStatusChange(userId: RoomMemberProxyMock.mockBob.userID, changedTo: .verificationViolation)])
        
        try await deferred.fulfill()
        #expect(!clientProxy.pinUserIdentityCalled)
    }
    
    @Test("The banner shows, without an alert, when the reset identity can't be accepted")
    func pinViolationFailure() async throws {
        clientProxy.pinUserIdentityReturnValue = .failure(.failedRetrievingUserIdentity)
        let deferred = deferFulfillment(viewModel.context.$viewState) { state in
            if case .pinViolation(let member, _) = state.footerDetails {
                return member.userID == RoomMemberProxyMock.mockAlice.userID
            }
            return false
        }
        
        identityStatusChanges.send([IdentityStatusChange(userId: RoomMemberProxyMock.mockAlice.userID, changedTo: .pinViolation)])
        
        try await deferred.fulfill()
        #expect(clientProxy.pinUserIdentityCallsCount == 1)
        #expect(viewModel.state.bindings.alertInfo == nil)
    }
}
