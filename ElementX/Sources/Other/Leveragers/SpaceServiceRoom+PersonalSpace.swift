//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import CryptoKit
import Foundation

extension [SpaceServiceRoom] {
    /// Leveragers: the user's personal space, which their agent creates under the address
    /// `#pool-space-<agent>-<first 12 hex digits of the SHA-256 of the user's ID>:<server>`.
    func personalSpace(ownUserID: String) -> SpaceServiceRoom? {
        let userHash = SHA256.hash(data: Data(ownUserID.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
        return first { space in
            guard let localPart = space.canonicalAlias?.dropFirst().split(separator: ":").first else { return false }
            return localPart.hasPrefix("pool-space-") && localPart.hasSuffix("-\(userHash)")
        }
    }
}
