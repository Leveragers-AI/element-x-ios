import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The minimized call: a floating capsule over Element while the person reads the room.
///
/// A small live orb (the agent's picture with its aura, reacting to whoever speaks), the agent's
/// name, the status, the timer, and the microphone and hang-up buttons. A tap anywhere else
/// expands the call. Navy like the Live Activity: the same object on the lock screen, in the
/// Dynamic Island and over the app, in light and dark appearance alike.
///
/// Its grabber, on the side of the screen's middle, is pulled to expand the call.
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
/// safe area (clear of the Dynamic Island and the home indicator) and follows the finger: a short
/// pull expands the call, a long one carries the capsule to the other edge. Everything outside the capsule lets touches through, so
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
        FloatingPill(edge: $edge, onExpand: onExpand) {
            PillContent(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                        grabberEdge: edge == .top ? .bottom : .top,
                        portraitNamespace: portraitNamespace, onExpand: onExpand, onHangUp: onHangUp)
        }
    }
}

/// What letting go of the pill does, from how far it was pulled.
enum PillRelease: Equatable {
    case stay
    case expand
    case move(to: VerticalEdge)
    
    init(edge: VerticalEdge, travel: CGFloat, height: CGFloat) {
        let pull = edge == .top ? travel : -travel
        if pull > height / 3 {
            self = .move(to: edge == .top ? .bottom : .top)
        } else {
            self = pull > 36 ? .expand : .stay
        }
    }
}

/// Places its content at the top or bottom edge, draggable.
struct FloatingPill<Content: View>: View {
    @Binding var edge: VerticalEdge
    var onExpand: () -> Void = { }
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
            // Clear of the room's bars: its title and back button above, its composer below.
            .padding(.top, 52)
            .padding(.bottom, 68)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .sensoryFeedback(.selection, trigger: edge)
    }
    
    private func dragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                let release = PillRelease(edge: edge, travel: value.translation.height, height: height)
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(duration: 0.45, bounce: 0.3)) {
                    if case .move(let newEdge) = release {
                        edge = newEdge
                    }
                    drag = .zero
                }
                if release == .expand {
                    onExpand()
                }
            }
    }
}

private let pillHeight: CGFloat = 72

/// The capsule itself, over any `CallScreenModel`.
struct PillContent<Model: CallScreenModel>: View {
    let model: Model
    let agentName: String
    let agentAvatar: UIImage?
    let startedAt: Date?
    var grabberEdge = VerticalEdge.bottom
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
        .padding(grabberEdge == .bottom ? .bottom : .top, 8)
        .frame(height: pillHeight)
        .overlay(alignment: grabberEdge == .bottom ? .bottom : .top) { grabber }
        .frame(maxWidth: 480)
        // Not clipped: the portrait arrives from the call screen, over the capsule's edge.
        .background {
            Capsule()
                .fill(LinearGradient(colors: [VoiceBrand.nightTop, VoiceBrand.nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { LiveEdge(tone: tone, level: model.speakerLevel) }
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        }
        .environment(\.colorScheme, .dark)
        // A fixed-height capsule: text grows up to a point, VoiceOver and the expanded call
        // carry the rest.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
    }
    
    /// VoiceOver expands the call from the summary.
    private var grabber: some View {
        Capsule()
            .fill(.white.opacity(0.35))
            .frame(width: 36, height: 4)
            .padding(.vertical, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                    if let startedAt, model.isConnected {
                        Text(startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Text(visual.status)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .contentTransition(.opacity)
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
    
    /// As on the call screen: what can help, then hanging up, or closing once the call is over.
    private var controls: some View {
        HStack(spacing: 8) {
            if visual.isOver {
                if visual.canRedial {
                    PillButton(symbol: "phone.fill", label: tr("Rappeler", "Call again", "Volver a llamar"),
                               glyph: VoiceBrand.nightBottom, fill: .white) { model.redial() }
                } else if visual.needsMicPermission {
                    PillButton(symbol: "gearshape.fill", label: tr("Ouvrir Réglages", "Open Settings", "Abrir Ajustes"),
                               glyph: VoiceBrand.nightBottom, fill: .white, action: openAppSettings)
                }
                PillButton(symbol: "xmark", label: tr("Fermer", "Close", "Cerrar"), action: onHangUp)
            } else {
                if visual.canRestartMic {
                    PillButton(symbol: "arrow.clockwise", label: tr("Relancer le micro", "Restart the mic", "Reiniciar el micrófono"),
                               glyph: VoiceBrand.nightBottom, fill: .white) { model.startListening() }
                } else {
                    muteButton
                }
                PillButton(symbol: "phone.down.fill", label: tr("Raccrocher", "Hang up", "Colgar"), fill: VoiceBrand.nightAlert) {
                    hangUpTaps += 1
                    onHangUp()
                }
                .sensoryFeedback(.impact(weight: .heavy), trigger: hangUpTaps)
            }
        }
    }
    
    private var muteButton: some View {
        let muted = visual.showsMuted
        return PillButton(symbol: muted ? "mic.slash.fill" : "mic.fill",
                          label: muted ? tr("Rouvrir le micro", "Unmute", "Activar micrófono") : tr("Couper le micro", "Mute", "Silenciar micrófono"),
                          glyph: muted ? VoiceBrand.nightBottom : .white,
                          fill: muted ? .white : VoiceBrand.nightControl) { model.toggleMicMuted() }
            .disabled(!visual.canToggleMic)
            .opacity(visual.canToggleMic ? 1 : 0.45)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
    }
}

private struct PillButton: View {
    let symbol: String
    let label: String
    var glyph = Color.white
    var fill = VoiceBrand.nightControl
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(glyph)
                .frame(width: 40, height: 40)
                .background(fill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The capsule's rim: a band of light in the colour of whose turn it is, turning slowly and
/// brightening with the voice. Still with Reduce Motion.
private struct LiveEdge: View {
    let tone: CallActivityAttributes.ContentState.Tone
    let level: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    private var color: Color {
        tone.nightColor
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
            .strokeBorder(AngularGradient(colors: [color.opacity(0), color.opacity(strength), color.opacity(strength * 0.6), color.opacity(0)],
                                          center: .center, angle: .degrees(angle)),
                          lineWidth: 1.5)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.15), value: strength)
    }
}
