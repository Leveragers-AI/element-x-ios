//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
@preconcurrency import AgentVoiceCore
@preconcurrency import AgentVoiceUI
import Observation
import UIKit

@MainActor
final class VoiceLiveActivityBridge {
    private let model: CallModel
    private let controller = CallActivityController()
    
    private var callGeneration = 0
    
    private static var launchCleanUp: Task<Void, Never>?
    
    init(model: CallModel) {
        self.model = model
        
        let actions = CallActivityActions.shared
        actions.hangUp = { [weak self] in
            self?.hangUpFromCard()
        }
        actions.toggleMic = { [weak self] in
            await self?.toggleMicFromCard()
        }
    }
    
    static func cleanUpAtLaunch() {
        guard launchCleanUp == nil else { return }
        launchCleanUp = Task { await CallActivityController.endStrays() }
    }
    
    func callStarted(agentName: String, avatar: UIImage?) {
        callGeneration += 1
        let generation = callGeneration
        let cleanUp = Self.launchCleanUp
        
        Task {
            await cleanUp?.value
            guard generation == callGeneration else { return }
            controller.start(agentName: agentName,
                             avatar: avatar,
                             language: CallActivityLanguage(AppLocale.shared.language),
                             state: currentState)
            observeCall(generation)
        }
    }
    
    func callEnded() {
        callGeneration += 1
        controller.end()
    }
    
    // MARK: - Private
    
    private var currentState: CallActivityAttributes.ContentState {
        CallActivityAttributes.ContentState(CallVisualState(model.visualInput), startedAt: model.callStartedAt)
    }
    
    private func observeCall(_ generation: Int) {
        guard generation == callGeneration else { return }
        
        withObservationTracking {
            _ = model.visualInput
            _ = model.callStartedAt
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, generation == callGeneration else { return }
                controller.update(currentState)
                observeCall(generation)
            }
        }
    }
    
    private func hangUpFromCard() {
        guard model.callPresented else {
            controller.end()
            Task { await CallActivityController.endStrays() }
            return
        }
        model.endCall()
    }
    
    private func toggleMicFromCard() async {
        guard model.callPresented else { return }
        model.toggleMicMuted()
        await controller.pushNow(currentState)
    }
}
