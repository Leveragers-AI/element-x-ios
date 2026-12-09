//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

/// Leveragers: accepts the new identity of a member who reset it, as the banner's button does.
enum IdentityResetAcceptor {
    /// Accepts (pins) the member's current identity and says whether the banner can be skipped.
    static func accept(_ userID: String, clientProxy: ClientProxyProtocol) async -> Bool {
        guard AppSettings.acceptsIdentityResets else {
            return false
        }
        
        guard case .failure(let error) = await clientProxy.pinUserIdentity(userID) else {
            return true
        }
        
        MXLog.error("Failed accepting the reset identity of \(userID), showing the banner: \(error)")
        return false
    }
}
