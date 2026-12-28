//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import CryptoKit
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing
import UIKit

final class VoiceServiceTests {
    private let suiteName = "VoiceServiceTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let feature: VoiceFeature
    private let callState = VoiceCallState()
    private let navigationRootCoordinator = NavigationRootCoordinator()
    private let network = StubNetwork()
    private var activeClientProxy: ClientProxyMock?
    
    private let atlas = "!atlas:one.example.com"
    private let nova = "!nova:two.example.com"
    
    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        feature = VoiceFeature(defaults: defaults)
        feature.switchOnForTests()
        
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice"}"#)
        network["https://login.leveragers.com/v/two.example.com.json"] = .answer(200, #"{"v":1,"server":"https://two.leveragers.com/voice"}"#)
        network["https://one.leveragers.com/voice/topics"] = .rooms([atlas], token: "jane's")
        network["https://two.leveragers.com/voice/topics"] = .rooms([nova], token: "john's")
    }
    
    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
    
    // MARK: - The address
    
    @Test("The rooms come from the Voice server of the account's chat server")
    func activeAccount() async {
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        #expect(network.urls == ["https://login.leveragers.com/v/one.example.com.json", "https://one.leveragers.com/voice/topics"])
        #expect(network.tokens == [nil, "Bearer jane's"], "the public file is read without a token")
        #expect(jane.leveragersVoiceTokenCallsCount == 1)
    }
    
    @Test("Without a file there is no Voice", arguments: [404, 410])
    func missingFile(status: Int) async {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(status, "")
        await expectNothingAfterTheFile()
    }
    
