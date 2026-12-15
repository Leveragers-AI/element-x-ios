//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

final class SyncStallDetectorTests {
    private let clock = ManualClock()
    private let (stalledChanges, stalledChangesContinuation) = AsyncStream<Bool>.makeStream()
    private lazy var detector = SyncStallDetector(clock: clock) { [stalledChangesContinuation] in stalledChangesContinuation.yield($0) }
    
    @Test("The sync is stalled when no response comes within 15 seconds of starting")
    func firstResponseMissing() async throws {
        detector.syncStarted()
        #expect(await clock.waitForScheduledSleep() == .seconds(15))
        
        let deferred = deferFulfillment(stalledChanges) { $0 }
        clock.advance(by: .seconds(15))
        try await deferred.fulfill()
        #expect(detector.isStalled)
    }
    
    @Test("The sync isn't stalled by the homeserver's 30 second long poll, only after 45 seconds")
    func nextResponseMissing() async throws {
        detector.syncStarted()
        await clock.waitForScheduledSleep()
        detector.syncResponded()
        #expect(await clock.waitForScheduledSleep() == .seconds(45))
        
        // Still waiting: the deadline hasn't come.
        clock.advance(by: .seconds(30))
        #expect(clock.hasPendingSleep)
        #expect(!detector.isStalled)
        
        let deferred = deferFulfillment(stalledChanges) { $0 }
        clock.advance(by: .seconds(15))
        try await deferred.fulfill()
    }
    
    @Test("A response after a stall makes the sync healthy again")
    func recovery() async throws {
        try await stall()
        
        let deferred = deferFulfillment(stalledChanges) { !$0 }
        detector.syncResponded()
        try await deferred.fulfill()
        #expect(!detector.isStalled)
    }
    
    @Test("Stopping the sync clears the stall and stops waiting for a response")
    func stop() async throws {
        try await stall()
        
        detector.syncStopped()
        #expect(!detector.isStalled)
        #expect(!clock.hasPendingSleep)
        
        // A response that was already on its way doesn't start waiting again.
        detector.syncResponded()
        #expect(!clock.hasPendingSleep)
    }
    
    @Test("Restarting the sync clears the stall and waits 15 seconds again")
    func restart() async throws {
        try await stall()
        
        detector.syncStarted()
        #expect(!detector.isStalled)
        #expect(await clock.waitForScheduledSleep() == .seconds(15))
    }
    
    @Test("A response that comes as the deadline passes doesn't leave the sync stalled")
    func responseAtDeadline() async throws {
        detector.syncStarted()
        await clock.waitForScheduledSleep()
        
        // The deadline passes, then a response arrives before the timer gets to run.
        clock.advance(by: .seconds(15))
        detector.syncResponded()
        #expect(await clock.waitForScheduledSleep() == .seconds(45))
        
        // Give the cancelled timer the time to run.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!detector.isStalled)
    }
    
    // MARK: - Helpers
    
    private func stall() async throws {
        detector.syncStarted()
        await clock.waitForScheduledSleep()
        let deferred = deferFulfillment(stalledChanges) { $0 }
        clock.advance(by: .seconds(15))
        try await deferred.fulfill()
    }
}
