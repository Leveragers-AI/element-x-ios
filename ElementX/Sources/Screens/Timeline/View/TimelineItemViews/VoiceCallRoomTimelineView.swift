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
                          isCallOpen: VoiceCallState.shared.isCallOpen,
                          offersCalls: context.map { VoiceCallState.shared.offersCalls(inRoomID: $0.viewState.roomID) } ?? false) {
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
    var offersCalls = true
    let callAgain: () -> Void
    
    @ScaledMetric(relativeTo: .subheadline) private var badgeSize: CGFloat = 32
    
    private static let brandCyan = Color(red: 44 / 255, green: 248 / 255, blue: 229 / 255)
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            
            if !text.characters.isEmpty {
                FormattedBodyText(attributedString: text)
            }
            
            HStack(alignment: .bottom, spacing: 0) {
                if offersCalls {
                    callAgainButton
                }
                Spacer(minLength: trailingReservedSize.width + 12)
            }
            .frame(minHeight: trailingReservedSize.height)
            .padding(.top, 2)
        }
    }
    
    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "phone.fill")
                .font(.compound.bodySMSemibold)
                .foregroundStyle(Self.brandCyan)
                .frame(width: badgeSize, height: badgeSize)
                .background(.compound.bgActionPrimaryRest, in: .circle)
            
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
    
    private var callAgainButton: some View {
        Button(action: callAgain) {
            HStack(spacing: 6) {
                Image(systemName: "phone.arrow.up.right.fill")
                    .foregroundStyle(Self.brandCyan)
                    .accessibilityHidden(true)
                Text(LeveragersL10n.voiceCallCardCallAgain)
                    .foregroundStyle(.compound.textOnSolidPrimary)
            }
            .font(.compound.bodySMSemibold)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.compound.bgActionPrimaryRest, in: .capsule)
        }
        .buttonStyle(CallAgainButtonStyle())
        .disabled(isCallOpen)
    }
}

private struct CallAgainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

struct VoiceCallCard_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 24) {
            card(seconds: 184, text: "Nous avons revu le planning de la semaine : la démo client passe à jeudi, et je prépare le compte rendu pour Claire.")
            card(seconds: 42, text: "Rappel envoyé à l'équipe.", isCallOpen: true)
            card(seconds: 97, text: "Le devis est parti ce matin.", offersCalls: false)
        }
        .padding()
        .background(.compound.bgCanvasDefault)
    }
    
    private static func card(seconds: Int, text: String, isCallOpen: Bool = false, offersCalls: Bool = true) -> some View {
        VoiceCallCard(recap: .init(durationSeconds: seconds, callID: UUID().uuidString),
                      text: AttributedString(text),
                      isCallOpen: isCallOpen,
                      offersCalls: offersCalls) { }
            .padding(14)
            .background(LeveragersTheme.noticeCardBackground, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(LeveragersTheme.noticeCardBorder))
    }
}
