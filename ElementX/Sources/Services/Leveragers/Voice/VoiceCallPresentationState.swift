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
    case inCall
    case busyElsewhere
    
    init(roomID: String, callableRoomIDs: Set<String>, openCallRoomID: String?) {
        guard callableRoomIDs.contains(roomID) || openCallRoomID == roomID else {
            self = .hidden
            return
        }
        
        if let openCallRoomID {
            self = openCallRoomID == roomID ? .inCall : .busyElsewhere
        } else {
            self = .available
        }
    }
}
