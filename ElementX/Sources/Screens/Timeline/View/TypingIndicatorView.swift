//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

struct TypingIndicatorView: View {
    @ObservedObject var typingMembers: TypingMembersObservableObject
    /// Leveragers: the margin on each side of the cell. The bubble of the agent goes over it, to stand where messages do.
    var cellMargin: CGFloat = 0
    @State private var didShowTextOnce = false
    
    @Environment(\.timelineContext) private var context
    
    private let bubbleHeight: CGFloat = 28
    private let bubbleVerticalPadding: CGFloat = 4
    
    var body: some View {
        if AppSettings.showsTypingBubble {
            bubble
                .animation(.elementDefault, value: typingMembers.members.isEmpty)
                .animation(.elementDefault, value: agentAtWork == nil)
                .onChange(of: stepLine == nil, initial: true) { _, isNil in
                    if !isNil {
                        didShowTextOnce = true
                    }
                }
                .onChange(of: typingMembers.members) { _, newValue in
                    if !newValue.isEmpty {
                        didShowTextOnce = true
                    }
                }
        } else {
            label
        }
    }
    
    /// Leveragers: what the agent of the room is doing, in place of the dots.
    private var stepLine: String? {
        context?.viewState.stepLines?.line
    }
    
    /// Leveragers: the agent that says what it is doing, or is about to: only its dots until the first sentence. Not below what
    /// it has just written: it types until the end of its turn, and the dots would come and go under its answer.
    private var agentAtWork: String? {
        guard let stepLines = context?.viewState.stepLines, let agentID = stepLines.agentID else { return nil }
        return stepLine != nil || stepLines.isWithAgentOnly && stepLines.isAgentWorking && !joinsLastMessage(agentID) ? agentID : nil
    }
    
    private func agentName(_ agentID: String) -> String {
        context?.viewState.members[agentID]?.displayName ?? agentID
    }
    
    private func joinsLastMessage(_ agentID: String) -> Bool {
        typingMembers.lastMessage?.isJoined(by: agentID) == true
    }
    
    /// Leveragers: the avatars of the people typing and Element Web's typing dots, the names read by VoiceOver.
    @ViewBuilder
    private var bubble: some View {
        if let agentAtWork {
            AgentBubble(agentID: agentAtWork,
                        line: stepLine,
                        joinsLastMessage: joinsLastMessage(agentAtWork))
                .padding(.horizontal, -cellMargin)
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(stepLine ?? agentName(agentAtWork) + L10n.screenRoomTypingNotificationSingularIos))
        } else if typingMembers.members.isEmpty || context?.viewState.stepLines?.isWithAgentOnly == true {
            // Once shown, the bubble's room stays so that the timeline doesn't jump each time someone types.
            // Otherwise, together with the margins and minSize on the contentConfiguration, keeps the cell small.
            // Nor below an agent that says what it is doing: its message comes in the place of the bubble.
            Color.clear
                .frame(height: didShowTextOnce && context?.viewState.stepLines?.agentID == nil ? bubbleHeight + 2 * bubbleVerticalPadding : 1)
        } else {
            HStack(spacing: 9) {
                avatars
                TypingDotsView()
                    .padding(.horizontal, 14)
                    .frame(height: bubbleHeight)
                    .background(.compound._bgBubbleIncoming, in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 16)
            .padding(.vertical, bubbleVerticalPadding)
            .transition(.opacity.combined(with: .offset(y: 6)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(accessibilityText))
        }
    }
    
    private var avatars: some View {
        HStack(spacing: -6) {
            ForEach(typingMembers.members.prefix(3), id: \.self) { name in
                let member = member(named: name)
                LoadableAvatarImage(url: member?.value.avatarURL,
                                    name: name,
                                    contentID: member?.key ?? name,
                                    avatarSize: .user(on: .typingIndicator),
                                    mediaProvider: context?.mediaProvider)
                    .overlay {
                        Circle()
                            .inset(by: -1)
                            .stroke(.compound.bgCanvasDefault, lineWidth: 2)
                    }
            }
        }
    }
    
    private var label: some View {
        content
            .font(.compound.bodySM)
            .foregroundColor(.compound.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 4)
            .animation(.elementDefault, value: typingMembers.members)
            .onChange(of: typingMembers.members) { _, newValue in
                if !newValue.isEmpty {
                    didShowTextOnce = true
                }
            }
    }
    
    @ViewBuilder
    private var content: some View {
        // Plurals with string arguments aren't generated correctly by so we need to work around that
        // https://github.com/SwiftGen/SwiftGen/issues/1089
        
        switch typingMembers.members.count {
        case 1:
            let firstMember = typingMembers.members[0]
            
            Text(firstMember).bold() +
                Text(L10n.screenRoomTypingNotificationSingularIos)
        case 2:
            let firstMember = typingMembers.members[0]
            let lastMember = typingMembers.members[1]
            
            Text(L10n.screenRoomTypingTwoMembers(firstMember, lastMember)).bold() +
                Text(L10n.screenRoomTypingNotificationPluralIos)
        case 3...:
            let firstMember = typingMembers.members[0]
            let lastMember = typingMembers.members[1]
            
            Text(L10n.tr("Localizable", "screen_room_typing_many_members_first_component_ios", firstMember, lastMember)).bold() +
                Text(L10n.tr("Localizable", "common_many_members", typingMembers.members.count - 2)).bold() +
                Text(L10n.screenRoomTypingNotificationPluralIos)
        default:
            if didShowTextOnce {
                Text(L10n.screenRoomTypingNotificationSingularIos)
                    .opacity(0)
            } else {
                // Together with the margins and minSize on the contentConfiguration forces the tableView cell to be small
                Rectangle()
                    .frame(height: 1)
                    .opacity(0)
            }
        }
    }
    
    // The typing members are display names: the members are matched on them to find the avatars.
    private func member(named name: String) -> (key: String, value: RoomMemberState)? {
        context?.viewState.members.first { ($0.value.displayName ?? $0.key) == name }
    }
    
    private var accessibilityText: String {
        let members = typingMembers.members
        switch members.count {
        case 1:
            return members[0] + L10n.screenRoomTypingNotificationSingularIos
        case 2:
            return L10n.screenRoomTypingTwoMembers(members[0], members[1]) + L10n.screenRoomTypingNotificationPluralIos
        default:
            return L10n.tr("Localizable", "screen_room_typing_many_members_first_component_ios", members[0], members[1]) +
                L10n.tr("Localizable", "common_many_members", members.count - 2) +
                L10n.screenRoomTypingNotificationPluralIos
        }
    }
}

/// Leveragers: Element Web's typing dots, a wave that lifts, enlarges and darkens each dot in turn.
struct TypingDotsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var size: CGFloat = 6
    
