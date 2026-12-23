//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated struct LeveragersVoiceAccount {
    private let accountSettings: AccountSettings
    
    init(accountSettings: AccountSettings) {
        self.accountSettings = accountSettings
    }
    
    var emailDomain: String? {
        accountSettings.leveragersVoiceEmailDomain
    }
    
    func rememberSignIn(withInput input: String?) {
        accountSettings.leveragersVoiceEmailDomain = Self.emailDomain(of: input)
    }
    
    static func emailDomain(of input: String?) -> String? {
        guard let input = input?.trimmingCharacters(in: .whitespacesAndNewlines),
              let atIndex = input.lastIndex(of: "@"),
              atIndex != input.startIndex else {
            return nil
        }
        
        let domain = input[input.index(after: atIndex)...].lowercased()
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") }),
              domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
            return nil
        }
        return domain
    }
}
