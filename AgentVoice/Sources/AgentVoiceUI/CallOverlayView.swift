import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The call screen, full screen over Element (`NavigationRootCoordinator.setOverlayCoordinator`).
///
/// One presence (the agent's portrait, its name, the timer), one sentence saying what is happening,
/// two buttons. The live thread unfolds between them, and the portrait shrinks to leave it room. Swipe down, or the chevron, minimizes the call to the pill (`CallPillOverlay`) so the
/// person can read the room while talking.
public struct CallOverlayView: View {
    private let model: CallModel
    private let agentName: String
    private let agentAvatar: UIImage?
    private let startedAt: Date?
    private let portraitNamespace: Namespace.ID?
    private let onMinimize: () -> Void
    private let onHangUp: () -> Void
    
    /// - Parameters:
    ///   - model: the open call.
    ///   - agentName: the agent's display name, from the room's agent member.
    ///   - agentAvatar: the agent's picture, `nil` for the cloudy orb.
    ///   - startedAt: when the conversation started, for the timer; `nil` hides it.
    ///   - portraitNamespace: shared with the pill, so the portrait glides between the two.
    ///   - onMinimize: the person minimized the call (chevron or swipe down): show the pill.
    ///   - onHangUp: the person hung up; the app calls `model.endCall()`.
    public init(model: CallModel, agentName: String, agentAvatar: UIImage?, startedAt: Date? = nil,
                portraitNamespace: Namespace.ID? = nil,
                onMinimize: @escaping () -> Void, onHangUp: @escaping () -> Void) {
        self.model = model
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        self.startedAt = startedAt
        self.portraitNamespace = portraitNamespace
        self.onMinimize = onMinimize
        self.onHangUp = onHangUp
    }
    
    public var body: some View {
        CallScreen(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                   portraitNamespace: portraitNamespace, onMinimize: onMinimize, onHangUp: onHangUp)
    }
}

/// The call screen over any `CallScreenModel` (the real call, or the gallery's fake).
struct CallScreen<Model: CallScreenModel>: View {
    let model: Model
    let agentName: String
    let agentAvatar: UIImage?
    let startedAt: Date?
    var portraitNamespace: Namespace.ID?
    let onMinimize: () -> Void
    let onHangUp: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressing = false
    @State private var hangUpTaps = 0
    @State private var redialTaps = 0
    /// Vertical drag of the swipe-down-to-minimize gesture, 0 at rest.
    @State private var dragOffset: CGFloat = 0
    
    private var visual: CallVisualState {
        model.visual
    }
    
    private var displayName: String {
        agentName.isEmpty ? "Agent" : agentName
    }
    
