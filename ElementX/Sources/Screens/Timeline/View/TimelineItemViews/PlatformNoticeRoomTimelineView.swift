//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: a message of the platform, as a card in place of the bubble.
struct PlatformNoticeRoomTimelineView: View {
    @EnvironmentObject private var context: TimelineViewModel.Context
    
    let timelineItem: PlatformNoticeRoomTimelineItem
    
    /// Kept out of the bubble, which VoiceOver reads from a copy of its content.
    @State private var secret: PlatformNoticeSecretModel?
    
    init(timelineItem: PlatformNoticeRoomTimelineItem) {
        self.timelineItem = timelineItem
        if case .secret(let secret) = timelineItem.notice.kind {
            _secret = State(initialValue: .init(secret: secret))
        }
    }
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            PlatformNoticeCard(notice: timelineItem.notice,
                               wording: .init(notice: timelineItem.notice,
                                              agentName: timelineItem.sender.displayName,
                                              sentAt: timelineItem.timestamp,
                                              // The members may load after the messages, the name then shows up.
                                              reader: .init(personID: timelineItem.notice.personID,
                                                            ownUserID: context.viewState.ownUserID,
                                                            members: context.viewState.members)),
                               secret: secret)
        }
        .task { await secret?.waitForExpiry() }
    }
}

struct PlatformNoticeCard: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    let notice: PlatformNotice
    let wording: PlatformNoticeWording
    var secret: PlatformNoticeSecretModel?
    
    @ScaledMetric(relativeTo: .subheadline) private var secondaryFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var iconScale: CGFloat = 1
    
    private var hasButton: Bool {
        wording.action != nil || secret != nil
    }
    
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 21, style: .continuous)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 11) {
                if let context = wording.context {
                    Text(emphasized(context))
                        .font(.system(size: secondaryFontSize))
                        .foregroundStyle(LeveragersTheme.platformNoticeSecondaryText)
                }
                
                subject
            }
            
            if let action = wording.action {
                button(action)
            }
            
            if let secret {
                PlatformNoticeSecretView(model: secret)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 14, trailing: 14))
        // Cards with a button share one width, so that several in a row line up.
        .frame(maxWidth: hasButton ? .infinity : nil, alignment: .leading)
        .background(LeveragersTheme.noticeCardBackground, in: shape)
        .overlay { shape.strokeBorder(LeveragersTheme.noticeCardBorder) }
    }
    
    private var subject: some View {
        // The largest text sizes leave no room beside the icon.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 11))
            : AnyLayout(HStackLayout(spacing: 13))
        
        return layout {
            PlatformNoticeIcon(kind: notice.kind, size: (hasButton ? 48 : 42) * min(iconScale, 1.5))
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(wording.title)
                    .font(.compound.bodyMDSemibold)
                    .foregroundStyle(.compound.textPrimary)
                
                Group {
                    if let account = wording.account {
                        Text(account)
                    }
                    if let detail = wording.detail {
                        Text(detail)
                    }
                }
                .font(.system(size: secondaryFontSize))
                .foregroundStyle(LeveragersTheme.platformNoticeSecondaryText)
            }
        }
    }
    
    private func button(_ action: PlatformNoticeWording.Action) -> some View {
        Button { openURL(action.url) } label: {
            Text(action.label)
                .font(.system(size: secondaryFontSize, weight: .medium))
                .foregroundStyle(.compound.textOnSolidPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.compound.bgActionPrimaryRest, in: .rect(cornerRadius: 22))
        }
        .buttonStyle(PlatformNoticeButtonStyle())
    }
    
    /// The names in semibold ink, in a sentence of the secondary colour.
    private func emphasized(_ sentence: AttributedString) -> AttributedString {
        var result = sentence
        for run in sentence.runs where run.inlinePresentationIntent == .stronglyEmphasized {
            result[run.range].inlinePresentationIntent = nil
            result[run.range].swiftUI.font = .system(size: secondaryFontSize, weight: .semibold)
            result[run.range].swiftUI.foregroundColor = .compound.textPrimary
        }
        return result
    }
}

struct PlatformNoticeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct PlatformNoticeIcon: View {
    let kind: PlatformNotice.Kind
    let size: CGFloat
    
    private var name: String {
        switch kind {
        case .appShared(_, _, let title, let description, _): PlatformNoticeAppStyle.icon(title: title, description: description)
        case .skillShared: "skill"
        case .keyRequest: "lock"
        case .connectRequest: "plug"
        case .integrationBroken, .claudeLogin: "unplug"
        case .usageLimit: "clock"
        case .claudeRestored, .usageRestored: "check"
        case .messageHeld: "hourglass"
        case .messageUnread, .messageFailed: "message"
        case .secret: "key"
        }
    }
    
    private var tint: LeveragersTheme.PlatformNoticeTint {
        switch kind {
        case .appShared(_, let app, _, _, _): .app(hue: PlatformNoticeAppStyle.hue(for: app))
        case .skillShared: .blue
        case .keyRequest, .connectRequest, .secret: .neutral
        case .integrationBroken, .claudeLogin, .usageLimit, .messageHeld, .messageUnread, .messageFailed: .amber
        case .claudeRestored, .usageRestored: .green
        }
    }
    
    var body: some View {
        Image("platform-notice/\(name)")
            .resizable()
            .frame(width: size * 0.51, height: size * 0.51)
            .foregroundStyle(tint.icon)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: tint.background, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: .rect(cornerRadius: size * 0.29, style: .continuous))
    }
}

struct PlatformNoticeRoomTimelineView_Previews: PreviewProvider {
    static let viewModel = TimelineViewModel.mock
    static let url: URL = "https://app.leveragers.com/x"
    
    static let kinds: [PlatformNotice.Kind] = [
        .appShared(by: "Ashad Hosenbocus", app: "lectures", title: "Lectures", description: "Les livres en cours dans l'équipe", url: url),
        .skillShared(by: "Ashad Hosenbocus", title: "relances", url: url),
        .keyRequest(service: "Axonaut", minutes: 15, url: url),
        .connectRequest(service: "Gmail", minutes: 15, url: url),
        .integrationBroken(service: "Gmail", account: "lea@example.org", url: url),
        .claudeLogin(url: url),
        .claudeRestored,
        .usageLimit(resetsAt: .mock.addingTimeInterval(3600), willResume: true),
        .usageRestored,
        .messageHeld(reason: .limit, url: nil),
        .messageHeld(reason: .claudeLogin, url: url),
        .messageUnread,
        .messageFailed
    ]
    
    static var previews: some View {
        cards(personID: nil)
            .previewDisplayName("Person concerned")
        cards(personID: RoomMemberProxyMock.mockAlice.userID)
            .previewDisplayName("Other member")
    }
    
    static func cards(personID: String?, range: Range<Int> = 0..<kinds.count) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(kinds[range], id: \.self) { kind in
                PlatformNoticeRoomTimelineView(timelineItem: item(.init(kind: kind, personID: personID)))
            }
        }
        .environmentObject(viewModel.context)
        .previewLayout(.sizeThatFits)
    }
    
    private static func item(_ notice: PlatformNotice) -> PlatformNoticeRoomTimelineItem {
        .init(message: NoticeRoomTimelineItem(id: .randomEvent,
                                              timestamp: .mock,
                                              isOutgoing: false,
                                              isEditable: false,
                                              canBeRepliedTo: true,
                                              sender: .init(id: "@kimi:example.org", displayName: "Kimi"),
                                              content: .init(body: "The whole text")),
              notice: notice)
    }
}
