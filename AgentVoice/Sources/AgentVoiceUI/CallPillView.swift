import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The minimized call: a floating capsule over Element while the person reads the room.
///
/// A small live orb (the agent's picture with its aura, reacting to whoever speaks), the agent's
/// name, the status, the timer, and the microphone and hang-up buttons. A tap anywhere else
/// expands the call. Glass like the room's bars, in light and dark appearance.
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
    private let composerTop: CGFloat?
    @State private var edge: VerticalEdge
    
    /// - Parameters: as `CallPillView`; `composerTop`, in global coordinates, is the top of what the pill must not cover at the
    ///   bottom of the screen.
    public init(model: CallModel, agentName: String, agentAvatar: UIImage?, startedAt: Date? = nil,
                initialEdge: VerticalEdge = .top, composerTop: CGFloat? = nil, portraitNamespace: Namespace.ID? = nil,
                onExpand: @escaping () -> Void, onHangUp: @escaping () -> Void) {
        self.model = model
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        self.startedAt = startedAt
        self.portraitNamespace = portraitNamespace
        self.onExpand = onExpand
        self.onHangUp = onHangUp
        self.composerTop = composerTop
        _edge = State(initialValue: initialEdge)
    }
    
    public var body: some View {
        FloatingPill(edge: $edge, composerTop: composerTop, onExpand: onExpand) {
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

/// Clear of the room's bars: its title and back button above, its composer below.
enum PillClearance {
    static let top: CGFloat = 60
    
    /// Room for a composer of one line, or for more when it grows, as long as the pill still fits below the title.
    static func bottom(composerTop: CGFloat?, container: CGRect) -> CGFloat {
        let usual: CGFloat = 68
        guard let composerTop else { return usual }
        let highest = max(usual, container.height - top - pillHeight)
        return min(max(usual, container.maxY - composerTop + 8), highest)
    }
}

/// Places its content at the top or bottom edge, draggable.
struct FloatingPill<Content: View>: View {
    @Binding var edge: VerticalEdge
    var composerTop: CGFloat?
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
            .padding(.top, PillClearance.top)
            .padding(.bottom, PillClearance.bottom(composerTop: composerTop, container: geometry.frame(in: .global)))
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

/// Quiet round controls, a step above the glass.
private let pillControl = Color(uiColor: UIColor { UIColor(white: 1, alpha: $0.userInterfaceStyle == .dark ? 0.12 : 0.75) })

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
    
    private var displayName: String {
        agentName.isEmpty ? "Agent" : agentName
    }
    
    var body: some View {
        HStack(spacing: 10) {
            summary
            VoiceBars(tone: visual.orbTone, level: model.speakerLevel)
            controls
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(height: pillHeight)
        .overlay(alignment: grabberEdge == .bottom ? .bottom : .top) { grabber }
        .frame(maxWidth: 480)
        // Not clipped: the portrait arrives from the call screen, over the capsule's edge.
        .background { PillGlass() }
        // A fixed-height capsule: text grows up to a point, VoiceOver and the expanded call
        // carry the rest.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
    }
    
    /// VoiceOver expands the call from the summary.
    private var grabber: some View {
        Capsule()
            .fill(VoiceBrand.ink.opacity(0.2))
            .frame(width: 32, height: 4)
            .padding(.vertical, 5)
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
                        .foregroundStyle(VoiceBrand.ink)
                        .lineLimit(1)
                    if let startedAt, model.isConnected {
                        Text(startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(VoiceBrand.inkSecondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Text(visual.status)
                    .font(.caption)
                    .foregroundStyle(VoiceBrand.inkSecondary)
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
                               glyph: VoiceBrand.canvas, fill: VoiceBrand.ink) { model.redial() }
                } else if visual.needsMicPermission {
                    PillButton(symbol: "gearshape.fill", label: tr("Ouvrir Réglages", "Open Settings", "Abrir Ajustes"),
                               glyph: VoiceBrand.canvas, fill: VoiceBrand.ink, action: openAppSettings)
                }
                PillButton(symbol: "xmark", label: tr("Fermer", "Close", "Cerrar"), action: onHangUp)
            } else {
                if visual.canRestartMic {
                    PillButton(symbol: "arrow.clockwise", label: tr("Relancer le micro", "Restart the mic", "Reiniciar el micrófono"),
                               glyph: VoiceBrand.canvas, fill: VoiceBrand.ink) { model.startListening() }
                } else {
                    muteButton
                }
                PillButton(symbol: "phone.down.fill", label: tr("Raccrocher", "Hang up", "Colgar"), glyph: .white, fill: VoiceBrand.danger) {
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
                          glyph: muted ? VoiceBrand.canvas : VoiceBrand.ink,
                          fill: muted ? VoiceBrand.ink : pillControl) { model.toggleMicMuted() }
            .disabled(!visual.canToggleMic)
            .opacity(visual.canToggleMic ? 1 : 0.45)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
    }
}

private struct PillButton: View {
    let symbol: String
    let label: String
    var glyph = VoiceBrand.ink
    var fill = pillControl
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(glyph)
                .frame(width: 44, height: 44)
                .background(fill, in: Circle())
                .overlay { Circle().strokeBorder(VoiceBrand.ink.opacity(0.08), lineWidth: 0.5) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The capsule's material, tinted with the canvas so its text stays readable over any message.
private struct PillGlass: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear
                .glassEffect(.regular.tint(VoiceBrand.canvas.opacity(0.55)), in: .capsule)
                .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
        } else {
            Capsule()
                .fill(.regularMaterial)
                .overlay { Capsule().strokeBorder(VoiceBrand.border, lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
        }
    }
}

/// The voice being heard, in the colour of whose turn it is. Dots in silence; still with Reduce Motion.
private struct VoiceBars: View {
    let tone: AgentOrb.Tone
    let level: CGFloat
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    private static let weights: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]
    private static let maxHeight: CGFloat = 22
    
    private var color: Color {
        AgentOrb(mode: .listening, tone: tone).palette.mid
    }
    
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || tone == .dormant)) { ctx in
            bars(at: reduceMotion || tone == .dormant ? nil : ctx.date.timeIntervalSinceReferenceDate)
        }
        .frame(height: Self.maxHeight)
        .accessibilityHidden(true)
    }
    
    private func bars(at time: TimeInterval?) -> some View {
        HStack(spacing: 3) {
            ForEach(Self.weights.indices, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: height(of: index, at: time))
            }
        }
    }
    
    private func height(of index: Int, at time: TimeInterval?) -> CGFloat {
        let voice = tone == .dormant ? 0 : min(1, max(0, level))
        // Each bar at its own pace, so that they never move as one.
        let sway = time.map { 0.7 + 0.3 * CGFloat(sin($0 * (5 + Double(index) * 1.3) + Double(index))) } ?? 1
        return 3 + (Self.maxHeight - 3) * Self.weights[index] * voice * sway
    }
}
