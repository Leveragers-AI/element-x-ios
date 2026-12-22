import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The minimized call: a floating capsule over Element while the person reads the room.
///
/// A small live orb (the agent's picture with its aura, reacting to whoever speaks), the agent's
/// name, the status, the timer, and the microphone and hang-up buttons. A tap anywhere else
/// expands the call. Navy like the Live Activity: the same object on the lock screen, in the
/// Dynamic Island and over the app, in light and dark appearance alike.
public struct CallPillView: View {
    private let model: CallModel
    private let agentName: String
    private let agentAvatar: UIImage?
    private let startedAt: Date?
    private let onExpand: () -> Void
    private let onHangUp: () -> Void
    
    /// Height of the capsule, for an app that wants to leave room for it.
    public static let height: CGFloat = pillHeight
    
    /// - Parameters: as `CallOverlayView`; `onExpand` returns to the full-screen call.
    public init(model: CallModel, agentName: String, agentAvatar: UIImage?, startedAt: Date? = nil,
                onExpand: @escaping () -> Void, onHangUp: @escaping () -> Void) {
        self.model = model
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        self.startedAt = startedAt
        self.onExpand = onExpand
        self.onHangUp = onHangUp
    }
    
    public var body: some View {
        PillContent(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                    onExpand: onExpand, onHangUp: onHangUp)
    }
}

/// The pill placed over the whole screen: it floats at the top or the bottom edge inside the
/// safe area (clear of the Dynamic Island and the home indicator), follows the finger, and snaps
/// to the nearest edge when released. Everything outside the capsule lets touches through, so
/// Element stays usable underneath.
public struct CallPillOverlay: View {
    private let model: CallModel
    private let agentName: String
    private let agentAvatar: UIImage?
    private let startedAt: Date?
    private let portraitNamespace: Namespace.ID?
    private let onExpand: () -> Void
    private let onHangUp: () -> Void
    @State private var edge: VerticalEdge
    
    public init(model: CallModel, agentName: String, agentAvatar: UIImage?, startedAt: Date? = nil,
                initialEdge: VerticalEdge = .top, portraitNamespace: Namespace.ID? = nil,
                onExpand: @escaping () -> Void, onHangUp: @escaping () -> Void) {
        self.model = model
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        self.startedAt = startedAt
        self.portraitNamespace = portraitNamespace
        self.onExpand = onExpand
        self.onHangUp = onHangUp
        _edge = State(initialValue: initialEdge)
    }
    
    public var body: some View {
        FloatingPill(edge: $edge) {
            PillContent(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                        portraitNamespace: portraitNamespace, onExpand: onExpand, onHangUp: onHangUp)
        }
    }
}

/// Places its content at the top or bottom edge, draggable, snapping on release.
struct FloatingPill<Content: View>: View {
    @Binding var edge: VerticalEdge
    @ViewBuilder var content: () -> Content
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGSize = .zero
    
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if edge == .bottom {
                    Spacer(minLength: 0)
                }
                content()
                    .offset(x: drag.width * 0.35, y: drag.height)
                    .scaleEffect(drag == .zero ? 1 : 1.03)
                    .gesture(dragGesture(height: geometry.size.height))
                    .transition(.move(edge: edge == .top ? .top : .bottom).combined(with: .opacity))
                if edge == .top {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .sensoryFeedback(.selection, trigger: edge)
    }
    
    private func dragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                let travel = value.predictedEndTranslation.height
                let threshold = height / 3
                let newEdge: VerticalEdge
                switch edge {
                case .top: newEdge = travel > threshold ? .bottom : .top
                case .bottom: newEdge = travel < -threshold ? .top : .bottom
                }
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(duration: 0.45, bounce: 0.3)) {
                    edge = newEdge
                    drag = .zero
                }
            }
    }
}

private let pillHeight: CGFloat = 64

/// The capsule itself, over any `CallScreenModel`.
struct PillContent<Model: CallScreenModel>: View {
    let model: Model
    let agentName: String
    let agentAvatar: UIImage?
    let startedAt: Date?
    var portraitNamespace: Namespace.ID?
    let onExpand: () -> Void
    let onHangUp: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hangUpTaps = 0
    
