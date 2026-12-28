//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
@preconcurrency import AgentVoiceCore
@preconcurrency import AgentVoiceUI
import Combine
import Observation
import UIKit

@MainActor
final class VoiceLiveActivityBridge {
    /// The call of the card, as long as it lasts.
    private var model: CallModel?
    private let controller = CallActivityController()
    
    private var callGeneration = 0
    private var cancellables = Set<AnyCancellable>()
    
    private static var launchCleanUp: Task<Void, Never>?
    
    init() {
        let actions = CallActivityActions.shared
        actions.hangUp = { [weak self] in
            await self?.hangUpFromCard()
        }
        actions.toggleMic = { [weak self] in
            await self?.toggleMicFromCard()
        }
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { _ in Self.removeCardsBeforeTermination() }
            .store(in: &cancellables)
    }
    
    static func cleanUpAtLaunch() {
        guard launchCleanUp == nil else { return }
        launchCleanUp = Task { await CallActivityController.endStrays() }
    }
    
    func callStarted(model: CallModel, agentName: String, avatar: UIImage?) {
        self.model = model
        callGeneration += 1
        let generation = callGeneration
        let cleanUp = Self.launchCleanUp
        
        Task {
            await cleanUp?.value
            guard generation == callGeneration else { return }
            controller.start(agentName: agentName,
                             avatar: avatar,
                             language: CallActivityLanguage(AppLocale.shared.language),
                             state: Self.state(of: model))
            observeCall(model, generation: generation)
        }
    }
    
    func callEnded() {
        callGeneration += 1
        model = nil
        controller.end()
    }
    
    // MARK: - Private
    
    private static func state(of model: CallModel) -> CallActivityAttributes.ContentState {
        CallActivityAttributes.ContentState(CallVisualState(model.visualInput), startedAt: model.callStartedAt)
    }
    
    private func observeCall(_ model: CallModel, generation: Int) {
        guard generation == callGeneration else { return }
        
        withObservationTracking {
            _ = model.visualInput
            _ = model.callStartedAt
        } onChange: { [weak self, weak model] in
            Task { @MainActor [weak self, weak model] in
                guard let self, let model, generation == callGeneration else { return }
                controller.update(Self.state(of: model))
                observeCall(model, generation: generation)
            }
        }
    }
    
    private func hangUpFromCard() async {
        guard let model, model.callPresented else {
            await CallActivityController.endStrays()
            return
        }
        model.endCall()
        await controller.endNow()
    }
    
    /// The app is being closed mid-call: without this, the card would count on until the next launch.
    private static func removeCardsBeforeTermination() {
        let removed = DispatchSemaphore(value: 0)
        Task.detached {
            await CallActivityController.endStrays()
            removed.signal()
        }
        _ = removed.wait(timeout: .now() + 1)
    }
    
    private func toggleMicFromCard() async {
        guard let model, model.callPresented else { return }
        model.toggleMicMuted()
        await controller.pushNow(Self.state(of: model))
    }
}
