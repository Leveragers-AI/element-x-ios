//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

#if DEBUG

@preconcurrency import AgentVoiceCore
import Foundation

@MainActor
final class VoiceDebugBearerTokenProvider: VoiceAccessTokenProviding {
    static let defaultsKey = "voice.debugBearer"
    
    private let token: String
    
    init?(defaults: UserDefaults = .standard) {
        guard let token = defaults.string(forKey: Self.defaultsKey), !token.isEmpty else { return nil }
        self.token = token
    }
    
    func accessToken() async throws -> String {
        token
    }
    
    func tokenRejected(_ token: String) {
        MXLog.warning("Leveragers Voice: the DEBUG bearer was refused by the server.")
    }
}

#endif
