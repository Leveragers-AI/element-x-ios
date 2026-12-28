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
import UIKit

final class VoiceFeatureTests {
    private let jane = "@jane:example.com"
    private let john = "@john:example.com"
    private let suiteName = "VoiceFeatureTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let spaces = CurrentValueSubject<[SpaceServiceRoom], Never>([])
    
    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }
    
    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
    
    // MARK: - The marker
    
    @Test("The marker says who it is for and whether calls are on")
    func marker() {
        #expect(LeveragersFeatures(stateJSON: Data(#"{"v":1,"users":["@jane:example.com"],"voice":true}"#.utf8))
            == LeveragersFeatures(userIDs: [jane], voice: true))
        #expect(LeveragersFeatures(stateJSON: Data(#"{"v":1,"users":["@jane:example.com"],"voice":false}"#.utf8))?.voice == false)
    }
    
    @Test("Any other content is no marker", arguments: ["not json", "[]", "{}", #"{"v":2,"users":["@jane:example.com"],"voice":true}"#,
                                                        #"{"v":1,"users":"@jane:example.com","voice":true}"#, #"{"v":1,"users":["@jane:example.com"],"voice":"yes"}"#])
    func otherContent(_ json: String) {
        #expect(LeveragersFeatures(stateJSON: Data(json.utf8)) == nil)
    }
    
    @Test("Only the person's own marker counts")
    func markerOfSomeoneElse() {
        let mine = LeveragersFeatures(userIDs: [jane], voice: true)
        let someoneElses = LeveragersFeatures(userIDs: [john], voice: true)
        
        #expect(LeveragersFeatures.voice(for: jane, in: [.missing, .marker(mine)]) == true)
        #expect(LeveragersFeatures.voice(for: jane, in: [.marker(someoneElses)]) == false)
        #expect(LeveragersFeatures.voice(for: jane, in: [.marker(.init(userIDs: [jane], voice: false))]) == false)
        #expect(LeveragersFeatures.voice(for: jane, in: [.missing]) == false)
    }
    
    @Test("A Space that can't be read leaves the answer unknown")
    func unreadSpace() {
        #expect(LeveragersFeatures.voice(for: jane, in: []) == nil)
        #expect(LeveragersFeatures.voice(for: jane, in: [.missing, .failed]) == nil)
        #expect(LeveragersFeatures.voice(for: jane, in: [.failed, .marker(.init(userIDs: [jane], voice: true))]) == true)
    }
    
    // MARK: - The switch
    
    @Test("Calls are off until a Space says otherwise")
    func firstSpace() async {
        let feature = VoiceFeature(defaults: defaults)
        let clientProxy = clientProxy(jane, voice: true)
        
        feature.follow(clientProxy)
        await settle()
        #expect(!feature.isOn)
        #expect(!clientProxy.leveragersVoiceEnabledInSpacesCalled, "no Space yet, nothing to read")
        
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        await settle()
        #expect(feature.isOn)
        #expect(clientProxy.leveragersVoiceEnabledInSpacesReceivedSpaceIDs == ["!home:example.com"])
    }
    
    @Test("The marker is read again each time the app comes back")
    func returnToForeground() async {
        let feature = VoiceFeature(defaults: defaults)
        let clientProxy = clientProxy(jane, voice: true)
        var published = [Bool]()
        let cancellable = feature.isOnPublisher.sink { published.append($0) }
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        feature.follow(clientProxy)
        await settle()
        #expect(feature.isOn)
        
        clientProxy.leveragersVoiceEnabledInSpacesReturnValue = false
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await settle()
        #expect(!feature.isOn)
        #expect(published == [false, true, false])
        cancellable.cancel()
    }
    
    @Test("Without an answer, the last one is kept across launches")
    func relaunchWithoutAnswer() async {
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        let before = VoiceFeature(defaults: defaults)
        before.follow(clientProxy(jane, voice: true))
        await settle()
        
        let relaunched = VoiceFeature(defaults: defaults)
        relaunched.follow(clientProxy(jane, voice: nil))
        #expect(relaunched.isOn, "known at once, without waiting for the network")
        await settle()
        #expect(relaunched.isOn)
    }
    
    @Test("Another account never inherits the answer")
    func switchAccount() async {
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        let feature = VoiceFeature(defaults: defaults)
        feature.follow(clientProxy(jane, voice: true))
        await settle()
        
        feature.follow(clientProxy(john, voice: nil))
        #expect(!feature.isOn)
        await settle()
        #expect(!feature.isOn)
    }
    
    @Test("Removing the active account switches calls off and forgets its answer")
    func removeActiveAccount() async {
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        let feature = VoiceFeature(defaults: defaults)
        feature.follow(clientProxy(jane, voice: true))
        await settle()
        
        feature.remove(userID: jane)
        #expect(!feature.isOn)
        
        let relaunched = VoiceFeature(defaults: defaults)
        relaunched.follow(clientProxy(jane, voice: nil))
        #expect(!relaunched.isOn)
    }
    
    @Test("Removing another account leaves the calls of the active one on")
    func removeOtherAccount() async {
        spaces.send([.mock(id: "!home:example.com", isSpace: true)])
        let feature = VoiceFeature(defaults: defaults)
        feature.follow(clientProxy(john, voice: true))
        await settle()
        feature.follow(clientProxy(jane, voice: true))
        await settle()
        #expect(feature.isOn)
        
        feature.remove(userID: john)
        #expect(feature.isOn)
        
        let relaunched = VoiceFeature(defaults: defaults)
        relaunched.follow(clientProxy(john, voice: nil))
        #expect(!relaunched.isOn, "nothing is kept of the account removed")
        relaunched.follow(clientProxy(jane, voice: nil))
        #expect(relaunched.isOn)
    }
    
    // MARK: - Helpers
    
    private func clientProxy(_ userID: String, voice: Bool?) -> ClientProxyMock {
        let clientProxy = ClientProxyMock(.init(userID: userID))
        let spaceService = SpaceServiceProxyMock(.init())
        spaceService.topLevelSpacesPublisher = spaces.asCurrentValuePublisher()
        clientProxy.spaceService = spaceService
        clientProxy.leveragersVoiceEnabledInSpacesReturnValue = voice
        return clientProxy
    }
    
    /// Lets the reads started on the main actor finish.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(50))
    }
}
