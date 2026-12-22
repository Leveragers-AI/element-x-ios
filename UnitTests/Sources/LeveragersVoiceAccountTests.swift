//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct LeveragersVoiceAccountTests {
    @Test
    func domainOfAnEmailAddress() {
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@example.com") == "example.com")
        #expect(LeveragersVoiceAccount.emailDomain(of: "  Jane.Doe@Mail.Leveragers.COM ") == "mail.leveragers.com")
        #expect(LeveragersVoiceAccount.emailDomain(of: "\"a@b\"@my-company.fr") == "my-company.fr")
    }
    
    @Test
    func noDomainForAnythingElse() {
        #expect(LeveragersVoiceAccount.emailDomain(of: nil) == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "apple-review") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "@example.com") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@localhost") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@example..com") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@-example.com") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@thé.fr") == nil)
        #expect(LeveragersVoiceAccount.emailDomain(of: "jane@example.com/path") == nil)
    }
    
    @Test
    func theDomainStaysWithItsAccount() {
        let appSettings = AppSettings.volatile()
        let jane = LeveragersVoiceAccount(accountSettings: appSettings.userSettings(for: "@jane:example.com").account)
        let john = LeveragersVoiceAccount(accountSettings: appSettings.userSettings(for: "@john:example.com").account)
        
        jane.rememberSignIn(withInput: "jane@example.com")
        john.rememberSignIn(withInput: "john@leveragers.com")
        
        #expect(jane.emailDomain == "example.com")
        #expect(john.emailDomain == "leveragers.com")
        #expect(LeveragersVoiceAccount(accountSettings: appSettings.userSettings(for: "@jane:example.com").account).emailDomain == "example.com")
    }
    
    @Test
    func aUsernameClearsTheDomain() {
        let accountSettings = AppSettings.volatile().userSettings(for: "@jane:example.com").account
        let account = LeveragersVoiceAccount(accountSettings: accountSettings)
        
        account.rememberSignIn(withInput: "jane@example.com")
        account.rememberSignIn(withInput: "jane")
        
        #expect(account.emailDomain == nil)
    }
    
    @Test
    func signingOutForgetsTheDomain() {
        let accountSettings = AppSettings.volatile().userSettings(for: "@jane:example.com").account
        let account = LeveragersVoiceAccount(accountSettings: accountSettings)
        account.rememberSignIn(withInput: "jane@example.com")
        
        accountSettings.reset()
        
        #expect(account.emailDomain == nil)
    }
}
