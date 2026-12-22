import SwiftUI
import UIKit
import WidgetKit

/// The call card on the lock screen, shared with the app so the debug gallery renders this very
/// card and not a copy.
///
/// It derives nothing: everything comes from `ContentState`, computed by `CallVisualState`.
///
/// SF Pro, not Sora: the app registers Sora, the extension does not, and `Font.custom` would
/// silently fall back anyway. The character comes from weights and tracking.
///
/// No background is painted here: the navy comes from `activityBackgroundTint` in
/// `CallActivityWidget`. A card painting its own background shows as an
/// empty navy band on device.
public struct CallActivityCard: View {
    public let attributes: CallActivityAttributes
    public let state: CallActivityAttributes.ContentState
    
    public init(attributes: CallActivityAttributes, state: CallActivityAttributes.ContentState) {
        self.attributes = attributes
        self.state = state
    }
    
    public var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CallAgentBadge(initial: attributes.initial, portrait: attributes.portrait,
                               tone: state.tone, size: 44)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text(attributes.agentName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    // State and duration on one line: they answer the same question.
                    HStack(spacing: 7) {
                        // The dot says the muted microphone, the ring does not.
                        CallOrbGlyph(tone: state.tone, muted: state.micMuted)
                        Text(state.status)
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                        if let startedAt = state.startedAt {
                            Text("·").foregroundStyle(.white.opacity(0.34))
                            CallTimer(since: startedAt)
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                    .font(.system(size: 13.5))
                }
                
                Spacer(minLength: 6)
                
                // iOS puts no app header on a Live Activity: without the logo the card belongs to
                // no one. Fixed width: an image with only a height takes all the row's width.
                Image("LeveragersLogo", bundle: .module)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 62, height: 12)
                    .opacity(0.85)
                    .accessibilityLabel("Leveragers")
            }
            
            CallActivityControls(micMuted: state.micMuted, language: attributes.language)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
    }
}

// MARK: - The avatar and its ring

/// The state is a glowing ring around the agent, the orb of the app at lock-screen scale: indigo
/// when the floor is mine, amber when it is the agent's, grey when there is no conversation.
public struct CallAgentBadge: View {
    public let initial: String
    /// The JPEG carried in the attributes. `nil` or unreadable: the initial.
    public var portrait: Data?
    public var tone: CallActivityAttributes.ContentState.Tone
    public var size: CGFloat
    
    public init(initial: String, portrait: Data? = nil,
                tone: CallActivityAttributes.ContentState.Tone = .open, size: CGFloat = 44) {
        self.initial = initial
        self.portrait = portrait
        self.tone = tone
        self.size = size
    }
    
    private var image: UIImage? {
        portrait.flatMap(UIImage.init(data:))
    }
    
    public var body: some View {
        ZStack {
            Circle()
                .fill(VoiceBrand.nightBadgeCore)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Text(initial)
                    .font(.system(size: size * 0.40, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // Over the portrait as over the initial: the ring carries the state. The tinted shadow
        // reads as light rather than as an outline.
        .overlay { Circle().strokeBorder(tone.nightColor, lineWidth: size * 0.05) }
        .shadow(color: tone.nightColor.opacity(0.38), radius: size * 0.15)
        .accessibilityHidden(true)
    }
}

/// The orb reduced to a glyph: a small lit sphere (13 pt in the Dynamic Island) or a glowing dot
/// (7 pt in the card's status line).
public struct CallOrbGlyph: View {
    public let tone: CallActivityAttributes.ContentState.Tone
    /// Muted microphone: the glyph says it, the avatar's ring never does.
    public var muted: Bool
    public var size: CGFloat
    
    public init(tone: CallActivityAttributes.ContentState.Tone, muted: Bool = false, size: CGFloat = 7) {
        self.tone = tone
        self.muted = muted
        self.size = size
    }
    
    private var hue: Color {
        muted ? VoiceBrand.nightAlert : tone.nightColor
    }
    
    public var body: some View {
        Circle()
            .fill(RadialGradient(colors: [hue, hue.opacity(0.68)],
                                 center: UnitPoint(x: 0.34, y: 0.28),
                                 startRadius: 0, endRadius: size * 0.78))
            // A plain disc, not a blur: blur is not guaranteed in a WidgetKit extension.
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(.white.opacity(0.34))
                    .frame(width: size * 0.30, height: size * 0.30)
                    .offset(x: size * 0.18, y: size * 0.15)
            }
            .frame(width: size, height: size)
            .shadow(color: hue.opacity(0.6), radius: size * 0.34)
            .accessibilityHidden(true)
    }
}

/// The call timer, animated by the system from `since`.
///
/// Its width is imposed from outside, and that is the only thing that matters here: a system timer
/// reports the width of its worst case, which pushed everything else out of the card on device
/// (empty card on the lock screen, full-width compact island). 52 points hold "12:36" and
/// "1:12:36" in monospaced digits; a Live Activity lives at most eight hours.
public struct CallTimer: View {
    public let since: Date
    
    public init(since: Date) {
        self.since = since
    }
    
    public var body: some View {
        Text(since, style: .timer)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: 52, alignment: .leading)
    }
}

// MARK: - The two controls

/// Microphone and hang up, as App Intent buttons. Two equal halves: the red fill and the handset
/// make the hierarchy, not the width.
public struct CallActivityControls: View {
    public let micMuted: Bool
    public var language: CallActivityLanguage
    
    public init(micMuted: Bool, language: CallActivityLanguage = .fr) {
        self.micMuted = micMuted
        self.language = language
    }
    
    public var body: some View {
        HStack(spacing: 10) {
            Button(intent: ToggleMicIntent()) {
                // Muted: red ink and outline, never the red fill, which stays with the only
                // irreversible gesture. Two twin red pills would look alike on a screen tapped
                // without looking.
                pill(micMuted ? "mic.slash.fill" : "mic.fill", tr("Micro", "Mic", "Micro", in: language))
                    .foregroundStyle(micMuted ? VoiceBrand.nightAlert : .white)
                    .background(VoiceBrand.nightControl, in: shape)
                    .overlay {
                        shape.strokeBorder(micMuted ? VoiceBrand.nightAlert.opacity(0.85) : .clear, lineWidth: 1.2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(micMuted
                ? tr("Rouvrir le micro", "Unmute", "Activar micrófono", in: language)
                : tr("Couper le micro", "Mute", "Silenciar micrófono", in: language))
            
            Button(intent: EndCallIntent()) {
                pill("phone.down.fill", tr("Raccrocher", "Hang up", "Colgar", in: language))
                    .foregroundStyle(.white)
                    .background(VoiceBrand.nightAlert, in: shape)
            }
            .buttonStyle(.plain)
        }
    }
    
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }
    
    private func pill(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
            Text(title)
        }
        .font(.system(size: 15, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(maxWidth: .infinity, minHeight: 42)
    }
}

// MARK: - Tone to colour

public extension CallActivityAttributes.ContentState.Tone {
    /// The tone's colour on the dark surfaces (card, Dynamic Island, pill).
    var nightColor: Color {
        switch self {
        case .open: return VoiceBrand.nightMine
        case .blocked: return VoiceBrand.nightAgent
        case .dormant: return VoiceBrand.nightDormant
        }
    }
}
