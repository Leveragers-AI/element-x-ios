//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import Observation

@MainActor @Observable
final class VoiceCallState {
    static let shared = VoiceCallState()
    
    var isCallOpen = false
    
    private(set) var openCallRoomID: String? {
        didSet { openCallRoomIDSubject.send(openCallRoomID) }
    }
    
    var callableRoomIDs: Set<String> = [] {
        didSet { callableRoomIDsSubject.send(callableRoomIDs) }
    }
    
    @ObservationIgnored private let openCallRoomIDSubject = CurrentValueSubject<String?, Never>(nil)
    @ObservationIgnored private let callableRoomIDsSubject = CurrentValueSubject<Set<String>, Never>([])
    
    var openCallRoomIDPublisher: CurrentValuePublisher<String?, Never> {
        openCallRoomIDSubject.asCurrentValuePublisher()
    }
    
    var callableRoomIDsPublisher: CurrentValuePublisher<Set<String>, Never> {
        callableRoomIDsSubject.asCurrentValuePublisher()
    }
    
    @ObservationIgnored var startCallHandler: ((_ roomID: String) -> Void)?
    
    /// Whether calls can be made from this room, by the button of its message bar or of a call card.
    func offersCalls(inRoomID roomID: String) -> Bool {
        VoiceCallButtonState(roomID: roomID, callableRoomIDs: callableRoomIDs, openCallRoomID: openCallRoomID) != .hidden
    }
    
    func requestCall(roomID: String) {
        startCallHandler?(roomID)
    }
    
    func callOpened(roomID: String) {
        openCallRoomID = roomID
        isCallOpen = true
    }
    
    func callClosed() {
        openCallRoomID = nil
        isCallOpen = false
    }
}

nonisolated extension Notification.Name {
    static let leveragersVoiceCallWillOpen = Notification.Name("LeveragersVoiceCallWillOpen")
}
