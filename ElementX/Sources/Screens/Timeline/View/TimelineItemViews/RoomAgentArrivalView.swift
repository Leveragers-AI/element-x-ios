//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the start of a room created with a chosen agent; any other room keeps its own.
struct RoomAgentStartView<Content: View>: View {
    @ObservedObject var context: TimelineViewModel.Context
    let roomName: String?
    @ViewBuilder let content: Content
    
    var body: some View {
        Group {
            if let arrival = context.viewState.roomAgent {
                RoomAgentArrivalView(arrival: arrival,
                                     roomName: roomName,
                                     isAsking: context.viewState.isAskingForRoomAgent,
                                     mediaProvider: context.mediaProvider) {
                    context.send(viewAction: .roomAgent(.askAgain))
                } onContinueWithMain: {
                    context.send(viewAction: .roomAgent(.continueWithMainAgent))
                }
            } else {
                content
            }
        }
        .onAppear { context.send(viewAction: .roomAgent(.startOfRoomAppeared)) }
    }
}

struct RoomAgentArrivalView: View {
    let arrival: RoomAgentArrival
    let roomName: String?
    let isAsking: Bool
    let mediaProvider: MediaProviderProtocol?
    let onRetry: () -> Void
    let onContinueWithMain: () -> Void
    
    var body: some View {
        VStack(spacing: 8) {
            AgentAvatar(agent: arrival.agent, size: 80, mediaProvider: mediaProvider)
                .padding(.bottom, 8)
            
            if let title {
                Text(title)
                    .font(.compound.headingMDBold)
                    .foregroundStyle(.compound.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            
            HStack(spacing: 8) {
                Text(detail)
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textSecondary)
                if arrival.status == .arriving {
                    TypingDotsView()
                        .accessibilityHidden(true)
                }
            }
            
            if arrival.status == .missing {
                buttons
                    .padding(.top, 12)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
    }
    
    private var title: String? {
        arrival.status == .missing ? LeveragersL10n.roomAgentMissingTitle(arrival.agent.label) : roomName
    }
    
    private var detail: String {
        switch arrival.status {
        case .arriving: LeveragersL10n.roomAgentArriving(arrival.agent.label)
        case .missing: LeveragersL10n.roomAgentMissingDetail
        case .here where arrival.isCreating: LeveragersL10n.roomAgentCreatingHere(arrival.agent.label)
        case .here: LeveragersL10n.roomAgentAnswersHere(arrival.agent.label)
        }
    }
    
    private var buttons: some View {
        VStack(spacing: 12) {
            Button(L10n.actionRetry, action: onRetry)
                .buttonStyle(.compound(.primary, size: .medium))
            
            if !arrival.agent.isMain {
                Button(LeveragersL10n.roomAgentContinueWith(arrival.main.label), action: onContinueWithMain)
                    .buttonStyle(.compound(.secondary, size: .medium))
            }
        }
        .disabled(isAsking)
    }
}

/// Leveragers: in place of the composer until the agent chosen for the room has joined.
struct RoomAgentComposerClosedView: View {
    let arrival: RoomAgentArrival
    
    var body: some View {
        Text(title)
            .font(.compound.bodyLG)
            .foregroundStyle(.compound.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 10) // Matches the ComposerDisabledView
            .padding(.bottom, 12)
    }
    
    private var title: String {
        if arrival.status == .arriving {
            LeveragersL10n.roomAgentArrivingBar(arrival.agent.label)
        } else if arrival.agent.isMain {
            LeveragersL10n.roomAgentMissingBarMain
        } else {
            LeveragersL10n.roomAgentMissingBar
        }
    }
}

// MARK: - Previews

struct RoomAgentArrivalView_Previews: PreviewProvider, TestablePreview {
    static let offer = AgentOffer.mock(labels: ["Hibiki"])
    
    static var previews: some View {
        // The arrival itself isn't here: its dots never stop moving.
        preview(.init(status: .here, agent: offer.agents[1], main: offer.main, isCreating: false))
            .previewDisplayName("Here")
        preview(.init(status: .here, agent: offer.main, main: offer.main, isCreating: true))
            .previewDisplayName("Creating")
        preview(.init(status: .missing, agent: offer.agents[1], main: offer.main, isCreating: false))
            .previewDisplayName("Missing")
        preview(.init(status: .missing, agent: offer.main, main: offer.main, isCreating: false))
            .previewDisplayName("Main agent missing")
    }
    
    static func preview(_ arrival: RoomAgentArrival) -> some View {
        VStack(spacing: 0) {
            RoomAgentArrivalView(arrival: arrival,
                                 roomName: "Campagne de janvier",
                                 isAsking: false,
                                 mediaProvider: MediaProviderMock(.init())) { } onContinueWithMain: { }
            if arrival.isComposerClosed {
                RoomAgentComposerClosedView(arrival: arrival)
            }
        }
        .background(.compound.bgCanvasDefault)
        .previewLayout(.sizeThatFits)
    }
}
