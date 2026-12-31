//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

enum SessionVerificationScreenViewModelAction {
    case finished
}

enum SessionVerificationScreenViewAction {
    case acceptVerificationRequest
    case ignoreVerificationRequest
    case requestVerification
    case restart
    case accept
    case decline
    case cancel
    case done
    /// Leveragers: sends a new request, after cancelling the previous one if needed.
    case resendRequest
}

struct SessionVerificationScreenViewState: BindableState {
    let flow: SessionVerificationScreenFlow
    let learnMoreURL: URL
    var ownProfile: UserProfile
    
    var verificationState: SessionVerificationScreenStateMachine.State
    /// Leveragers: whether the other device hasn't answered the request for a while.
    var isRequestUnanswered = false
    /// Leveragers: whether the other device hasn't confirmed the symbols for a while, once confirmed here.
    var isConfirmationUnanswered = false
    /// Leveragers: whether a new request is about to leave, once the previous one is over.
    var isResendingRequest = false
    /// Leveragers: whether the request couldn't be sent, or the previous one couldn't be cancelled to send it.
    var hasRequestFailed = false
    
    /// Leveragers: whether the screen looks like on Element Web, for the confirmation of this device by another one.
    var isBranded: Bool {
        guard case .deviceInitiator = flow else { return false }
        return LeveragersTheme.hasBrandedIdentityConfirmation
    }
    
    var headerIcon: (keyPath: KeyPath<CompoundIcons, Image>, style: BigIcon.Style) {
        switch verificationState {
        case .initial, .acceptingVerificationRequest, .requestingVerification,
             .verificationRequestAccepted, .startingSasVerification, .sasVerificationStarted,
             .cancelling:
            switch flow {
            case .deviceInitiator, .deviceResponder:
                return (\.devices, .defaultSolid)
            case .userInitiator, .userResponder:
                return (\.userProfileSolid, .defaultSolid)
            }
        case .showingChallenge, .acceptingChallenge, .decliningChallenge:
            return (\.reactionSolid, .defaultSolid)
        case .verified:
            return (\.checkCircleSolid, .successSolid)
        case .cancelled:
            return (\.infoSolid, .alertSolid)
        }
    }
    
    var titleAccessibilityIdentifier: String {
        verificationState == .verified ? A11yIdentifiers.sessionVerificationScreen.verificationComplete : ""
    }
    
    var title: String? {
        switch verificationState {
        case .initial, .acceptingVerificationRequest, .requestingVerification,
             .verificationRequestAccepted, .startingSasVerification, .sasVerificationStarted,
             .cancelling:
            switch flow {
            case .deviceInitiator:
                return L10n.screenSessionVerificationUseAnotherDeviceTitle
            case .userInitiator:
                return L10n.screenSessionVerificationUserInitiatorTitle
            case .deviceResponder, .userResponder:
                return L10n.screenSessionVerificationRequestTitle
            }
        case .showingChallenge:
            return L10n.screenSessionVerificationCompareEmojisTitle
        case .acceptingChallenge:
            return L10n.screenSessionVerificationCompareEmojisTitle
        case .decliningChallenge:
            return L10n.screenSessionVerificationCompareEmojisTitle
        case .verified:
            switch flow {
            case .deviceInitiator, .deviceResponder:
                return L10n.screenSessionVerificationDeviceVerified
            case .userInitiator, .userResponder:
                return L10n.commonVerificationComplete
            }
        case .cancelled:
            return L10n.commonVerificationFailed
        }
    }
    
    var message: String {
        switch verificationState {
        case .initial, .acceptingVerificationRequest, .requestingVerification,
             .verificationRequestAccepted, .startingSasVerification, .sasVerificationStarted,
             .cancelling:
            switch flow {
            case .deviceInitiator:
                return L10n.screenSessionVerificationUseAnotherDeviceSubtitle
            case .userInitiator:
                return L10n.screenSessionVerificationUserInitiatorSubtitle
            case .deviceResponder:
                return L10n.screenSessionVerificationRequestSubtitle
            case .userResponder:
                return L10n.screenSessionVerificationUserResponderSubtitle
            }
        case .showingChallenge, .acceptingChallenge, .decliningChallenge:
            switch flow {
            case .deviceInitiator, .deviceResponder:
                return L10n.screenSessionVerificationCompareEmojisSubtitle
            case .userInitiator, .userResponder:
                return L10n.screenSessionVerificationCompareEmojisUserSubtitle
            }
        case .verified:
            switch flow {
            case .deviceInitiator, .deviceResponder:
                return L10n.screenSessionVerificationCompleteSubtitle
            case .userInitiator, .userResponder:
                return L10n.screenSessionVerificationCompleteUserSubtitle
            }
            
        case .cancelled:
            return L10n.screenSessionVerificationFailedSubtitle
        }
    }
    
    var isWaiting: Bool {
        switch verificationState {
        case .acceptingVerificationRequest, .requestingVerification, .verificationRequestAccepted,
             .startingSasVerification, .sasVerificationStarted, .acceptingChallenge, .decliningChallenge, .cancelling:
            true
        default:
            false
        }
    }
    
    var showIgnoreButton: Bool {
        switch flow {
        case .deviceResponder, .userResponder:
            true
        default:
            false
        }
    }
}