    /// Height of the whole thread, scrolled part included: it decides the portrait's size.
    @State private var threadHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .title2) private var presenceTextHeight: CGFloat = 84
    
    private let minimumDiameter: CGFloat = 92
    private let controlsHeight: CGFloat = 116
    
    private var hasThread: Bool {
        !model.messages.isEmpty
    }
    
    /// The one sentence. An empty call with an open microphone invites to speak.
    private var phrase: String {
        !hasThread && visual.canSpeakNow
            ? tr("Je t'écoute. De quoi veux-tu parler ?", "I'm listening. What do you want to talk about?", "Te escucho. ¿De qué quieres hablar?")
            : visual.phrase
    }
    
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                CallBackdrop(tone: visual.orbTone)
                let diameter = portraitDiameter(height: geometry.size.height)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    presence(diameter: diameter)
                        // The presence carries the swipe: the thread scrolls and the buttons tap.
                        .contentShape(Rectangle())
                        .gesture(minimizeGesture)
                    Spacer(minLength: 0)
                    if hasThread {
                        liveThread
                            .frame(maxHeight: threadHeight)
                            .layoutPriority(-1)
                            .transition(.opacity)
                    }
                    callControls
                }
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.5), value: diameter)
                .overlay(alignment: .topLeading) { minimizeButton }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            // No clip: the backdrop runs under the status bar and the home indicator, a clip
            // to this frame would cut it at the safe area.
            .scaleEffect(1 - dragProgress * 0.08, anchor: .top)
            .offset(y: dragOffset)
        }
        .sheet(item: previewBinding) { item in
            QuickLookPreview(url: item.url).ignoresSafeArea()
        }
        .alert(tr("Téléchargement impossible", "Download failed", "Descarga imposible"), isPresented: downloadErrorBinding) {
            Button("OK", role: .cancel) { model.downloadError = nil }
        } message: {
            Text(model.downloadError ?? "")
        }
        .accessibilityAction(.escape) { onMinimize() }
    }
    
    // MARK: - Presence
    
    /// Who I am talking to and what is happening, read in one glance.
    private func presence(diameter: CGFloat) -> some View {
        VStack(spacing: 8) {
            orb(diameter: diameter)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(displayName)
                    .font(VoiceFont.display(24, .semibold, relativeTo: .title2))
                    .foregroundStyle(VoiceBrand.ink)
                    .lineLimit(1)
                if let startedAt, model.isConnected {
                    Text(startedAt, style: .timer)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(VoiceBrand.inkSecondary)
                        .accessibilityLabel(tr("Durée de l'appel", "Call duration", "Duración de la llamada"))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // One text replaces the other, each centred: a content transition would slide the longer
            // one sideways.
            ZStack {
                Text(phrase)
                    .font(.body)
                    .foregroundStyle(VoiceBrand.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .id(phrase)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.25), value: phrase)
            // Its own animation is for the words only, not for its place under the name.
            .geometryGroup()
            .accessibilityAddTraits(.updatesFrequently)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
        // Moves as one block: the timer and the sentence change on their own clocks and would
        // otherwise jump ahead of the portrait.
        .geometryGroup()
    }
    
    /// As large as the thread allows: the portrait gives way as the conversation grows.
    private func portraitDiameter(height: CGFloat) -> CGFloat {
        let largest = min(AgentOrb.coreDiameter, height * 0.25)
        guard hasThread else { return largest }
        let room = height - threadHeight - presenceTextHeight - controlsHeight
        return max(minimumDiameter, min(largest, room / 1.3))
    }
    
    private func orb(diameter: CGFloat) -> some View {
        CallPortrait(mode: visual.orbMode, tone: visual.orbTone, avatar: agentAvatar,
                     level: model.speakerLevel, diameter: diameter, namespace: portraitNamespace)
            .scaleEffect(pressing ? 0.94 : 1)
            .animation(.spring(duration: 0.2), value: pressing)
            // Only the visible sphere: the halo around it must not mute.
            .contentShape(Circle())
            .modifier(OrbGestures(model: model, pressing: $pressing))
            .allowsHitTesting(model.isConnected)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(model.pushToTalk
                ? tr("Maintenez pour parler", "Hold to talk", "Mantén pulsado para hablar")
                : tr("Touchez pour couper ou rouvrir le micro", "Tap to mute or unmute the mic", "Toca para silenciar o activar el micrófono"))
            .padding(diameter * 0.15)
    }
    
    private var minimizeButton: some View {
        Button(action: onMinimize) {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(VoiceBrand.ink)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Réduire l'appel", "Minimize the call", "Minimizar la llamada"))
        .accessibilityHint(tr("La conversation continue pendant que vous lisez le salon", "The conversation goes on while you read the room", "La conversación sigue mientras lees la sala"))
    }
    
    // MARK: - Live thread
    
    private var liveThread: some View {
        ChatThread(messages: model.messages,
                   downloadingFilePath: model.downloadingFilePath,
                   onOpenFile: { model.openAttachment($0) },
                   onHeightChange: { threadHeight = $0 })
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                         .init(color: .black, location: 0.10),
                                         .init(color: .black, location: 0.94),
                                         .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
    }
    
    // MARK: - Call buttons
    
    /// Two round, labelled buttons, far enough apart not to be mistaken. Red only ever means
    /// hanging up; once the call is over, they close it and offer what can help, if anything can.
    private var callControls: some View {
        HStack(spacing: 72) {
            if visual.isOver {
                closeButton
                if visual.canRedial {
                    redialButton
                } else if visual.needsMicPermission {
                    settingsButton
                }
            } else {
                if visual.canRestartMic {
                    restartMicButton
                } else {
                    muteButton
                }
                hangUpButton
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .animation(.easeInOut(duration: 0.25), value: visual.isOver)
        .animation(.easeInOut(duration: 0.25), value: visual.canRestartMic)
    }
    
    private var muteButton: some View {
        let muted = visual.showsMuted
        return CallControl(symbol: muted ? "mic.slash.fill" : "mic.fill",
                           title: tr("Micro", "Mic", "Micro"),
                           label: muted ? tr("Rouvrir le micro", "Unmute", "Activar micrófono") : tr("Couper le micro", "Mute", "Silenciar micrófono"),
                           style: muted ? .selected : .plain) { model.toggleMicMuted() }
            .disabled(!model.isConnected)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
    }
    
    private var restartMicButton: some View {
        CallControl(symbol: "arrow.clockwise", title: tr("Réessayer", "Try again", "Reintentar"),
                    label: tr("Relancer le micro", "Restart the mic", "Reiniciar el micrófono"),
                    style: .prominent) { model.startListening() }
    }
    
    private var hangUpButton: some View {
        CallControl(symbol: "phone.down.fill", title: tr("Raccrocher", "Hang up", "Colgar"), style: .destructive) {
            hangUpTaps += 1
            onHangUp()
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: hangUpTaps)
    }
    
    private var closeButton: some View {
        CallControl(symbol: "xmark", title: tr("Fermer", "Close", "Cerrar"), style: .plain, action: onHangUp)
    }
    
    private var redialButton: some View {
        CallControl(symbol: "phone.fill", title: tr("Rappeler", "Call again", "Volver a llamar"), style: .prominent) {
            redialTaps += 1
            model.redial()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: redialTaps)
    }
    
    private var settingsButton: some View {
        CallControl(symbol: "gearshape.fill", title: tr("Réglages", "Settings", "Ajustes"),
                    label: tr("Ouvrir Réglages", "Open Settings", "Abrir Ajustes"),
                    style: .prominent, action: openAppSettings)
    }
    
    // MARK: - Swipe down to minimize
    
    private var dragProgress: CGFloat {
        min(1, max(0, dragOffset / 600))
    }
    
    private var minimizeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                // Rubber band below 0: the screen does not go up.
                let y = value.translation.height
                dragOffset = y > 0 ? y : -sqrt(-y) * 2
            }
            .onEnded { value in
                let predicted = value.predictedEndTranslation.height
                if value.translation.height > 140 || predicted > 420 {
                    // No reset: the screen leaves from where the finger let it go, and the next
                    // expansion makes a new one.
                    onMinimize()
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.25)) {
                        dragOffset = 0
                    }
                }
            }
    }
    
    // MARK: - Bindings
    
    private var previewBinding: Binding<PreviewItem?> {
        Binding(get: { model.previewURL.map { PreviewItem(url: $0) } },
                set: {
                    if $0 == nil {
                        model.previewURL = nil
                    }
                })
    }
    
    private var downloadErrorBinding: Binding<Bool> {
        Binding(get: { model.downloadError != nil },
                set: {
                    if !$0 {
                        model.downloadError = nil
                    }
                })
    }
}