    private var visual: CallVisualState {
        model.visual
    }
    
    private var tone: CallActivityAttributes.ContentState.Tone {
        .init(visual.orbTone)
    }
    
    private var displayName: String {
        agentName.isEmpty ? "Agent" : agentName
    }
    
    var body: some View {
        HStack(spacing: 10) {
            summary
            controls
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: pillHeight)
        .frame(maxWidth: 480)
        .background {
            LinearGradient(colors: [VoiceBrand.nightTop, VoiceBrand.nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .overlay { LiveEdge(tone: tone, level: model.speakerLevel, muted: visual.showsMuted) }
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        .environment(\.colorScheme, .dark)
        // A fixed-height capsule: text grows up to a point, VoiceOver and the expanded call
        // carry the rest.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
    }
    
    /// Orb, name and status: the part that expands the call.
    private var summary: some View {
        HStack(spacing: 10) {
            CallPortrait(mode: visual.orbMode, tone: visual.orbTone, avatar: agentAvatar,
                         level: model.speakerLevel, diameter: 40, namespace: portraitNamespace)
                .frame(width: 48, height: 48)
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .font(VoiceFont.display(15, .semibold, relativeTo: .subheadline))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let startedAt {
                        Text(startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                HStack(spacing: 6) {
                    CallOrbGlyph(tone: tone, muted: visual.showsMuted, size: 6)
                    Text(visual.status)
                        .font(.caption)
                        .foregroundStyle(visual.showsMuted ? VoiceBrand.nightAlert : .white.opacity(0.66))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
                .animation(.easeInOut(duration: 0.2), value: visual.status)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onExpand)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Appel avec \(displayName)", "Call with \(displayName)", "Llamada con \(displayName)") + ", " + visual.status)
        .accessibilityHint(tr("Agrandir l'appel", "Expand the call", "Ampliar la llamada"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: tr("Agrandir l'appel", "Expand the call", "Ampliar la llamada"), onExpand)
    }
    
    private var controls: some View {
        HStack(spacing: 8) {
            let muted = model.micMuted
            Button { model.toggleMicMuted() } label: {
                Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(muted ? VoiceBrand.nightAlert : .white)
                    .frame(width: 40, height: 40)
                    .background(VoiceBrand.nightControl, in: Circle())
                    .overlay(Circle().strokeBorder(muted ? VoiceBrand.nightAlert.opacity(0.85) : .white.opacity(0.08), lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            .disabled(!model.isConnected)
            .opacity(model.isConnected ? 1 : 0.45)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
            .accessibilityLabel(muted ? tr("Rouvrir le micro", "Unmute", "Activar micrófono") : tr("Couper le micro", "Mute", "Silenciar micrófono"))
            
            Button {
                hangUpTaps += 1
                onHangUp()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(VoiceBrand.nightAlert, in: Circle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .heavy), trigger: hangUpTaps)
            .accessibilityLabel(tr("Raccrocher", "Hang up", "Colgar"))
        }
    }
}

/// The capsule's rim: a band of light in the colour of whose turn it is, turning slowly and
/// brightening with the voice. Red while muted. Still with Reduce Motion.
private struct LiveEdge: View {
    let tone: CallActivityAttributes.ContentState.Tone
    let level: CGFloat
    let muted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    private var color: Color {
        muted ? VoiceBrand.nightAlert : tone.nightColor
    }
    
    var body: some View {
        Group {
            if reduceMotion || tone == .dormant {
                rim(angle: 0)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    rim(angle: ctx.date.timeIntervalSinceReferenceDate * 40)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    
    private func rim(angle: Double) -> some View {
        let strength = 0.30 + 0.55 * Double(min(1, max(0, level)))
        return Capsule()
            .strokeBorder(AngularGradient(colors: [color.opacity(0), color.opacity(strength), VoiceBrand.turquoise.opacity(strength * 0.6), color.opacity(0)],
                                          center: .center, angle: .degrees(angle)),
                          lineWidth: 1.5)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.15), value: strength)
    }
}
