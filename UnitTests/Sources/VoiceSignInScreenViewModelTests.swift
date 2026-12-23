//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@MainActor
struct VoiceSignInScreenViewModelTests {
    // MARK: - Which address
    
    @Test
    func theRememberedAddressComesFirst() {
        #expect(VoiceSignInEmail.knownEmail(remembered: "marie@acme.fr", lastSignInEmail: "marie@leveragers.com", accountDomain: "leveragers.com") == "marie@acme.fr")
    }
    
    @Test
    func theStartScreenAddressIsUsedOnlyForThisAccount() {
        #expect(VoiceSignInEmail.knownEmail(remembered: nil, lastSignInEmail: " marie@leveragers.com ", accountDomain: "leveragers.com") == "marie@leveragers.com")
        #expect(VoiceSignInEmail.knownEmail(remembered: nil, lastSignInEmail: "marie@acme.fr", accountDomain: "leveragers.com") == nil)
        #expect(VoiceSignInEmail.knownEmail(remembered: nil, lastSignInEmail: "marie@leveragers.com", accountDomain: nil) == nil)
        #expect(VoiceSignInEmail.knownEmail(remembered: "", lastSignInEmail: "marie", accountDomain: "leveragers.com") == nil)
    }
    
    @Test
    func typingOnlyTheNameUsesTheAccountsDomain() {
        #expect(VoiceSignInEmail.resolve("marie", accountDomain: "leveragers.com") == "marie@leveragers.com")
        #expect(VoiceSignInEmail.resolve(" marie.dupont ", accountDomain: "leveragers.com") == "marie.dupont@leveragers.com")
        #expect(VoiceSignInEmail.resolve("marie@acme.fr", accountDomain: "leveragers.com") == "marie@acme.fr")
        #expect(VoiceSignInEmail.resolve("marie@acme.fr", accountDomain: nil) == "marie@acme.fr")
    }
    
    @Test
    func anythingElseIsNotAnAddress() {
        #expect(VoiceSignInEmail.resolve("", accountDomain: "leveragers.com") == nil)
        #expect(VoiceSignInEmail.resolve("marie", accountDomain: nil) == nil)
        #expect(VoiceSignInEmail.resolve("marie dupont", accountDomain: "leveragers.com") == nil)
        #expect(VoiceSignInEmail.resolve("@leveragers.com", accountDomain: "leveragers.com") == nil)
        #expect(VoiceSignInEmail.resolve("marie@", accountDomain: "leveragers.com") == nil)
        #expect(VoiceSignInEmail.resolve("marie@localhost", accountDomain: "leveragers.com") == nil)
    }
    
    // MARK: - The sheet
    
    @Test
    func aKnownAddressSignsInWithOneTap() async throws {
        var signedInWith: [String] = []
        let viewModel = VoiceSignInScreenViewModel(agentName: "Atlas", agentAvatar: nil, accountDomain: "leveragers.com",
                                                   knownEmail: "marie@leveragers.com") { email in
            signedInWith.append(email)
            return .signedIn
        }
        #expect(!viewModel.context.viewState.isEnteringEmail)
        #expect(viewModel.context.viewState.canContinue)
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .signedIn(email: "marie@leveragers.com") }
        viewModel.context.send(viewAction: .signIn)
        try await deferred.fulfill()
        
        #expect(signedInWith == ["marie@leveragers.com"])
    }
    
    @Test
    func withoutAnAddressTheNameIsAskedOnce() async throws {
        let viewModel = VoiceSignInScreenViewModel(agentName: nil, agentAvatar: nil, accountDomain: "leveragers.com",
                                                   knownEmail: nil) { _ in .signedIn }
        #expect(viewModel.context.viewState.isEnteringEmail)
        #expect(!viewModel.context.viewState.canContinue)
        
        viewModel.context.email = "marie"
        #expect(viewModel.context.viewState.emailToUse == "marie@leveragers.com")
        
        let deferred = deferFulfillment(viewModel.actions) { $0 == .signedIn(email: "marie@leveragers.com") }
        viewModel.context.send(viewAction: .signIn)
        try await deferred.fulfill()
    }
    
    @Test
    func anotherAddressCanReplaceTheKnownOne() {
        let viewModel = VoiceSignInScreenViewModel(agentName: "Atlas", agentAvatar: nil, accountDomain: "leveragers.com",
                                                   knownEmail: "marie@leveragers.com") { _ in .signedIn }
        viewModel.context.send(viewAction: .useAnotherEmail)
        
        #expect(viewModel.context.viewState.isEnteringEmail)
        #expect(viewModel.context.viewState.emailToUse == nil)
        viewModel.context.email = "marie@acme.fr"
        #expect(viewModel.context.viewState.emailToUse == "marie@acme.fr")
    }
    
    @Test
    func aFailureIsShownAndAnInvalidAddressNeverSent() async throws {
        var attempts = 0
        let viewModel = VoiceSignInScreenViewModel(agentName: nil, agentAvatar: nil, accountDomain: nil, knownEmail: nil) { _ in
            attempts += 1
            return .failed(message: "Cette adresse n'est rattachée à aucun espace Leveragers.")
        }
        
        viewModel.context.email = "marie"
        viewModel.context.send(viewAction: .signIn)
        #expect(attempts == 0)
        #expect(viewModel.context.viewState.errorMessage != nil)
        
        viewModel.context.email = "marie@inconnu.fr"
        viewModel.context.send(viewAction: .emailChanged)
        #expect(viewModel.context.viewState.errorMessage == nil)
        
        let deferred = deferFulfillment(viewModel.context.observe(\.viewState.errorMessage)) { $0 == "Cette adresse n'est rattachée à aucun espace Leveragers." }
        viewModel.context.send(viewAction: .signIn)
        try await deferred.fulfill()
        #expect(attempts == 1)
        #expect(!viewModel.context.viewState.isSigningIn)
    }
    
    @Test
    func closingCancels() async throws {
        let viewModel = VoiceSignInScreenViewModel(agentName: "Atlas", agentAvatar: nil, accountDomain: nil, knownEmail: nil) { _ in .signedIn }
        let deferred = deferFulfillment(viewModel.actions) { $0 == .cancelled }
        viewModel.context.send(viewAction: .close)
        try await deferred.fulfill()
    }
}
