//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct VoiceCallRoomTimelineView: View {
    let timelineItem: VoiceCallRoomTimelineItem
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            VoiceCallCard(recap: timelineItem.recap,
                          text: timelineItem.content.formattedBody ?? AttributedString(timelineItem.content.body),
                          trailingReservedSize: timelineItem.trailingReservedSize)
        }
    }
}

struct VoiceCallCard: View {
    let recap: VoiceCallRecap
    let text: AttributedString
    var trailingReservedSize: CGSize = .zero
    
    @ScaledMetric(relativeTo: .subheadline) private var badgeSize: CGFloat = 32
    
    var body: some View {
        let summary = VoiceCallRecap.summary(of: text)
        VStack(alignment: .leading, spacing: 10) {
            header
            
            if summary.characters.isEmpty {
                Color.clear.frame(width: trailingReservedSize.width, height: trailingReservedSize.height)
            } else {
                FormattedBodyText(attributedString: summary, trailingReservedSize: trailingReservedSize)
            }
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
}

struct VoiceCallCard_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 24) {
            card(seconds: 184, text: "📞 Appel vocal avec Atlas · 3min04\n\nNous avons revu le planning de la semaine : la démo client passe à jeudi, et je prépare le compte rendu pour Claire.")
            card(seconds: 42, text: "Rappel envoyé à l'équipe.")
            card(seconds: 60, text: "📞 Appel vocal avec Atlas · 1min00")
        }
        .padding()
        .background(.compound.bgCanvasDefault)
    }
    
    private static func card(seconds: Int, text: String) -> some View {
        VoiceCallCard(recap: .init(durationSeconds: seconds, callID: UUID().uuidString), text: AttributedString(text))
            .padding(14)
            .background(LeveragersTheme.noticeCardBackground, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(LeveragersTheme.noticeCardBorder))
    }
}
