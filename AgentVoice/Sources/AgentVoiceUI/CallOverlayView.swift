import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The call screen, full screen over Element (`NavigationRootCoordinator.setOverlayCoordinator`).
///
/// One presence (the agent's portrait, its name, the timer), one sentence saying what is happening,
/// two buttons. The live thread unfolds between them: the portrait shrinks to leave it room, then
/// moves up into a capsule like the room's header (`CallPresence`). Swipe down, or the chevron,
/// minimizes the call to the pill (`CallPillOverlay`) so the person can read the room while talking.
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
                let layout = presenceLayout(height: geometry.size.height)
                CallBackdrop(tone: visual.orbTone, isLit: !layout.isHeader)
                VStack(spacing: 0) {
                    if !layout.isHeader {
                        Spacer(minLength: 0)
                    }
                    presence(layout)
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
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.5), value: layout)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                // Where the room has its back button.
                .overlay(alignment: .topLeading) { minimizeButton.padding(.leading, 16) }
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
    
    /// Who I am talking to and what is happening, read in one glance. Centred in both layouts: the
    /// portrait only moves up.
    private func presence(_ layout: CallPresence) -> some View {
        VStack(spacing: layout.isHeader ? 6 : 8) {
            identity(layout)
            phraseText(isHeader: layout.isHeader)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, layout.isHeader ? 0 : 8)
        .padding(.bottom, layout.isHeader ? 4 : 12)
        // Moves as one block: the timer and the sentence change on their own clocks and would
        // otherwise jump ahead of the portrait.
        .geometryGroup()
    }
    
    /// The portrait and the name. In the header, the same capsule as the room's (`RoomHeaderView`).
    private func identity(_ layout: CallPresence) -> some View {
        // One layout turning into the other, not two views: the portrait glides.
        let stack = layout.isHeader ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 8))
        return stack {
            orb(diameter: layout.diameter, touchMargin: layout.isHeader ? 6 : 0)
                // Room for the halo; in the header it may spill over.
                .padding(layout.isHeader ? 0 : layout.diameter * 0.15)
            nameAndTimer(isHeader: layout.isHeader)
                // The name fades out and comes back in its new place: gliding, it would cross the portrait.
                .id(layout.isHeader)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(reduceMotion ? 0 : 0.25)),
                                        removal: .opacity.animation(.easeOut(duration: 0.1))))
        }
        .padding(.trailing, layout.isHeader ? 14 : 0)
        .background {
            if layout.isHeader {
                CallGlass().transition(.opacity)
            }
        }
        // Clear of the minimize button, whose line it shares.
        .padding(.horizontal, layout.isHeader ? 44 : 0)
    }
    
    private func nameAndTimer(isHeader: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: isHeader ? 6 : 8) {
            Text(displayName)
                .font(isHeader ? VoiceFont.display(16, .semibold, relativeTo: .headline) : VoiceFont.display(24, .semibold, relativeTo: .title2))
                .foregroundStyle(VoiceBrand.ink)
                .lineLimit(1)
            if let startedAt, model.isConnected {
                Text(startedAt, style: .timer)
                    .font((isHeader ? Font.footnote : .subheadline).monospacedDigit())
                    .foregroundStyle(VoiceBrand.inkSecondary)
                    // A long name is cut, never the timer.
                    .fixedSize()
                    .accessibilityLabel(tr("Durée de l'appel", "Call duration", "Duración de la llamada"))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
    
    private func phraseText(isHeader: Bool) -> some View {
        // One text replaces the other, each in its place: a content transition would slide the
        // longer one sideways.
        ZStack {
            Text(phrase)
                .font(isHeader ? .footnote : .body)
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
    
    private func presenceLayout(height: CGFloat) -> CallPresence {
        CallPresence(height: height, threadHeight: hasThread ? threadHeight : nil,
                     reservedHeight: presenceTextHeight + controlsHeight)
    }
    
    /// - Parameter touchMargin: widens the area that takes the tap, and the view, around a small portrait.
    private func orb(diameter: CGFloat, touchMargin: CGFloat) -> some View {
        CallPortrait(mode: visual.orbMode, tone: visual.orbTone, avatar: agentAvatar,
                     level: model.speakerLevel, diameter: diameter, namespace: portraitNamespace)
            .scaleEffect(pressing ? 0.94 : 1)
            .animation(.spring(duration: 0.2), value: pressing)
            .padding(touchMargin)
            // Only the visible sphere: the halo around it must not mute.
            .contentShape(Circle())
            .modifier(OrbGestures(model: model, pressing: $pressing))
            .allowsHitTesting(model.isConnected)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(model.pushToTalk
                ? tr("Maintenez pour parler", "Hold to talk", "Mantén pulsado para hablar")
                : tr("Touchez pour couper ou rouvrir le micro", "Tap to mute or unmute the mic", "Toca para silenciar o activar el micrófono"))
    }
    
    private var minimizeButton: some View {
        Button(action: onMinimize) {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(VoiceBrand.ink)
                .frame(width: 44, height: 44)
                .background { CallGlass() }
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
            // Fades of a fixed height: a share of a tall thread would dim whole messages.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
                }
            }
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
        // Their height is fixed: larger titles would be cut, and push the buttons off a small screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.easeInOut(duration: 0.25), value: visual.isOver)
        .animation(.easeInOut(duration: 0.25), value: visual.canRestartMic)
    }
    
    private var muteButton: some View {
        let muted = visual.showsMuted
        return CallControl(symbol: muted ? "mic.slash.fill" : "mic.fill",
                           title: tr("Micro", "Mic", "Micro"),
                           label: muted ? tr("Rouvrir le micro", "Unmute", "Activar micrófono") : tr("Couper le micro", "Mute", "Silenciar micrófono"),
                           style: muted ? .filled : .plain) { model.toggleMicMuted() }
            .disabled(!visual.canToggleMic)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
    }
    
    private var restartMicButton: some View {
        CallControl(symbol: "arrow.clockwise", title: tr("Réessayer", "Try again", "Reintentar"),
                    label: tr("Relancer le micro", "Restart the mic", "Reiniciar el micrófono"),
                    style: .filled) { model.startListening() }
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
        CallControl(symbol: "phone.fill", title: tr("Rappeler", "Call again", "Volver a llamar"), style: .filled) {
            redialTaps += 1
            model.redial()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: redialTaps)
    }
    
    private var settingsButton: some View {
        CallControl(symbol: "gearshape.fill", title: tr("Réglages", "Settings", "Ajustes"),
                    label: tr("Ouvrir Réglages", "Open Settings", "Abrir Ajustes"),
                    style: .filled, action: openAppSettings)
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

/// Where the agent stands on the call screen: in the middle while there is room, in a header once the
/// conversation needs the space. The words matter more than the face when both do not fit.
struct CallPresence: Equatable {
    let diameter: CGFloat
    let isHeader: Bool
    
    /// Under this size a centred portrait costs the thread more than it gives.
    private static let smallestCentredDiameter: CGFloat = 132
    /// The room's picture in its header.
    private static let headerDiameter: CGFloat = 32
    
    /// - Parameters:
    ///   - height: the screen's usable height.
    ///   - threadHeight: the whole thread, scrolled part included; `nil` before the first words.
    ///   - reservedHeight: the name, the sentence and the call buttons.
    init(height: CGFloat, threadHeight: CGFloat?, reservedHeight: CGFloat) {
        let largest = min(AgentOrb.coreDiameter, height * 0.25)
        // The halo takes 15 % of the diameter on each side.
        let available = threadHeight.map { (height - $0 - reservedHeight) / 1.3 } ?? largest
        isHeader = available < min(Self.smallestCentredDiameter, largest)
        diameter = isHeader ? Self.headerDiameter : min(largest, available)
    }
}

/// The glass of the room's bars, for what floats over the call screen.
struct CallGlass: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.regular, in: .capsule)
        } else {
            Capsule().fill(.regularMaterial)
        }
    }
}

/// A round call button with its name under it.
private struct CallControl: View {
    enum Style { case plain, filled, destructive }
    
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
        case .filled: return VoiceBrand.canvas
        case .destructive: return .white
        }
    }
    
    private var fill: AnyShapeStyle {
        switch style {
        case .plain: return AnyShapeStyle(.regularMaterial)
        case .filled: return AnyShapeStyle(VoiceBrand.ink)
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
/// it is. The light moves slowly; still with Reduce Motion. It goes out with the portrait in the header:
/// it would only tint the words.
struct CallBackdrop: View {
    let tone: AgentOrb.Tone
    let isLit: Bool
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
            if isLit {
                Group {
                    if reduceMotion {
                        lights(0)
                    } else {
                        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                            lights(ctx.date.timeIntervalSinceReferenceDate)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: tone)
        .animation(.easeInOut(duration: 0.6), value: isLit)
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
