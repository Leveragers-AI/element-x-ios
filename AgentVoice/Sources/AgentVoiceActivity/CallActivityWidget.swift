import ActivityKit
import SwiftUI
import WidgetKit

/// The call's Live Activity: the lock-screen card and the three Dynamic Island presentations.
/// The widget extension's bundle lists it:
///
/// ```swift
/// @main struct CallActivityBundle: WidgetBundle {
///     var body: some Widget { CallActivityWidget() }
/// }
/// ```
public struct CallActivityWidget: Widget {
    public init() { }
    
    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: CallActivityAttributes.self) { context in
            CallActivityCard(attributes: context.attributes, state: context.state)
                // Navy, not white: on a photo wallpaper a white card reads as a system alert; the
                // product is turquoise on navy, like its icon and its orb.
                .activityBackgroundTint(VoiceBrand.night)
                .activitySystemActionForegroundColor(VoiceBrand.turquoise)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CallAgentBadge(initial: context.attributes.initial,
                                   portrait: context.attributes.portrait,
                                   tone: context.state.tone, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let startedAt = context.state.startedAt {
                        CallTimer(since: startedAt, alignment: .trailing)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.agentName)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                        Text(context.state.status)
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    CallActivityControls(micMuted: context.state.micMuted, isOver: context.state.isOver,
                                         language: context.attributes.language)
                        .padding(.top, 2)
                }
            } compactLeading: {
                // The agent, not a dot: it is who is on the line.
                CallAgentBadge(initial: context.attributes.initial, portrait: context.attributes.portrait,
                               tone: context.state.tone, size: 22)
            } compactTrailing: {
                CompactCallStatus(state: context.state)
            } minimal: {
                if context.state.micMuted {
                    MutedGlyph()
                } else {
                    CallAgentBadge(initial: context.attributes.initial, portrait: context.attributes.portrait,
                                   tone: context.state.tone, size: 22)
                }
            }
            .keylineTint(context.state.tone.nightColor)
        }
        // No Apple Watch Smart Stack or Mac mirror: the card was not drawn for a watch face, and
        // "call in progress" on a wrist in a meeting is not a default we want.
        .supplementalActivityFamilies([])
    }
}

/// Beside the island's camera: the timer, the muted microphone when it is, or the handset until the
/// conversation starts, put down once the call is over.
public struct CompactCallStatus: View {
    let state: CallActivityAttributes.ContentState
    
    public init(state: CallActivityAttributes.ContentState) {
        self.state = state
    }
    
    public var body: some View {
        if state.micMuted {
            MutedGlyph()
        } else if let startedAt = state.startedAt {
            CallTimer(since: startedAt, alignment: .trailing)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
        } else {
            Image(systemName: state.isOver ? "phone.down.fill" : "phone.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.isOver ? .white.opacity(0.8) : VoiceBrand.turquoise)
        }
    }
}

public struct MutedGlyph: View {
    public init() { }
    
    public var body: some View {
        Image(systemName: "mic.slash.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
    }
}

#if DEBUG
extension CallActivityAttributes {
    static var preview: CallActivityAttributes {
        CallActivityAttributes(agentName: "Atlas", portrait: nil, language: .fr)
    }
}

#Preview("Lock screen", as: .content, using: CallActivityAttributes.preview) {
    CallActivityWidget()
} contentStates: {
    CallActivityAttributes.ContentState(status: "À l'écoute", tone: .open, micMuted: false, startedAt: Date().addingTimeInterval(-754))
    CallActivityAttributes.ContentState(status: "Je réfléchis…", tone: .blocked, micMuted: false, startedAt: Date().addingTimeInterval(-754))
    CallActivityAttributes.ContentState(status: "Micro coupé", tone: .dormant, micMuted: true, startedAt: Date().addingTimeInterval(-754))
    CallActivityAttributes.ContentState(status: "Liaison perdue", tone: .dormant, micMuted: false, isOver: true)
    CallActivityAttributes.ContentState(status: "Reconnexion…", tone: .dormant, micMuted: false)
}

#Preview("Dynamic Island, compact", as: .dynamicIsland(.compact), using: CallActivityAttributes.preview) {
    CallActivityWidget()
} contentStates: {
    CallActivityAttributes.ContentState(status: "À l'écoute", tone: .open, micMuted: false, startedAt: Date().addingTimeInterval(-754))
    CallActivityAttributes.ContentState(status: "Micro coupé", tone: .open, micMuted: true, startedAt: Date().addingTimeInterval(-754))
}

#Preview("Dynamic Island, expanded", as: .dynamicIsland(.expanded), using: CallActivityAttributes.preview) {
    CallActivityWidget()
} contentStates: {
    CallActivityAttributes.ContentState(status: "Réponse…", tone: .blocked, micMuted: false, startedAt: Date().addingTimeInterval(-754))
}
#endif
