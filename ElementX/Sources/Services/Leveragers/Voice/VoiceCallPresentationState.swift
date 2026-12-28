//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated enum VoiceCallOverlayState: Equatable {
    case closed
    case fullScreen
    case minimized
    
    enum Event: Equatable {
        case open
        case minimize
        case expand
        case close
    }
    
    func handling(_ event: Event) -> VoiceCallOverlayState? {
        switch (self, event) {
        case (.closed, .open), (.minimized, .open), (.minimized, .expand):
            .fullScreen
        case (.fullScreen, .minimize):
            .minimized
        case (.fullScreen, .close), (.minimized, .close):
            .closed
        default:
            nil
        }
    }
}

nonisolated enum VoiceCallButtonState: Equatable {
    case hidden
    case available
    /// A call is open, in this room or another: its pill replaces the button.
    case duringCall
    
    init(roomID: String, callableRoomIDs: Set<String>, openCallRoomID: String?) {
        guard callableRoomIDs.contains(roomID) || openCallRoomID == roomID else {
            self = .hidden
            return
        }
        
        self = openCallRoomID == nil ? .available : .duringCall
    }
}
