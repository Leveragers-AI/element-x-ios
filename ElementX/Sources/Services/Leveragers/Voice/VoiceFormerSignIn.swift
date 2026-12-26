//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import Security

/// Leveragers Voice: the separate sign-in of the builds before the account's Matrix session was enough.
nonisolated enum VoiceFormerSignIn {
    private static let removedKey = "voice.formerSignInRemoved"
    
    /// Deletes what it left on the device, once. The network isn't used.
    static func remove(accessGroup: String = InfoPlistReader.main.keychainAccessGroupIdentifier,
                       defaults: UserDefaults = LeveragersVoice.sharedDefaults) {
        guard !defaults.bool(forKey: removedKey) else { return }
        
        let status = SecItemDelete([kSecClass: kSecClassGenericPassword,
                                    kSecAttrService: "com.leveragers.voice.tokens",
                                    kSecAttrAccount: "voice",
                                    kSecAttrAccessGroup: accessGroup] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            MXLog.error("Leveragers Voice: the former sign-in wasn't deleted (\(status)), trying again at the next launch.")
            return
        }
        
        defaults.removeObject(forKey: "voice.signInEmail")
        defaults.removeObject(forKey: "voice.frontDoor.file")
        // The email domain, kept with each account's settings (`AccountUserDefaults`).
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("account[") && key.hasSuffix("].leveragersVoiceEmailDomain") {
            defaults.removeObject(forKey: key)
        }
        defaults.set(true, forKey: removedKey)
    }
}
