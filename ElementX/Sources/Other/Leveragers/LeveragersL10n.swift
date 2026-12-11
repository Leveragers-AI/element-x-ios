//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: our own texts, in `Leveragers.strings` (English and French), kept apart from Element's string files
/// that each sync replaces.
nonisolated enum LeveragersL10n {
    /// You don't have a space to create a room in. Contact us.
    static var createRoomNoSpace: String {
        tr("screen_create_room_no_space")
    }
    
    /// The room couldn't be added to its space, so it wasn't created. Try again.
    static var createRoomErrorAddingToSpace: String {
        tr("screen_create_room_error_adding_to_space")
    }
    
    /// The room couldn't be added to its space, nor removed. Contact us so that we remove it.
    static var createRoomErrorLeavingRoomOutsideSpace: String {
        tr("screen_create_room_error_leaving_room_outside_space")
    }
    
    /// Email
    static var signInEmailLabel: String {
        tr("screen_sign_in_email_label")
    }
    
    /// Email address
    static var signInEmailPlaceholder: String {
        tr("screen_sign_in_email_placeholder")
    }
    
    /// Sign in with your email address
    static var signInMessage: String {
        tr("screen_sign_in_message")
    }
    
    /// Continue
    static var signInContinue: String {
        tr("screen_sign_in_continue")
    }
    
    /// Enter a valid email address.
    static var signInErrorInvalidEmail: String {
        tr("screen_sign_in_error_invalid_email")
    }
    
    /// Can't reach sign-in. Check your connection and try again.
    static var signInErrorFrontDoorUnavailable: String {
        tr("screen_sign_in_error_front_door_unavailable")
    }
    
    /// Full screen
    static var documentModeFullScreen: String {
        tr("screen_document_mode_full_screen")
    }
    
    /// Exit full screen
    static var documentModeExitFullScreen: String {
        tr("screen_document_mode_exit_full_screen")
    }
    
    /// Conversation width
    static var documentModeResizeHandle: String {
        tr("screen_document_mode_resize_handle")
    }
    
    /// Copied
    static var codeBlockCopied: String {
        tr("code_block_copied")
    }
    
    /// Rows not shown: %1$d. Save the file to see them all.
    static func documentRowsNotShown(_ count: Int) -> String {
        L10n.tr("Leveragers", "screen_document_rows_not_shown", count)
    }
    
    /// Server unreachable, try turning off Wi-Fi
    static var serverUnreachable: String {
        tr("common_server_unreachable")
    }
    
    private static func tr(_ key: String) -> String {
        L10n.tr("Leveragers", key)
    }
}
