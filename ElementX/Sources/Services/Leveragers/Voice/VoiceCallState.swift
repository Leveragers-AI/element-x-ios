//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Observation
import SwiftUI

@MainActor @Observable
final class VoiceCallState {
    static let shared = VoiceCallState()
    
    var isCallOpen = false
    
    private(set) var openCallRoomID: String? {
        didSet { openCallRoomIDSubject.send(openCallRoomID) }
    }
    
    /// Whether the open call goes through the Matrix sync, which must then go on in the background.
    var needsSync: Bool {
        needsSyncSubject.value
    }
    
    /// The edge of the screen where the call's pill floats, while there is one.
    var pillEdge: VerticalEdge?
    /// The top of each composer on screen, which the pill stays above.
    var composerTops: [UUID: CGFloat] = [:]
    
    var callableRoomIDs: Set<String> = [] {
        didSet { callableRoomIDsSubject.send(callableRoomIDs) }
    }
    
    @ObservationIgnored private let openCallRoomIDSubject = CurrentValueSubject<String?, Never>(nil)
    @ObservationIgnored private let needsSyncSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored private let callableRoomIDsSubject = CurrentValueSubject<Set<String>, Never>([])
    
    var openCallRoomIDPublisher: CurrentValuePublisher<String?, Never> {
        openCallRoomIDSubject.asCurrentValuePublisher()
    }
    
    var needsSyncPublisher: CurrentValuePublisher<Bool, Never> {
        needsSyncSubject.asCurrentValuePublisher()
    }
    
    var callableRoomIDsPublisher: CurrentValuePublisher<Set<String>, Never> {
        callableRoomIDsSubject.asCurrentValuePublisher()
    }
    
    @ObservationIgnored var startCallHandler: ((_ roomID: String) -> Void)?
    
    func requestCall(roomID: String) {
        startCallHandler?(roomID)
    }
    
    func callOpened(roomID: String, needsSync: Bool = false) {
        openCallRoomID = roomID
        isCallOpen = true
        needsSyncSubject.send(needsSync)
    }
    
    /// A call that failed stays open until the person closes it, without needing the sync any more.
    func callConnectionChanged(needsSync: Bool) {
        guard isCallOpen, needsSync != self.needsSync else { return }
        needsSyncSubject.send(needsSync)
    }
    
    func callClosed() {
        openCallRoomID = nil
        isCallOpen = false
        needsSyncSubject.send(false)
    }
}

nonisolated extension Notification.Name {
    static let leveragersVoiceCallWillOpen = Notification.Name("LeveragersVoiceCallWillOpen")
}
