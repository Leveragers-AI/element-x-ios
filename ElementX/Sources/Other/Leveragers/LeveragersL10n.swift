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
    /// Search for rooms and messages
    static var searchEmptyStateMessage: String {
        tr("screen_roomlist_search_empty_state_message")
    }
    
    /// Mark as unread from here
    static var markAsUnreadFromHere: String {
        tr("screen_room_mark_as_unread_from_here")
    }
    
    /// This document couldn't be opened. Check your connection, then try again.
    static var documentCannotOpen: String {
        tr("document_cannot_open")
    }
    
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
    
    /// Confirm it's you
    static var identityConfirmationTitle: String {
        tr("screen_identity_confirmation_leveragers_title")
    }
    
    /// To protect your conversations, each new device is confirmed once. It takes less than a minute.
    static var identityConfirmationSubtitle: String {
        tr("screen_identity_confirmation_leveragers_subtitle")
    }
    
    /// No other device is signed in to your account. Open Agents on your computer or another phone, then come back here.
    static var identityConfirmationSubtitleAlone: String {
        tr("screen_identity_confirmation_leveragers_subtitle_alone")
    }
    
    /// With another device
    static var identityConfirmationDeviceTitle: String {
        tr("screen_identity_confirmation_leveragers_device_title")
    }
    
    /// A computer or phone where Agents is already open.
    static var identityConfirmationDeviceDescription: String {
        tr("screen_identity_confirmation_leveragers_device_description")
    }
    
    /// No other device is signed in to your account.
    static var identityConfirmationDeviceNone: String {
        tr("screen_identity_confirmation_leveragers_device_none")
    }
    
    /// Use a recovery key
    static var identityConfirmationUseRecoveryKey: String {
        tr("screen_identity_confirmation_leveragers_use_recovery_key")
    }
    
    /// Don't use Agents anywhere else? Use your recovery key. Don't have it? Contact the Leveragers team.
    static var identityConfirmationAloneTip: String {
        tr("screen_identity_confirmation_leveragers_alone_tip")
    }
    
    /// Contact the Leveragers team: they will help you confirm this device.
    static var identityConfirmationContact: String {
        tr("screen_identity_confirmation_leveragers_contact")
    }
    
    /// You're all set
    static var identityConfirmedTitle: String {
        tr("screen_identity_confirmed_leveragers_title")
    }
    
    /// This device can now read all your conversations.
    static var identityConfirmedSubtitle: String {
        tr("screen_identity_confirmed_leveragers_subtitle")
    }
    
    /// Step %1$d of 2
    static func sessionVerificationStep(_ step: Int) -> String {
        L10n.tr("Leveragers", "screen_session_verification_leveragers_step", step)
    }
    
    /// Accept the request on your other device
    static var sessionVerificationWaitingTitle: String {
        tr("screen_session_verification_leveragers_waiting_title")
    }
    
    /// Open Agents on your computer or other phone: a confirmation request just arrived there.
    static var sessionVerificationWaitingSubtitle: String {
        tr("screen_session_verification_leveragers_waiting_subtitle")
    }
    
    /// Waiting for your other device…
    static var sessionVerificationWaitingStatus: String {
        tr("screen_session_verification_leveragers_waiting_status")
    }
    
    /// New sign-in to confirm
    static var sessionVerificationNotificationTitle: String {
        tr("screen_session_verification_leveragers_notification_title")
    }
    
    /// Decline
    static var sessionVerificationNotificationDecline: String {
        tr("screen_session_verification_leveragers_notification_decline")
    }
    
    /// Accept
    static var sessionVerificationNotificationAccept: String {
        tr("screen_session_verification_leveragers_notification_accept")
    }
    
    /// Nothing on your other device?
    static var sessionVerificationSilentTitle: String {
        tr("screen_session_verification_leveragers_silent_title")
    }
    
    /// Check that Agents is open on that device and online, then send the request again.
    static var sessionVerificationSilentSubtitle: String {
        tr("screen_session_verification_leveragers_silent_subtitle")
    }
    
    /// Send the request again
    static var sessionVerificationResend: String {
        tr("screen_session_verification_leveragers_resend")
    }
    
    /// The request couldn't be sent
    static var sessionVerificationFailedTitle: String {
        tr("screen_session_verification_leveragers_failed_title")
    }
    
    /// Check your internet connection, then send the request again.
    static var sessionVerificationFailedSubtitle: String {
        tr("screen_session_verification_leveragers_failed_subtitle")
    }
    
    /// The request was cancelled
    static var sessionVerificationCancelledTitle: String {
        tr("screen_session_verification_leveragers_cancelled_title")
    }
    
    /// You can send it again.
    static var sessionVerificationCancelledSubtitle: String {
        tr("screen_session_verification_leveragers_cancelled_subtitle")
    }
    
    /// Do the symbols match?
    static var sessionVerificationCompareTitle: String {
        tr("screen_session_verification_leveragers_compare_title")
    }
    
    /// Compare them with the ones on your other device, in the same order.
    static var sessionVerificationCompareSubtitle: String {
        tr("screen_session_verification_leveragers_compare_subtitle")
    }
    
    /// Yes, they match
    static var sessionVerificationMatch: String {
        tr("screen_session_verification_leveragers_match")
    }
    
    /// No, they're different
    static var sessionVerificationNoMatch: String {
        tr("screen_session_verification_leveragers_no_match")
    }
    
    /// Keep Agents open on your other device
    static var sessionVerificationUnconfirmedTitle: String {
        tr("screen_session_verification_leveragers_unconfirmed_title")
    }
    
    /// Unlock it if it went to sleep, then confirm these same symbols there.
    static var sessionVerificationUnconfirmedSubtitle: String {
        tr("screen_session_verification_leveragers_unconfirmed_subtitle")
    }
    
    /// Enter your recovery key
    static var recoveryKeyConfirmTitle: String {
        tr("screen_recovery_key_confirm_leveragers_title")
    }
    
    /// 48 characters, in groups of 4.
    static var recoveryKeyConfirmSubtitle: String {
        tr("screen_recovery_key_confirm_leveragers_subtitle")
    }
    
    /// Recovery key
    static var recoveryKeyConfirmLabel: String {
        tr("screen_recovery_key_confirm_leveragers_label")
    }
    
    /// This key doesn't match. Check each group of characters.
    static var recoveryKeyConfirmWrong: String {
        tr("screen_recovery_key_confirm_leveragers_wrong")
    }
    
    /// Don't have your key? Contact the Leveragers team.
    static var recoveryKeyConfirmHelp: String {
        tr("screen_recovery_key_confirm_leveragers_help")
    }
    
    /// Show rooms
    static var sidePanelOpen: String {
        tr("side_panel_open")
    }
    
    /// Search messages
    static var roomSearchTitle: String {
        tr("screen_room_search_title")
    }
    
    /// Search the messages and files of this room
    static var roomSearchEmptyStateMessage: String {
        tr("screen_room_search_empty_state_message")
    }
    
    /// Nothing found yet in the latest messages.
    static var roomSearchNothingYet: String {
        tr("screen_room_search_nothing_yet")
    }
    
    /// Search further
    static var roomSearchFurther: String {
        tr("screen_room_search_further")
    }
    
    private static func tr(_ key: String) -> String {
        L10n.tr("Leveragers", key)
    }
}
