//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: tells when the running sync stops getting responses although iOS reports the network as reachable.
///
/// On a Wi-Fi that no longer reaches the internet, Apple's networking falls back to cellular but the SDK's
/// connections stay on the Wi-Fi and time out again and again, without the sync service ever going offline.
final class SyncStallDetector {
    /// The first response after starting comes within a second.
    static let firstResponseDelay: Duration = .seconds(15)
    /// The homeserver answers each long poll within 30 seconds, even when nothing happens.
    static let nextResponseDelay: Duration = .seconds(45)
    
    private(set) var isStalled = false
    
    private let clock: any Clock<Duration>
    private let onStalledChange: (Bool) -> Void
    private var isRunning = false
    private var deadlineTask: Task<Void, Never>?
    
    init(clock: any Clock<Duration> = ContinuousClock(), onStalledChange: @escaping (Bool) -> Void) {
        self.clock = clock
        self.onStalledChange = onStalledChange
    }
    
    func syncStarted() {
        isRunning = true
        setStalled(false)
        waitForResponse(within: Self.firstResponseDelay)
    }
    
    func syncResponded() {
        guard isRunning else { return }
        setStalled(false)
        waitForResponse(within: Self.nextResponseDelay)
    }
    
    func syncStopped() {
        isRunning = false
        deadlineTask?.cancel()
        deadlineTask = nil
        setStalled(false)
    }
    
    private func waitForResponse(within delay: Duration) {
        deadlineTask?.cancel()
        deadlineTask = Task { [weak self, clock] in
            // A response can cancel the timer after its sleep has ended but before it runs.
            guard await (try? clock.sleep(for: delay)) != nil, !Task.isCancelled, let self, isRunning else { return }
            MXLog.warning("No sync response for \(delay), the homeserver looks unreachable.")
            setStalled(true)
        }
    }
    
    private func setStalled(_ isStalled: Bool) {
        guard isStalled != self.isStalled else { return }
        self.isStalled = isStalled
        onStalledChange(isStalled)
    }
}
