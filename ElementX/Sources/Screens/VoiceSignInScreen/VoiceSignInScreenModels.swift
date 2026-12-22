//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import UIKit

enum VoiceSignInScreenViewModelAction: Equatable {
    case signedIn(email: String)
    case cancelled
}

/// What the person was doing when signing in became necessary.
enum VoiceSignInReason: Equatable {
    /// Signing in from the settings.
    case settings
    case call(agentName: String)
    /// The session ended while the call was open.
    case resumeCall(agentName: String)
}

enum VoiceSignInOutcome: Equatable {
    case signedIn
    case cancelled
    case failed(message: String)
}

struct VoiceSignInScreenViewState: BindableState {
    let reason: VoiceSignInReason
    var agentAvatar: UIImage?
    let accountDomain: String?
    let knownEmail: String?
    
    var isEnteringEmail: Bool
    var isSigningIn = false
    var errorMessage: String?
    
    var bindings = VoiceSignInScreenViewStateBindings()
    
    var title: String {
        switch reason {
        case .settings: LeveragersL10n.voiceSignInTitle
        case .call(let agentName): LeveragersL10n.voiceSignInTitleAgent(agentName)
        case .resumeCall(let agentName): LeveragersL10n.voiceSignInTitleResume(agentName)
        }
    }
    
    var message: String {
        switch reason {
        case .settings, .call: LeveragersL10n.voiceSignInMessage
        case .resumeCall: LeveragersL10n.voiceSignInMessageResume
        }
    }
    
    var emailPlaceholder: String {
        accountDomain.map(LeveragersL10n.voiceSignInEmailPlaceholderDomain) ?? LeveragersL10n.voiceSignInEmailPlaceholder
    }
    
    var emailToUse: String? {
        isEnteringEmail ? VoiceSignInEmail.resolve(bindings.email, accountDomain: accountDomain) : knownEmail
    }
    
    var canContinue: Bool {
        emailToUse != nil && !isSigningIn
    }
}

struct VoiceSignInScreenViewStateBindings {
    var email = ""
}

enum VoiceSignInScreenViewAction {
    case signIn
    case useAnotherEmail
    case emailChanged
    case close
}

nonisolated enum VoiceSignInEmail {
    static func knownEmail(remembered: String?, lastSignInEmail: String?, accountDomain: String?) -> String? {
        if let remembered = clean(remembered), LeveragersVoiceAccount.emailDomain(of: remembered) != nil {
            return remembered
        }
        if let lastSignInEmail = clean(lastSignInEmail),
           let domain = LeveragersVoiceAccount.emailDomain(of: lastSignInEmail),
           domain == accountDomain {
            return lastSignInEmail
        }
        return nil
    }
    
    static func resolve(_ input: String, accountDomain: String?) -> String? {
        guard let input = clean(input) else { return nil }
        
        if input.contains("@") {
            guard LeveragersVoiceAccount.emailDomain(of: input) != nil, isValidLocalPart(String(input.prefix { $0 != "@" })) else {
                return nil
            }
            return input
        }
        
        guard let accountDomain, isValidLocalPart(input) else { return nil }
        return "\(input)@\(accountDomain)"
    }
    
    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    
    private static func isValidLocalPart(_ part: String) -> Bool {
        !part.isEmpty && part.allSatisfy { $0.isASCII && !$0.isWhitespace && $0 != "@" && $0 != "," && $0 != ";" }
    }
}