/// A round call button with its name under it.
private struct CallControl: View {
    enum Style { case plain, selected, prominent, destructive }
    
    let symbol: String
    let title: String
    /// What VoiceOver says when the title alone does not tell the action.
    var label: String?
    let style: Style
    let action: () -> Void
    
    @Environment(\.isEnabled) private var isEnabled
    
    private var glyph: Color {
        switch style {
        case .plain: return VoiceBrand.ink
        case .selected: return VoiceBrand.canvas
        case .prominent, .destructive: return .white
        }
    }
    
    private var fill: AnyShapeStyle {
        switch style {
        case .plain: return AnyShapeStyle(.regularMaterial)
        case .selected: return AnyShapeStyle(VoiceBrand.ink)
        case .prominent: return AnyShapeStyle(VoiceBrand.orbOpenDeep)
        case .destructive: return AnyShapeStyle(VoiceBrand.danger)
        }
    }
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 25, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(glyph)
                    .frame(width: 68, height: 68)
                    .background(fill, in: Circle())
                    .overlay(Circle().strokeBorder(style == .plain ? VoiceBrand.border : .clear, lineWidth: 1))
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(VoiceBrand.inkSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CallControlButtonStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.easeInOut(duration: 0.2), value: style)
        .accessibilityLabel(label ?? title)
    }
}

private struct CallControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Tap the orb to mute or unmute (or to restart a microphone that did not start); hold it to talk
/// in push-to-talk. A tap, not a zero-distance drag, so the swipe down still starts on the orb.
private struct OrbGestures<Model: CallScreenModel>: ViewModifier {
    let model: Model
    @Binding var pressing: Bool
    
    func body(content: Content) -> some View {
        if model.pushToTalk {
            content.gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !model.introWaiting, !model.micMuted, !pressing else { return }
                    pressing = true
                    model.pttBegin()
                }
                .onEnded { _ in
                    guard pressing else { return }
                    pressing = false
                    model.pttEnd()
                })
        } else {
            content
                .onTapGesture { tap() }
                .accessibilityAction { tap() }
        }
    }
    
    private func tap() {
        guard !model.introWaiting else { return }
        if !model.listening {
            // The engine did not start (permission, busy microphone): try again.
            model.startListening()
        } else {
            model.toggleMicMuted()
        }
    }
}

/// The screen's background: the app's canvas, lit from behind the orb by the colour of whose turn
/// it is. The light moves slowly; still with Reduce Motion.
struct CallBackdrop: View {
    let tone: AgentOrb.Tone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    private var glow: Color {
        switch tone {
        case .open: return VoiceBrand.orbOpen
        case .blocked: return VoiceBrand.orbAgent
        case .dormant: return VoiceBrand.orbDormant
        }
    }
    
    var body: some View {
        ZStack {
            VoiceBrand.canvas
            if reduceMotion {
                lights(0)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    lights(ctx.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: tone)
        .accessibilityHidden(true)
    }
    
    private func lights(_ t: TimeInterval) -> some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            ZStack {
                Circle()
                    .fill(glow.opacity(tone == .dormant ? 0.10 : 0.20))
                    .frame(width: w * 1.1, height: w * 1.1)
                    .blur(radius: 90)
                    .offset(x: CGFloat(sin(t * 0.21)) * w * 0.12, y: -geometry.size.height * 0.18 + CGFloat(cos(t * 0.17)) * 24)
                Circle()
                    .fill((tone == .blocked ? glow : VoiceBrand.turquoise).opacity(tone == .dormant ? 0.05 : 0.10))
                    .frame(width: w * 0.8, height: w * 0.8)
                    .blur(radius: 80)
                    .offset(x: -w * 0.35 + CGFloat(cos(t * 0.13)) * 30, y: geometry.size.height * 0.30)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}
