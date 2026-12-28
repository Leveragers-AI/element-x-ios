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
    
    /// Leveragers: the agent that says what it is doing, or is about to: only its dots until the first sentence. Not just after
    /// it has written: it types a moment more after its last message, and the dots would flash below.
    private var agentAtWork: String? {
        guard let stepLines = context?.viewState.stepLines, let agentID = stepLines.agentID else { return nil }
        return stepLine != nil || stepLines.isWithAgentOnly && stepLines.isAgentWorking && !stepLines.mayBeDone ? agentID : nil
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
            AgentStepView(agentID: agentAtWork,
                          line: stepLine,
                          workingSince: context?.viewState.stepLines?.workingSince,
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
    var color: Color = .compound.textPrimary
    
    // Element Web's `lv-frappe` animation: dots 6 pt wide, 10 pt apart, one wave every 1.33 s.
    private static let period = 1.33
    private static let peaks: [Double] = [0.5, 2 / 3, 5 / 6]
    private let restingOpacities = [0.35, 0.6, 0.85]
    
    var body: some View {
        if reduceMotion || ProcessInfo.isRunningTests {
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
                    .fill(color)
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

/// Leveragers: a line of text without a bubble, that nobody takes for an answer. It stands where the agent's next message will come:
/// its avatar, name, margins and insets are those of ``TimelineItemBubbledStylerView``, to be changed with them.
struct AgentStepView: View {
    @Environment(\.timelineContext) private var context
    
    let agentID: String
    /// `nil` until the agent says what it is doing: the dots alone.
    let line: String?
    let workingSince: Date?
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
            
            StepLineView(line: line, workingSince: workingSince)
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

/// Leveragers: the dots never stop, they say that the agent works; the sentence beside them says on what. The room of the tallest
/// sentence stays: the messages above don't move from one to the next.
private struct StepLineView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    let line: String?
    let workingSince: Date?
    @State private var tallest: CGFloat = 0
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            dots
            
            if let line {
                ZStack(alignment: .topLeading) {
                    StepSentence(text: line)
                        .id(line)
                        .transition(reduceMotion ? .identity : SentenceTransition.oneAtATime)
                }
                .animation(reduceMotion ? nil : SentenceTransition.appearing, value: line)
                
                if let workingSince {
                    elapsed(since: workingSince)
                }
            }
        }
        // Where the text of a message starts in its bubble.
        .padding(.leading, 18)
        .padding(.vertical, 10)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tallest = max(tallest, $0) }
        .frame(minHeight: tallest, alignment: .top)
    }
    
    /// On the first line of the sentence.
    private var dots: some View {
        Text(verbatim: " ")
            .font(.compound.bodyLG)
            .hidden()
            .frame(width: 26)
            .overlay { TypingDotsView() }
    }
    
    /// After a minute, how long the job has lasted: a step that lasts never looks frozen.
    private func elapsed(since date: Date) -> some View {
        SwiftUI.TimelineView(.periodic(from: date, by: 60)) { timeline in
            let minutes = Int(timeline.date.timeIntervalSince(date) / 60)
            if minutes >= 1 {
                Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.minutes], width: .abbreviated)))
                    .font(.compound.bodySM)
                    .monospacedDigit()
                    .foregroundStyle(StepSentence.color(lit: 0))
                    .fixedSize()
            }
        }
        .layoutPriority(1)
    }
}

/// Leveragers: a wide, soft light, of the same width whatever the sentence, crosses it, then rests before it comes back.
private struct StepSentence: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    let text: String
    @State private var shownAt = Date.now
    @State private var width: CGFloat = 0
    
    // As in Element Web.
    private static let period = 2.8
    private static let crossing = 0.72
    private static let delay = 0.6
    private static let curve = UnitCurve.bezier(startControlPoint: .init(x: 0.4, y: 0.1), endControlPoint: .init(x: 0.6, y: 0.9))
    private static let halfLight: CGFloat = 88
    private static let light = Gradient(stops: [(-88, 0), (-66, 0.12), (-40, 0.5), (-16, 0.88), (0, 1), (16, 0.88), (40, 0.5), (66, 0.12), (88, 0)]
        .map { Gradient.Stop(color: color(lit: $0.1), location: ($0.0 + halfLight) / (2 * halfLight)) })
    
    var body: some View {
        if reduceMotion || ProcessInfo.isRunningTests {
            sentence
                .foregroundStyle(Self.color(lit: 0))
        } else {
            SwiftUI.TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                let center = center(at: timeline.date)
                sentence
                    .foregroundStyle(LinearGradient(gradient: Self.light,
                                                    startPoint: UnitPoint(x: (center - Self.halfLight) / max(width, 1), y: 0.5),
                                                    endPoint: UnitPoint(x: (center + Self.halfLight) / max(width, 1), y: 0.5)))
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }
    
    /// From 0, the colour at rest, to 1, in the middle of the light.
    static func color(lit: Double) -> Color {
        .compound.textPrimary.opacity(0.66 + 0.34 * lit)
    }
    
    private var sentence: some View {
        Text(text)
            .font(.compound.bodyLG)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
    
    private func center(at date: Date) -> CGFloat {
        let time = max(0, date.timeIntervalSince(shownAt) - Self.delay)
        let progress = Self.curve.value(at: min(time.truncatingRemainder(dividingBy: Self.period) / Self.period / Self.crossing, 1))
        return -120 + (width + 240) * progress
    }
}

/// Leveragers: a sentence comes out of a light blur and goes back into it.
struct SentenceTransition: Transition {
    static let appearing = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.38)
    /// The next one comes once the last one is gone.
    static let oneAtATime = AnyTransition.asymmetric(insertion: .init(Self().animation(appearing.delay(0.17))),
                                                     removal: .init(Self().animation(.easeIn(duration: 0.17))))
    
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity ? 0 : 4)
            .offset(y: phase == .willAppear ? 3 : phase == .didDisappear ? -2 : 0)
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

struct AgentStepView_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        VStack(spacing: 16) {
            step(nil)
            step("Je relis les trois devis")
            step("Je compare les prix et les délais de livraison annoncés par chaque cuisiniste", workingFor: 130)
            step("Je vérifie les garanties", joinsLastMessage: true)
        }
        .previewLayout(.sizeThatFits)
    }
    
    static func step(_ line: String?, workingFor duration: TimeInterval = 0, joinsLastMessage: Bool = false) -> some View {
        AgentStepView(agentID: "Kimi", line: line, workingSince: .now.addingTimeInterval(-duration), joinsLastMessage: joinsLastMessage)
    }
}
