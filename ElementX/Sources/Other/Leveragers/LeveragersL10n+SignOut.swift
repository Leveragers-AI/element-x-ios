//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

extension LeveragersL10n {
    /// Sign out of this device?
    static var signOutConfirmationTitle: String {
        L10n.tr("Leveragers", "sign_out_confirmation_title")
    }
    
    /// Sign out
    static var signOutConfirmationSubmit: String {
        L10n.tr("Leveragers", "sign_out_confirmation_submit")
    }
    
    /// Signing out…
    static var signOutInProgress: String {
        L10n.tr("Leveragers", "sign_out_in_progress")
    }
}

extension UserIndicator {
    /// Shown from the confirmation until the account is gone.
    static func leveragersSigningOut(id: String) -> UserIndicator {
        UserIndicator(id: id, type: .modal, title: LeveragersL10n.signOutInProgress, persistent: true)
    }
}
