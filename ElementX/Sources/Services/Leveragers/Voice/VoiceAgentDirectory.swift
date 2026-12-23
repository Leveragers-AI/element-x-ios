//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import UIKit

nonisolated struct VoiceAgentIdentity: Equatable {
    let name: String
    let avatarURL: URL?
}

@MainActor
protocol VoiceAgentDirectoryProtocol {
    func agent(inRoomID roomID: String, agentName: String?) -> VoiceAgentIdentity?
    func loadAvatar(_ url: URL) async -> UIImage?
    func cachedAvatar(_ url: URL) -> UIImage?
    
    var mediaProvider: MediaProviderProtocol? { get }
}

@MainActor
struct UserSessionVoiceAgentDirectory: VoiceAgentDirectoryProtocol {
    let userSession: UserSessionProtocol
    
    private static let avatarSize = CGSize(width: 360, height: 360)
    
    var mediaProvider: MediaProviderProtocol? {
        userSession.mediaProvider
    }
    
    func agent(inRoomID roomID: String, agentName: String?) -> VoiceAgentIdentity? {
        guard let summary = userSession.clientProxy.roomSummaryForIdentifier(roomID) else { return nil }
        return Self.agent(roomName: summary.name, roomAvatarURL: summary.avatarURL, heroes: summary.heroes, agentName: agentName)
    }
    
    func loadAvatar(_ url: URL) async -> UIImage? {
        guard let source = try? MediaSourceProxy(url: url, mimeType: "image/jpeg") else { return nil }
        return try? await userSession.mediaProvider.loadImageRetryingOnReconnection(source, size: Self.avatarSize).value
    }
    
    func cachedAvatar(_ url: URL) -> UIImage? {
        guard let source = try? MediaSourceProxy(url: url, mimeType: "image/jpeg") else { return nil }
        return userSession.mediaProvider.imageFromSource(source, size: Self.avatarSize)
    }
    
    nonisolated static func agent(roomName: String, roomAvatarURL: URL?, heroes: [UserProfile], agentName: String?) -> VoiceAgentIdentity {
        let member = heroes.count == 1 ? heroes.first : heroes.first { agentName != nil && $0.displayName == agentName }
        if let member {
            return VoiceAgentIdentity(name: member.displayName ?? agentName ?? roomName,
                                      avatarURL: member.avatarURL ?? roomAvatarURL)
        }
        return VoiceAgentIdentity(name: agentName ?? roomName, avatarURL: roomAvatarURL)
    }
}
