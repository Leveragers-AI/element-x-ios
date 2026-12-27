//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Observation
import UIKit

/// Leveragers Voice: whether calls are on for the active account (`LeveragersFeatures`). Off, nothing of Voice shows.
///
/// Read when the account opens, when its Spaces change and each time the app comes back to the foreground. The last
/// answer is kept for each account, so that a launch without network shows the same thing as the one before.
@MainActor @Observable
final class VoiceFeature {
    static let shared = VoiceFeature(defaults: LeveragersVoice.sharedDefaults)
    
    private static let enabledUserIDsKey = "voice.enabledUserIDs"
    
    private(set) var isOn = false {
        didSet {
            if isOn != oldValue {
                isOnSubject.send(isOn)
            }
        }
    }
    
    @ObservationIgnored private let isOnSubject = CurrentValueSubject<Bool, Never>(false)
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var clientProxy: ClientProxyProtocol?
    @ObservationIgnored private var activeUserID: String?
    @ObservationIgnored private var cancellable: AnyCancellable?
    @ObservationIgnored private var reading: Task<Void, Never>?
    
    var isOnPublisher: CurrentValuePublisher<Bool, Never> {
        isOnSubject.asCurrentValuePublisher()
    }
    
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }
    
    /// The active account; without one yet, nothing changes.
    func follow(_ clientProxy: ClientProxyProtocol?) {
        guard let clientProxy, clientProxy !== self.clientProxy else { return }
        self.clientProxy = clientProxy
        activeUserID = clientProxy.userID
        reading?.cancel()
        isOn = enabledUserIDs.contains(clientProxy.userID)
        
        let foreground = NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .map { _ in () }
            .prepend(())
        cancellable = clientProxy.spaceService.topLevelSpacesPublisher
            .map { $0.map(\.id) }
            .removeDuplicates()
            .combineLatest(foreground)
            .sink { [weak self] spaceIDs, _ in
                self?.read(spaceIDs: spaceIDs)
            }
    }
    
    /// An account was removed: nothing of it is kept, and calls are off if it was the active one.
    func remove(userID: String) {
        defaults.set(enabledUserIDs.filter { $0 != userID }, forKey: Self.enabledUserIDsKey)
        guard activeUserID == nil || activeUserID == userID else { return }
        reading?.cancel()
        cancellable = nil
        clientProxy = nil
        activeUserID = nil
        isOn = false
    }
    
    // MARK: - Private
    
    private var enabledUserIDs: [String] {
        defaults.stringArray(forKey: Self.enabledUserIDsKey) ?? []
    }
    
    private func read(spaceIDs: [String]) {
        guard let clientProxy, !spaceIDs.isEmpty else { return }
        reading?.cancel()
        reading = Task { [weak self] in
            let answer = await clientProxy.leveragersVoiceEnabled(inSpaces: spaceIDs)
            guard let self, !Task.isCancelled, let answer else { return }
            let others = enabledUserIDs.filter { $0 != clientProxy.userID }
            defaults.set(answer ? others + [clientProxy.userID] : others, forKey: Self.enabledUserIDsKey)
            isOn = answer
        }
    }
    
    #if DEBUG
    /// For the UI test screens, which have no account.
    func switchOnForTests() {
        isOn = true
    }
    #endif
}
