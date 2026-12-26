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

@MainActor
struct VoiceCallTests {
    private let atlas = "!atlas:leveragers.com"
    private let nova = "!nova:leveragers.com"
    
    // MARK: - Call button
    
    @Test("The call button only shows in the rooms that can be called")
    func callButtonWithoutCall() {
        #expect(VoiceCallButtonState(roomID: atlas, callableRoomIDs: [atlas, nova], openCallRoomID: nil) == .available)
        #expect(VoiceCallButtonState(roomID: "!team:leveragers.com", callableRoomIDs: [atlas, nova], openCallRoomID: nil) == .hidden)
        #expect(VoiceCallButtonState(roomID: atlas, callableRoomIDs: [], openCallRoomID: nil) == .hidden)
    }
    
    @Test("An open call takes the button's place in every room that can be called")
    func callButtonDuringCall() {
        #expect(VoiceCallButtonState(roomID: atlas, callableRoomIDs: [atlas, nova], openCallRoomID: atlas) == .duringCall)
        #expect(VoiceCallButtonState(roomID: nova, callableRoomIDs: [atlas, nova], openCallRoomID: atlas) == .duringCall)
        #expect(VoiceCallButtonState(roomID: atlas, callableRoomIDs: [], openCallRoomID: atlas) == .duringCall)
        #expect(VoiceCallButtonState(roomID: "!team:leveragers.com", callableRoomIDs: [atlas], openCallRoomID: atlas) == .hidden)
    }
    
    @Test
    func aRoomOffersCallsLikeItsButton() {
        let callState = VoiceCallState()
        #expect(!callState.offersCalls(inRoomID: atlas), "no Voice server for the account: a call card has no button either")
        
        callState.callableRoomIDs = [atlas]
        #expect(callState.offersCalls(inRoomID: atlas))
        #expect(!callState.offersCalls(inRoomID: nova))
        
        callState.callOpened(roomID: atlas)
        callState.callableRoomIDs = []
        #expect(callState.offersCalls(inRoomID: atlas), "the open call can still be shown")
    }
    
    @Test
    func callStatePublishesTheButtonInputs() {
        let callState = VoiceCallState()
        var openRooms: [String?] = []
        let cancellable = callState.openCallRoomIDPublisher.sink { openRooms.append($0) }
        
        callState.callableRoomIDs = [atlas]
        #expect(callState.callableRoomIDsPublisher.value == [atlas])
        
        callState.callOpened(roomID: atlas)
        #expect(callState.isCallOpen)
        #expect(callState.openCallRoomID == atlas)
        
        callState.callClosed()
        #expect(!callState.isCallOpen)
        #expect(openRooms == [nil, atlas, nil])
        cancellable.cancel()
    }
    
    @Test
    func aRequestedCallGoesToTheHandlerOnly() {
        let callState = VoiceCallState()
        callState.requestCall(roomID: atlas)
        
        var called: [String] = []
        callState.startCallHandler = { called.append($0) }
        #expect(called.isEmpty, "a call asked for while calls were off never starts later")
        callState.requestCall(roomID: atlas)
        #expect(called == [atlas])
    }
    
    // MARK: - Call overlay
    
    @Test
    func overlayOpensFullScreenMinimizesAndCloses() throws {
        var state = VoiceCallOverlayState.closed
        
        state = try #require(state.handling(.open))
        #expect(state == .fullScreen)
        state = try #require(state.handling(.minimize))
        #expect(state == .minimized)
        state = try #require(state.handling(.expand))
        #expect(state == .fullScreen)
        state = try #require(state.handling(.minimize))
        state = try #require(state.handling(.open))
        #expect(state == .fullScreen)
        state = try #require(state.handling(.close))
        #expect(state == .closed)
    }
    
    @Test
    func overlayIgnoresEventsThatMeanNothing() {
        #expect(VoiceCallOverlayState.closed.handling(.minimize) == nil)
        #expect(VoiceCallOverlayState.closed.handling(.expand) == nil)
        #expect(VoiceCallOverlayState.closed.handling(.close) == nil)
        #expect(VoiceCallOverlayState.fullScreen.handling(.open) == nil)
        #expect(VoiceCallOverlayState.fullScreen.handling(.expand) == nil)
        #expect(VoiceCallOverlayState.minimized.handling(.minimize) == nil)
        #expect(VoiceCallOverlayState.minimized.handling(.close) == .closed)
    }
    
    // MARK: - Rooms kept between launches
    
    @Test
    func agentRoomsAreKeptAsJSON() throws {
        let suiteName = "VoiceCallTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
        
        let rooms = [VoiceAgentRoom(roomID: atlas, name: "Atlas", agentName: "Atlas"),
                     VoiceAgentRoom(roomID: nova, name: "Nova (ventes)", agentName: nil)]
        VoiceAgentRoomsCache.save(rooms, to: defaults)
        
        let data = try #require(defaults.data(forKey: "voice.agentRooms"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(json.count == 2)
        #expect(json[0]["roomID"] as? String == atlas)
        #expect(json[0]["name"] as? String == "Atlas")
        #expect(json[0]["agentName"] as? String == "Atlas")
        #expect(json[1]["name"] as? String == "Nova (ventes)")
        #expect(json[1]["agentName"] == nil)
        
        #expect(VoiceAgentRoomsCache.load(from: defaults) == rooms)
        
        VoiceAgentRoomsCache.clear(defaults)
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
    }
    
    @Test
    func agentRoomsAlsoReadFromAStringOrNotAtAll() throws {
        let suiteName = "VoiceCallTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        
        defaults.set(#"[{"roomID":"!atlas:leveragers.com","name":"Atlas","agentName":null}]"#, forKey: "voice.agentRooms")
        #expect(VoiceAgentRoomsCache.load(from: defaults) == [VoiceAgentRoom(roomID: atlas, name: "Atlas", agentName: nil)])
        
        defaults.set("not json", forKey: "voice.agentRooms")
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
    }
    
    // MARK: - The agent's name and picture
    
    @Test
    func theAgentIsTheRoomsOtherMember() {
        let agentAvatar = URL(string: "mxc://leveragers.com/atlas")
        let roomAvatar = URL(string: "mxc://leveragers.com/room")
        
        let alone = UserSessionVoiceAgentDirectory.agent(roomName: "Atlas", roomAvatarURL: roomAvatar,
                                                         heroes: [UserProfile(userID: "@atlas:leveragers.com", displayName: "Atlas Bot", avatarURL: agentAvatar)],
                                                         agentName: nil)
        #expect(alone == VoiceAgentIdentity(name: "Atlas Bot", avatarURL: agentAvatar))
        
        let team = [UserProfile(userID: "@marie:leveragers.com", displayName: "Marie"),
                    UserProfile(userID: "@nova:leveragers.com", displayName: "Nova", avatarURL: agentAvatar)]
        let named = UserSessionVoiceAgentDirectory.agent(roomName: "Ventes", roomAvatarURL: roomAvatar, heroes: team, agentName: "Nova")
        #expect(named == VoiceAgentIdentity(name: "Nova", avatarURL: agentAvatar))
        
        let unknown = UserSessionVoiceAgentDirectory.agent(roomName: "Ventes", roomAvatarURL: roomAvatar, heroes: team, agentName: nil)
        #expect(unknown == VoiceAgentIdentity(name: "Ventes", avatarURL: roomAvatar))
        
        let serverName = UserSessionVoiceAgentDirectory.agent(roomName: "Ventes", roomAvatarURL: nil, heroes: team, agentName: "Orion")
        #expect(serverName == VoiceAgentIdentity(name: "Orion", avatarURL: nil))
    }
}
