//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VoiceCallRoomTimelineView: View {
    @Environment(\.timelineContext) private var context
    
    let timelineItem: VoiceCallRoomTimelineItem
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            VoiceCallCard(recap: timelineItem.recap,
                          text: timelineItem.content.formattedBody ?? AttributedString(timelineItem.content.body),
                          trailingReservedSize: timelineItem.trailingReservedSize,
                          isCallOpen: VoiceCallState.shared.isCallOpen) {
                context?.send(viewAction: .voiceCallAgain)
            }
        }
    }
}

struct VoiceCallCard: View {
    let recap: VoiceCallRecap
    let text: AttributedString
    var trailingReservedSize: CGSize = .zero
    var isCallOpen = false
    let callAgain: () -> Void
    
    @ScaledMetric(relativeTo: .subheadline) private var badgeSize: CGFloat = 32
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            
            if !text.characters.isEmpty {
                FormattedBodyText(attributedString: text)
            }
            
            HStack(alignment: .bottom, spacing: 0) {
                callAgainButton
                Spacer(minLength: trailingReservedSize.width + 12)
            }
            .padding(.top, 2)
        }
    }
    
    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "phone.fill")
                .font(.compound.bodySMSemibold)
                .foregroundStyle(.compound.iconPrimary)
                .frame(width: badgeSize, height: badgeSize)
                .background(.compound.bgSubtleSecondary, in: .circle)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(LeveragersL10n.voiceCallCardTitle)
                    .font(.leveragersDisplay(size: 15, relativeTo: .subheadline))
                    .foregroundStyle(.compound.textPrimary)
                Text(recap.formattedDuration)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
    
    // Quiet: a conversation can hold many of these cards.
    private var callAgainButton: some View {
        Button(LeveragersL10n.voiceCallCardCallAgain, action: callAgain)
            .buttonStyle(.compound(.secondary, size: .small))
            .disabled(isCallOpen)
    }
}

struct VoiceCallCard_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 24) {
            card(seconds: 184, text: "Nous avons revu le planning de la semaine : la démo client passe à jeudi, et je prépare le compte rendu pour Claire.")
            card(seconds: 42, text: "Rappel envoyé à l'équipe.", isCallOpen: true)
        }
        .padding()
        .background(.compound.bgCanvasDefault)
    }
    
    private static func card(seconds: Int, text: String, isCallOpen: Bool = false) -> some View {
        VoiceCallCard(recap: .init(durationSeconds: seconds, callID: UUID().uuidString),
                      text: AttributedString(text),
                      isCallOpen: isCallOpen) { }
            .padding(14)
            .background(LeveragersTheme.noticeCardBackground, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(LeveragersTheme.noticeCardBorder))
    }
}
