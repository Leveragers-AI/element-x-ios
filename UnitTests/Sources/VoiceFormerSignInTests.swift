//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Security
import Testing

struct VoiceFormerSignInTests {
    private let accessGroup = InfoPlistReader.main.keychainAccessGroupIdentifier
    
    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "com.leveragers.voice.tokens",
         kSecAttrAccount: "voice",
         kSecAttrAccessGroup: accessGroup]
    }
    
    private var isStored: Bool {
        SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess
    }
    
    @Test
    func whatItLeftIsDeletedOnce() throws {
        let suiteName = "VoiceFormerSignInTests-\(UUID().uuidString)"
        let defaults = try #require(TrackedUserDefaults(suiteName: suiteName))
        let accounts = ["@jane:one.example.com", "@john:two.example.com"].map { AccountUserDefaults(userID: $0, store: defaults) }
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            SecItemDelete(item as CFDictionary)
        }
        SecItemDelete(item as CFDictionary)
        try store()
        defaults.set("jane@example.com", forKey: "voice.signInEmail")
        defaults.set(Data("{}".utf8), forKey: "voice.frontDoor.file")
        defaults.set("kept", forKey: "voice.agentRooms")
        for account in accounts {
            account.set("example.com", forKey: "leveragersVoiceEmailDomain")
            account.set("kept", forKey: "seenInvites")
        }
        
        VoiceFormerSignIn.remove(accessGroup: accessGroup, defaults: defaults)
        #expect(!isStored)
        #expect(defaults.object(forKey: "voice.signInEmail") == nil)
        #expect(defaults.object(forKey: "voice.frontDoor.file") == nil)
        #expect(defaults.string(forKey: "voice.agentRooms") == "kept")
        for account in accounts {
            #expect(account.dictionaryRepresentation().keys.sorted() == ["seenInvites"])
        }
        
        try store()
        VoiceFormerSignIn.remove(accessGroup: accessGroup, defaults: defaults)
        #expect(isStored, "only at the first launch")
    }
    
    @Test
    func aRefusalOfTheKeychainIsTriedAgainAtTheNextLaunch() throws {
        let suiteName = "VoiceFormerSignInTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        
        VoiceFormerSignIn.remove(accessGroup: accessGroup + ".other", defaults: defaults)
        #expect(!defaults.bool(forKey: "voice.formerSignInRemoved"))
    }
    
    private func store() throws {
        let attributes = item.merging([kSecValueData: Data("secret".utf8)]) { $1 }
        try #require(SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess)
    }
}