    @Test("An address that isn't ours gets no request and no token", arguments: ["http://one.leveragers.com/voice", "https://voice.example.com/voice", "https://evilleveragers.com/voice"])
    func foreignAddress(server: String) async {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"\#(server)"}"#)
        await expectNothingAfterTheFile()
    }
    
    @Test("The address is read again when the app comes back")
    func addressChange() async {
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        // Another address: the rooms are the new server's.
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://new.leveragers.com/voice"}"#)
        network["https://new.leveragers.com/voice/topics"] = .rooms([atlas, "!new:one.example.com"], token: "jane's")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.callState.callableRoomIDs == [self.atlas, "!new:one.example.com"] }
        
        // No file any more: no call button.
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(404, "")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.callState.callableRoomIDs.isEmpty }
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
        callState.requestCall(roomID: atlas)
        #expect(!callState.isCallOpen)
        withExtendedLifetime(service) { }
    }
    
    @Test("Without network, the last address and rooms stay")
    func relaunchOffline() async {
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let before = makeService()
        before.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        network.isOffline = true
        let relaunched = VoiceCallState()
        let service = makeService(callState: relaunched)
        service.accountDidChange()
        #expect(relaunched.callableRoomIDs == [atlas], "known at once")
        await eventually { self.network.urls.count == 4 }
        #expect(relaunched.callableRoomIDs == [atlas])
    }
    
    @Test("A call keeps its server until its end")
    func addressRemovedDuringCall() async {
        activeClientProxy = accountWaitingForItsCallToken()
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        callState.requestCall(roomID: atlas)
        #expect(callState.isCallOpen && !callState.needsSync)
        
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(404, "")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.network.urls.count == 4 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(callState.openCallRoomID == atlas)
        #expect(callState.callableRoomIDs == [atlas])
        
        navigationRootCoordinator.setOverlayCoordinator(nil)
        #expect(!callState.isCallOpen)
        #expect(callState.callableRoomIDs.isEmpty)
    }
    
    // MARK: - The rooms
    
    @Test("The rooms are read again when the app comes back")
    func returnToForeground() async {
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        network["https://one.leveragers.com/voice/topics"] = .rooms([atlas, "!new:one.example.com"], token: "jane's")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.callState.callableRoomIDs == [self.atlas, "!new:one.example.com"] }
        
        network["https://one.leveragers.com/voice/topics"] = .answer(403, "")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.callState.callableRoomIDs.isEmpty }
        withExtendedLifetime(service) { }
    }
    
    @Test("A room can be called once its agent has joined, without leaving the app")
    func agentJoinsNewRoom() async {
        let newRoomID = "!new:one.example.com"
        let rooms = CurrentValueSubject<[RoomSummary], Never>([])
        let roomSummaryProvider = RoomSummaryProviderMock(.init())
        roomSummaryProvider.roomListPublisher = rooms.asCurrentValuePublisher()
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        jane.staticRoomSummaryProvider = roomSummaryProvider
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        network["https://one.leveragers.com/voice/topics"] = .rooms([atlas, newRoomID], token: "jane's")
        rooms.send([.mock(id: newRoomID, name: "New")])
        await eventually(timeout: .seconds(5)) { self.callState.callableRoomIDs == [self.atlas, newRoomID] }
        withExtendedLifetime(service) { }
    }
    
    // MARK: - Through Matrix
    
    @Test("With a Voice account, the requests are device messages and the sync goes on during a call")
    func voiceAccount() async throws {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice","account":"@voice:one.example.com"}"#)
        let channel = VoiceMatrixChannelMock()
        let jane = accountWaitingForItsCallToken()
        jane.deviceID = "PHONE"
        jane.makeLeveragersVoiceChannelReturnValue = channel
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        
        await eventually { channel.sentMessages.count == 1 }
        #expect(network.urls == ["https://login.leveragers.com/v/one.example.com.json"], "nothing goes to the server's address")
        #expect(channel.sentMessages.first?.account == "@voice:one.example.com")
        let message = try #require(channel.sentMessages.first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.content.utf8)) as? [String: Any] })
        #expect(message["device"] as? String == "PHONE")
        let request = try #require((message["f"] as? [[String: Any]])?.first)
        #expect(request["p"] as? String == "topics")
        #expect(request["a"] as? String == "Bearer jane's")
        
        try channel.receive(sealedAnswer(#"{"topics":[{"label":"\#(atlas)","name":"Room"}]}"#, to: message), from: "@voice:one.example.com")
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        #expect(!callState.needsSync)
        callState.requestCall(roomID: atlas)
        #expect(callState.isCallOpen && callState.needsSync, "the sync must go on in the background")
        navigationRootCoordinator.setOverlayCoordinator(nil)
        #expect(!callState.isCallOpen && !callState.needsSync)
        await eventually { channel.sentMessages.count == 2 }
        channel.receive(#"{"v":1,"s":"\#(sessionName(channel))","gone":true}"#, from: "@voice:one.example.com")
        
        // The account is gone from the file: the link is dropped, and the requests go to the address again.
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice"}"#)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await eventually { self.network.urls.last == "https://one.leveragers.com/voice/topics" }
        await eventually { !channel.isListenedTo }
        #expect(channel.sentMessages.count == 2, "the rooms, before the call and after it")
    }
    
    /// Neither the microphone nor an answer: the call ends by itself and waits to be closed.
    @Test("A call that failed no longer keeps the sync going in the background")
    func failedCallThroughLink() async throws {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice","account":"@voice:one.example.com"}"#)
        let channel = VoiceMatrixChannelMock()
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        jane.deviceID = "PHONE"
        jane.makeLeveragersVoiceChannelReturnValue = channel
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        await eventually { channel.sentMessages.count == 1 }
        let message = try #require(channel.sentMessages.first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.content.utf8)) as? [String: Any] })
        try channel.receive(sealedAnswer(#"{"topics":[{"label":"\#(atlas)","name":"Room"}]}"#, to: message), from: "@voice:one.example.com")
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        callState.requestCall(roomID: atlas)
        #expect(callState.needsSync)
        
        await eventually(timeout: .seconds(20)) { !self.callState.needsSync }
        #expect(callState.isCallOpen, "its screen still tells what happened")
        navigationRootCoordinator.setOverlayCoordinator(nil)
        #expect(!callState.isCallOpen)
        withExtendedLifetime(service) { }
    }
    
    @Test("The link is dropped with the account")
    func switchAccountDuringLink() async {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice","account":"@voice:one.example.com"}"#)
        let channel = VoiceMatrixChannelMock()
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        jane.deviceID = "PHONE"
        jane.makeLeveragersVoiceChannelReturnValue = channel
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        await eventually { channel.isListenedTo && channel.sentMessages.count == 1 }
        
        activeClientProxy = clientProxy("@john:two.example.com", token: "john's")
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.nova] }
        channel.receive(#"{"v":1,"s":"\#(sessionName(channel))","gone":true}"#, from: "@voice:one.example.com")
        await eventually { !channel.isListenedTo }
        #expect(network.urls.last == "https://two.leveragers.com/voice/topics")
    }
    
    /// Clearing the cache gives the same account another session: the link of the former one leads nowhere.
    @Test("The link follows the new session of the same account")
    func replaceSession() async {
        network["https://login.leveragers.com/v/one.example.com.json"] = .answer(200, #"{"v":1,"server":"https://one.leveragers.com/voice","account":"@voice:one.example.com"}"#)
        let channels = [VoiceMatrixChannelMock(), VoiceMatrixChannelMock()]
        let service = makeService()
        for channel in channels {
            let jane = clientProxy("@jane:one.example.com", token: "jane's")
            jane.deviceID = "PHONE"
            jane.makeLeveragersVoiceChannelReturnValue = channel
            activeClientProxy = jane
            service.accountDidChange()
            await eventually { channel.isListenedTo && channel.sentMessages.count == 1 }
        }
        channels[0].receive(#"{"v":1,"s":"\#(sessionName(channels[0]))","gone":true}"#, from: "@voice:one.example.com")
        await eventually { !channels[0].isListenedTo }
        #expect(channels[0].sentMessages.count == 1)
    }
    
    // MARK: - The token
    
    @Test("A refused token is replaced once")
    func refusedToken() async {
        let jane = clientProxy("@jane:one.example.com", token: "old")
        jane.leveragersVoiceTokenClosure = { [unowned jane] in
            .success(Self.token(jane.leveragersVoiceTokenCallsCount == 1 ? "old" : "jane's"))
        }
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        #expect(network.tokens == [nil, "Bearer old", "Bearer jane's"])
        withExtendedLifetime(service) { }
    }
    
    @Test("Refused twice, nothing can be called and nothing more is asked")
    func tokenRefusedTwice() async {
        let jane = clientProxy("@jane:one.example.com", token: "refused")
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        
        await eventually { self.network.urls.count == 3 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(network.urls.count == 3, "no loop")
        #expect(jane.leveragersVoiceTokenCallsCount == 2)
        #expect(callState.callableRoomIDs.isEmpty)
        withExtendedLifetime(service) { }
    }
    
    // MARK: - Another account
    
    @Test("Another account inherits nothing")
    func switchAccount() async {
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        let john = clientProxy("@john:two.example.com", token: "john's")
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        activeClientProxy = john
        service.accountDidChange()
        #expect(callState.callableRoomIDs.isEmpty)
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
        
        await eventually { self.callState.callableRoomIDs == [self.nova] }
        #expect(network.urls.suffix(2) == ["https://login.leveragers.com/v/two.example.com.json", "https://two.leveragers.com/voice/topics"])
        #expect(network.tokens.last == "Bearer john's")
        #expect(jane.leveragersVoiceTokenCallsCount == 1)
        #expect(john.leveragersVoiceTokenCallsCount == 1)
    }
    
    @Test("The address of the account left is ignored")
    func switchAccountDuringAddressRequest() async {
        network["https://login.leveragers.com/v/two.example.com.json"] = .answer(404, "")
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        
        activeClientProxy = clientProxy("@john:two.example.com", token: "john's")
        service.accountDidChange()
        await eventually { self.network.urls.contains("https://login.leveragers.com/v/two.example.com.json") }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(callState.callableRoomIDs.isEmpty)
        #expect(!network.urls.contains("https://one.leveragers.com/voice/topics"))
    }
    
    @Test("The rooms of the account left come too late")
    func switchAccountDuringRoomsRequest() async {
        network["https://login.leveragers.com/v/two.example.com.json"] = .answer(404, "")
        network.hold("https://one.leveragers.com/voice/topics")
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        await eventually { self.network.urls.contains("https://one.leveragers.com/voice/topics") }
        
        activeClientProxy = clientProxy("@john:two.example.com", token: "john's")
        service.accountDidChange()
        await eventually { self.network.urls.contains("https://login.leveragers.com/v/two.example.com.json") }
        network.release("https://one.leveragers.com/voice/topics")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(network.answered.contains("https://one.leveragers.com/voice/topics"))
        #expect(callState.callableRoomIDs.isEmpty)
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
    }
    
    @Test("The call ends with its account")
    func switchAccountDuringCall() async {
        // Without a Voice server for John, only Jane's call could ask for his token.
        network["https://login.leveragers.com/v/two.example.com.json"] = .answer(404, "")
        activeClientProxy = accountWaitingForItsCallToken()
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        callState.requestCall(roomID: atlas)
        #expect(callState.openCallRoomID == atlas)
        
        let john = clientProxy("@john:two.example.com", token: "john's")
        activeClientProxy = john
        service.accountDidChange()
        #expect(!callState.isCallOpen)
        await eventually { self.network.urls.contains("https://login.leveragers.com/v/two.example.com.json") }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(john.leveragersVoiceTokenCallsCount == 0, "the token of the account that came after")
    }
    
    @Test("The same account changes nothing")
    func sameAccount() async {
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        service.accountDidChange()
        #expect(callState.callableRoomIDs == [atlas])
        #expect(network.urls.count == 2)
    }
    
    @Test("Switched off, nothing is left and nothing is asked")
    func switchOff() async {
        activeClientProxy = clientProxy("@jane:one.example.com", token: "jane's")
        let service = makeService()
        service.accountDidChange()
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        feature.remove(userID: "@jane:one.example.com")
        service.accountDidChange()
        #expect(callState.callableRoomIDs.isEmpty)
        #expect(VoiceAgentRoomsCache.load(from: defaults).isEmpty)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(network.urls.count == 2, "nothing is asked while calls are off")
    }
    
    // MARK: - Signing in and out
    
    @Test("A sign-in shows the rooms without a relaunch")
    func signInAndOut() async {
        feature.remove(userID: "@jane:one.example.com")
        let manager = makeUserSessionManager()
        let service = makeService(following: manager)
        service.follow(manager)
        
        manager.addNewSession(signedIn("@jane:one.example.com", token: "jane's", voice: true))
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        
        await manager.logout(userID: "@jane:one.example.com")
        feature.remove(userID: "@jane:one.example.com") // As `AppCoordinator` does when an account is removed.
        await eventually { self.callState.callableRoomIDs.isEmpty }
        
        manager.addNewSession(signedIn("@jane:one.example.com", token: "jane's", voice: true))
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
    }
    
    @Test("A second sign-in ends the call of the first account")
    func secondSignInDuringCall() async {
        feature.remove(userID: "@jane:one.example.com")
        let manager = makeUserSessionManager()
        let service = makeService(following: manager)
        service.follow(manager)
        manager.addNewSession(UserSessionMock(.init(clientProxy: withVoice(accountWaitingForItsCallToken(), true))))
        await eventually { self.callState.callableRoomIDs == [self.atlas] }
        callState.requestCall(roomID: atlas)
        #expect(callState.isCallOpen)
        
        manager.addNewSession(signedIn("@john:two.example.com", token: "john's", voice: false))
        await eventually { !self.callState.isCallOpen }
        #expect(callState.callableRoomIDs.isEmpty)
        #expect(!feature.isOn)
    }
    
    // MARK: - Helpers
    
    private func makeUserSessionManager() -> UserSessionManager {
        let userSessionStore = UserSessionStoreMock()
        userSessionStore.userIDs = []
        return UserSessionManager(userSessionStore: userSessionStore,
                                  userIDsSubject: .init([]),
                                  appSettings: .volatile(),
                                  notificationManager: NotificationManagerMock(),
                                  liveLocationManager: LiveLocationManagerMock(),
                                  elementCallManager: ElementCallManagerMock(),
                                  sessionVerificationManager: SessionVerificationManagerMock(),
                                  userSessionMigrator: UserSessionMigratorMock(.init()),
                                  signposter: Signposter())
    }
    
    private func signedIn(_ userID: String, token: String, voice: Bool) -> UserSessionMock {
        UserSessionMock(.init(clientProxy: withVoice(clientProxy(userID, token: token), voice)))
    }
    
    /// Switches the calls on or off in the account's Space.
    private func withVoice(_ clientProxy: ClientProxyMock, _ voice: Bool) -> ClientProxyMock {
        let spaceService = SpaceServiceProxyMock(.init())
        spaceService.topLevelSpacesPublisher = .init([.mock(id: "!home:example.com", isSpace: true)])
        clientProxy.spaceService = spaceService
        clientProxy.leveragersVoiceEnabledInSpacesReturnValue = voice
        return clientProxy
    }
    
    private func makeService(callState: VoiceCallState? = nil, following manager: UserSessionManager? = nil) -> VoiceService {
        let context = VoiceService.Context(navigationRootCoordinator: navigationRootCoordinator,
                                           window: { nil },
                                           clientProxy: { [weak self] in manager?.activeSession?.clientProxy ?? self?.activeClientProxy },
                                           agentDirectory: { nil },
                                           userIndicatorController: nil)
        return VoiceService(frontDoorURL: "https://login.leveragers.com",
                            context: context,
                            feature: feature,
                            callState: callState ?? self.callState,
                            defaults: defaults) { [network] in try await network.send($0) }
    }
    
    private func clientProxy(_ userID: String, token: String) -> ClientProxyMock {
        let clientProxy = ClientProxyMock(.init(userIDServerName: String(userID.split(separator: ":")[1]), userID: userID))
        clientProxy.leveragersVoiceTokenReturnValue = .success(Self.token(token))
        return clientProxy
    }
    
    /// The first token opens the rooms, a call then waits for another one: it opens, and never reaches the microphone.
    private func accountWaitingForItsCallToken() -> ClientProxyMock {
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        jane.leveragersVoiceTokenClosure = { [unowned jane] in
            if jane.leveragersVoiceTokenCallsCount > 1 {
                try? await Task.sleep(for: .seconds(2))
            }
            return .success(Self.token("jane's", lifetime: 30))
        }
        return jane
    }
    
    private nonisolated static func token(_ value: String, lifetime: UInt64 = 300) -> OpenIdToken {
        OpenIdToken(accessToken: value, tokenType: "Bearer", matrixServerName: "one.example.com", expiresInSeconds: lifetime)
    }
    
    /// The first message of Voice in the session that `message` opens: the answer to its first request.
    private func sealedAnswer(_ body: String, to message: [String: Any]) throws -> String {
        let session = try #require(message["s"] as? String)
        let key = try #require((message["key"] as? String).flatMap { Data(base64Encoded: $0) })
        let frames = Data(#"[{"t":"res","id":1,"c":200,"len":\#(body.utf8.count)}]"#.utf8)
        let sealed = try AES.GCM.seal(Data([0, 0, 0, UInt8(frames.count)]) + frames + Data(body.utf8),
                                      using: SymmetricKey(data: key),
                                      authenticating: Data("\(session):0".utf8))
        return try #"{"v":1,"s":"\#(session)","n":0,"x":"\#(#require(sealed.combined).base64EncodedString())"}"#
    }
    
    private func sessionName(_ channel: VoiceMatrixChannelMock) -> String {
        let message = channel.sentMessages.first.flatMap { try? JSONSerialization.jsonObject(with: Data($0.content.utf8)) as? [String: Any] }
        return message?["s"] as? String ?? ""
    }
    
    private func expectNothingAfterTheFile() async {
        let jane = clientProxy("@jane:one.example.com", token: "jane's")
        activeClientProxy = jane
        let service = makeService()
        service.accountDidChange()
        
        await eventually { !self.network.urls.isEmpty }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(network.urls == ["https://login.leveragers.com/v/one.example.com.json"])
        #expect(!jane.leveragersVoiceTokenCalled)
        #expect(callState.callableRoomIDs.isEmpty)
        withExtendedLifetime(service) { }
    }
    
    private func eventually(timeout: Duration = .seconds(3), _ sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(), sourceLocation: sourceLocation)
    }
}

/// Answers by address, and remembers what was asked with which token.
private final nonisolated class StubNetwork: @unchecked Sendable {
    enum Page {
        case answer(Int, String)
        /// The rooms, only for this token.
        case rooms([String], token: String)
    }
    
    private let lock = NSLock()
    private var pages: [String: Page] = [:]
    private var requests: [URLRequest] = []
    private var offline = false
    private var held: Set<String> = []
    private var sent: [String] = []
    
    subscript(url: String) -> Page? {
        get { lock.withLock { pages[url] } }
        set { lock.withLock { pages[url] = newValue } }
    }
    
    var isOffline: Bool {
        get { lock.withLock { offline } }
        set { lock.withLock { offline = newValue } }
    }
    
    var urls: [String] {
        lock.withLock { requests.compactMap { $0.url?.absoluteString } }
    }
    
    var tokens: [String?] {
        lock.withLock { requests.map { $0.value(forHTTPHeaderField: "Authorization") } }
    }
    
    var answered: [String] {
        lock.withLock { sent }
    }
    
    /// Keeps the answers of this address until `release`.
    func hold(_ url: String) {
        lock.withLock { _ = held.insert(url) }
    }
    
    func release(_ url: String) {
        lock.withLock { _ = held.remove(url) }
    }
    
    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { requests.append(request) }
        while lock.withLock({ held.contains(request.url?.absoluteString ?? "") }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard !isOffline, let url = request.url, let page = self[url.absoluteString] else { throw URLError(.notConnectedToInternet) }
        
        var (status, body) = (200, "")
        switch page {
        case .answer(let answerStatus, let answerBody):
            (status, body) = (answerStatus, answerBody)
        case .rooms(let roomIDs, let token) where request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)":
            body = #"{"topics":[\#(roomIDs.map { #"{"label":"\#($0)","name":"Room"}"# }.joined(separator: ","))]}"#
        case .rooms:
            status = 401
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { throw URLError(.badServerResponse) }
        lock.withLock { sent.append(url.absoluteString) }
        return (Data(body.utf8), response)
    }
}