    // Element Web's `lv-frappe` animation: dots 6 pt wide, 10 pt apart, one wave every 1.33 s.
    private static let period = 1.33
    private static let peaks: [Double] = [0.5, 2 / 3, 5 / 6]
    private let restingOpacities = [0.35, 0.6, 0.85]
    
    var body: some View {
        if reduceMotion {
            dots { index in (opacity: restingOpacities[index], lift: 0) }
        } else {
            SwiftUI.TimelineView(.animation) { timeline in
                dots { index in
                    let lift = Self.lift(at: timeline.date.timeIntervalSinceReferenceDate, dot: index)
                    return (opacity: 0.45 + 0.55 * lift, lift: lift)
                }
            }
        }
    }
    
    private func dots(_ style: @escaping (Int) -> (opacity: Double, lift: Double)) -> some View {
        HStack(spacing: size * 2 / 3) {
            ForEach(0..<3) { index in
                let style = style(index)
                Circle()
                    .fill(.compound.textPrimary)
                    .frame(width: size, height: size)
                    .opacity(style.opacity)
                    .scaleEffect(1 + 0.25 * style.lift)
                    .offset(y: 0.75 - 1.5 * style.lift)
            }
        }
    }
    
    /// How far a dot is in its wave, from 0 (resting) to 1 (top), matching the keyframes of Element Web.
    static func lift(at time: TimeInterval, dot index: Int) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        var distance = abs(phase - peaks[index])
        distance = min(distance, 1 - distance)
        return pow((1 + cos(2 * .pi * distance)) / 2, 1.5)
    }
}

/// Leveragers: the bubble stands where the agent's next message will come. Its avatar, name, margins, insets and corners are those of
/// ``TimelineItemBubbledStylerView``, to be changed with them.
struct AgentBubble: View {
    @Environment(\.timelineContext) private var context
    
    let agentID: String
    /// `nil` until the agent says what it is doing: the dots alone.
    let line: String?
    /// The agent wrote the last message: the next one joins it, without avatar nor name.
    let joinsLastMessage: Bool
    
