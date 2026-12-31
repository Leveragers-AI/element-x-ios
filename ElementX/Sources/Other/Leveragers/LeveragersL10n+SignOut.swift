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
    
    /// Your old messages may be lost
    static var signOutUnsavedTitle: String {
        L10n.tr("Leveragers", "sign_out_unsaved_title")
    }
    
    /// We couldn't check that everything is saved. If you sign out now, you may no longer be able to read your old messages. Check your internet connection, then try again in a few minutes.
    static var signOutUnsavedMessage: String {
        L10n.tr("Leveragers", "sign_out_unsaved_message")
    }
    
    /// Stay signed in
    static var signOutUnsavedStay: String {
        L10n.tr("Leveragers", "sign_out_unsaved_stay")
    }
    
    /// Sign out anyway
    static var signOutUnsavedSubmit: String {
        L10n.tr("Leveragers", "sign_out_unsaved_submit")
    }
}

extension UserIndicator {
    /// Shown from the confirmation until the account is gone, or until the warning that not everything is saved.
    static func leveragersSigningOut(id: String) -> UserIndicator {
        UserIndicator(id: id, type: .modal, title: LeveragersL10n.signOutInProgress, persistent: true)
    }
}