    private var isDM: Bool {
        context?.viewState.isDM == true
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: -8) {
            if !joinsLastMessage, !isDM {
                header
                    .zIndex(1)
            }
            
            StepLineBubble(line: line)
                .environment(\.timelineGroupStyle, joinsLastMessage ? .last : .single)
                .padding(.top, !joinsLastMessage && isDM ? 8 : 0)
                .padding(.leading, isDM ? 8 : 16)
                .padding(.trailing, 56)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
    }
    
    private var header: some View {
        let member = context?.viewState.members[agentID]
        return HStack(alignment: .top, spacing: 4) {
            LoadableAvatarImage(url: member?.avatarURL,
                                name: member?.displayName,
                                contentID: agentID,
                                avatarSize: .user(on: .timeline),
                                mediaProvider: context?.mediaProvider)
                .overlay {
                    Circle()
                        .inset(by: -1)
                        .stroke(.compound.bgCanvasDefault, lineWidth: 2)
                }
            
            Text(member?.displayName ?? agentID)
                .font(.compound.bodySMSemibold)
                .foregroundStyle(.compound.decorativeColor(for: agentID).text)
                .lineLimit(1)
                .scaledPadding(.top, 3)
        }
        .padding(.top, 8)
    }
}

/// Leveragers: the sentence takes its final width at once and only the bubble around it moves, so that no word changes line on
/// the way. The room of the tallest one stays: the messages above don't move from one sentence to the next.
private struct StepLineBubble: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    let line: String?
    @State private var tallest: CGFloat = 0
    
    /// One pass of the light over the text, as in Element Web.
    private let period = 2.6
    
    var body: some View {
        ZStack(alignment: .topLeading) {
            sentence
                .id(line)
                .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 9)),
                                                                   removal: .opacity.combined(with: .offset(y: -9))))
        }
        .padding(.horizontal, 4) // Like the text of a message, in addition to the insets.
        .bubbleBackground(isOutgoing: false,
                          insets: .init(top: 10, leading: 14, bottom: 10, trailing: 14),
                          color: .compound._bgBubbleIncoming)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: line)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tallest = max(tallest, $0) }
        .frame(minHeight: tallest, alignment: .top)
    }
    
    @ViewBuilder
    private var sentence: some View {
        if let line {
            if reduceMotion {
                text(line, wave: nil)
                    .foregroundStyle(.compound.textSecondary)
            } else {
                SwiftUI.TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    let center = -0.4 + 1.8 * time.truncatingRemainder(dividingBy: period) / period
                    text(line, wave: time)
                        .foregroundStyle(LinearGradient(colors: [.compound.textSecondary, .compound.textPrimary, .compound.textSecondary],
                                                        startPoint: UnitPoint(x: center - 0.3, y: 0.5),
                                                        endPoint: UnitPoint(x: center + 0.3, y: 0.5)))
                }
            }
        } else {
            Text(verbatim: " ")
                .font(.compound.bodyLG)
                .hidden()
                .frame(width: 18)
                .overlay { TypingDotsView(size: 4).opacity(0.8) }
        }
    }
    
    /// The dots are part of the text and end the sentence, on its line: they follow its last word wherever it falls, and what
    /// separates them never breaks the line. They keep moving when the sentence does not, so that a step that lasts never looks frozen.
    private func text(_ line: String, wave time: TimeInterval?) -> some View {
        let dots = (0..<3).reduce(Text(verbatim: String(line.suffix(1))).kerning(8)) { text, index in
            let lift = time.map { TypingDotsView.lift(at: $0, dot: index) }
            let gap = index == 0 ? Text(verbatim: "\u{2060}") : Text(verbatim: "\u{00A0}").font(.system(size: 10))
            return text + gap + Text(Image(systemName: "circle.fill"))
                .font(.system(size: 3.5))
                .baselineOffset(0.5 + 2.5 * (lift ?? 0))
                .foregroundStyle(Color.compound.textPrimary.opacity(lift.map { 0.35 + 0.45 * $0 } ?? 0.5))
        }
        return (Text(verbatim: String(line.dropLast())) + dots)
            .font(.compound.bodyLG)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct TypingIndicatorView_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        VStack(alignment: .leading, spacing: 16.0) {
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice"]))
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice", "Bob"]))
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice", "Bob", "Charlie"]))
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice", "Bob", "Charlie", "Dan"]))
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice", "Bob", "Charlie", "Dan", "Frannie"]))
            TypingIndicatorView(typingMembers: TypingMembersObservableObject(members: ["Alice with her very long display name", "Bob", "Charlie", "Dan", "Frannie"]))
        }
        .frame(width: 300)
    }
}
