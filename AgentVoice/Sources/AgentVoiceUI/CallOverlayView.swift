import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The call screen, full screen over Element (`NavigationRootCoordinator.setOverlayCoordinator`).
///
/// Who is called (name and picture from Element), the status pill, the orb, the hint, the live
/// thread, and the two call buttons. The room belongs to Element, so there is no topic switching
/// here. Swipe down, or the chevron, minimizes the call to the pill (`CallPillOverlay`) so the
/// person can read the room while talking.
public struct CallOverlayView: View {
    private let model: CallModel
    private let agentName: String
    private let agentAvatar: UIImage?
    private let startedAt: Date?
    private let onMinimize: () -> Void
    private let onHangUp: () -> Void
    
    /// - Parameters:
    ///   - model: the open call.
    ///   - agentName: the agent's display name, from the room's agent member.
    ///   - agentAvatar: the agent's picture, `nil` for the cloudy orb.
    ///   - startedAt: when the conversation started, for the timer; `nil` hides it.
    ///   - onMinimize: the person minimized the call (chevron or swipe down): show the pill.
    ///   - onHangUp: the person hung up; the app calls `model.endCall()`.
    public init(model: CallModel, agentName: String, agentAvatar: UIImage?, startedAt: Date? = nil,
                onMinimize: @escaping () -> Void, onHangUp: @escaping () -> Void) {
        self.model = model
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        self.startedAt = startedAt
        self.onMinimize = onMinimize
        self.onHangUp = onHangUp
    }
    
    public var body: some View {
        CallScreen(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                   onMinimize: onMinimize, onHangUp: onHangUp)
    }
}

/// The call screen over any `CallScreenModel` (the real call, or the gallery's fake).
struct CallScreen<Model: CallScreenModel>: View {
    let model: Model
    let agentName: String
    let agentAvatar: UIImage?
    let startedAt: Date?
    let onMinimize: () -> Void
    let onHangUp: () -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressing = false
    @State private var hangUpTaps = 0
    /// Vertical drag of the swipe-down-to-minimize gesture, 0 at rest.
    @State private var dragOffset: CGFloat = 0
    
    private var visual: CallVisualState { model.visual }
    private var displayName: String { agentName.isEmpty ? "Agent" : agentName }
    
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                CallBackdrop(tone: visual.orbTone)
                VStack(spacing: 12) {
                    VStack(spacing: 12) {
                        header
                        statusPill
                        orb(height: geometry.size.height)
                        hint
                    }
                    // The upper half carries the swipe: the thread scrolls and the buttons tap.
                    .contentShape(Rectangle())
                    .gesture(minimizeGesture)
                    liveThread
                    callControls
                }
                .padding(.horizontal, 22)
                .padding(.top, 6)
                .padding(.bottom, 16)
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
        // The orb and its shaders are calibrated for a light background.
        .environment(\.colorScheme, .light)
        .accessibilityAction(.escape) { onMinimize() }
    }
    
    // MARK: - Swipe down to minimize
    
    private var dragProgress: CGFloat { min(1, max(0, dragOffset / 600)) }
    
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
                    onMinimize()
                    // The coordinator hides this screen; reset for the next expansion.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { dragOffset = 0 }
                } else {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35, bounce: 0.25)) {
                        dragOffset = 0
                    }
                }
            }
    }
    
    // MARK: - Header
    
    /// Who is called and since when, centred like a system call screen; the chevron minimizes.
    private var header: some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(VoiceBrand.ink.opacity(0.16))
                .frame(width: 36, height: 5)
                .accessibilityHidden(true)
            ZStack {
                HStack(spacing: 11) {
                    AgentAvatar(name: displayName, image: agentAvatar, size: 38)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 1.5))
                        .shadow(color: VoiceBrand.navy.opacity(0.12), radius: 4, y: 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displayName)
                            .font(VoiceFont.display(20, .semibold, relativeTo: .title3))
                            .foregroundStyle(VoiceBrand.ink)
                            .lineLimit(1)
                        if let startedAt {
                            Text(startedAt, style: .timer)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(VoiceBrand.inkSecondary)
                                .accessibilityLabel(tr("Durée de l'appel", "Call duration", "Duración de la llamada"))
                        } else {
                            Text(tr("Appel vocal", "Voice call", "Llamada de voz"))
                                .font(.subheadline)
                                .foregroundStyle(VoiceBrand.inkSecondary)
                        }
                    }
                }
                .padding(.horizontal, 52)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                
                HStack {
                    Button(action: onMinimize) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(VoiceBrand.ink)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(VoiceBrand.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Réduire l'appel", "Minimize the call", "Minimizar la llamada"))
                    .accessibilityHint(tr("La conversation continue pendant que tu lis le salon", "The conversation goes on while you read the room", "La conversación sigue mientras lees la sala"))
                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
    
    // MARK: - Status pill
    
    private var statusPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(visual.statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: visual.statusColor.opacity(0.8), radius: 4)
            if visual.showsMuted {
                Image(systemName: "mic.slash.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(VoiceBrand.danger)
            }
            Text(visual.status)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(visual.showsMuted ? VoiceBrand.danger : VoiceBrand.ink.opacity(0.9))
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(VoiceBrand.border, lineWidth: 1))
        .animation(.easeInOut(duration: 0.2), value: visual.status)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(visual.status)
    }
    
    // MARK: - Orb
    
    private func orb(height: CGFloat) -> some View {
        // Smaller on short screens so the thread keeps room.
        let diameter = height < 700 ? AgentOrb.coreDiameter * 0.8 : AgentOrb.coreDiameter
        return AgentOrb(mode: visual.orbMode, tone: visual.orbTone, avatar: agentAvatar,
                        diameter: diameter, level: model.speakerLevel)
            .scaleEffect(pressing ? 0.94 : 1)
            .animation(.spring(duration: 0.2), value: pressing)
            // Hit area reduced to the visible sphere: the transparent crown must not mute.
            .contentShape(Circle().inset(by: AgentOrb.haloInset(for: diameter)))
            .modifier(OrbGestures(model: model, pressing: $pressing))
            .allowsHitTesting(model.isConnected)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(model.pushToTalk
                ? tr("Maintiens pour parler", "Hold to talk", "Mantén pulsado para hablar")
                : tr("Touche pour couper ou rouvrir le micro", "Tap to mute or unmute the mic", "Toca para silenciar o activar el micrófono"))
            .frame(height: diameter * 1.45)
    }
    
    /// The line under the orb: empty but always there, so muting does not move the thread one is
    /// reading. The place is reserved, not the text (a no-break space has a line's height).
    private var hint: some View {
        Text(visual.hint ?? "\u{00A0}")
            .font(.callout)
            .foregroundStyle(VoiceBrand.inkSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .opacity(visual.hint == nil ? 0 : 1)
            .animation(.easeInOut(duration: 0.2), value: visual.hint)
            .accessibilityHidden(visual.hint == nil)
    }
    
    // MARK: - Live thread
    
    private var liveThread: some View {
        ChatThread(messages: model.messages,
                   agentName: displayName,
                   agentAvatar: agentAvatar,
                   downloadingFilePath: model.downloadingFilePath,
                   onOpenFile: { model.openAttachment($0) }) {
            // Inviting a question into a closed microphone was the screen's most visible fault.
            Text(visual.canSpeakNow
                ? tr("De quoi veux-tu parler ?", "What do you want to talk about?", "¿De qué quieres hablar?")
                : tr("Notre échange s'écrira ici", "Our conversation will appear here", "Nuestra conversación aparecerá aquí"))
                .font(.callout)
                .foregroundStyle(VoiceBrand.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                     .init(color: .black, location: 0.06),
                                     .init(color: .black, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }
    
    // MARK: - Call buttons
    
    /// Round, labelled, centred, like the system's call apps. Hang up is red, isolated and a bit
    /// bigger: the only irreversible gesture. The mute button keeps its place and size; only its
    /// fill changes.
    private var callControls: some View {
        HStack(spacing: 44) {
            muteButton
            hangUpButton
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
    
    private var muteButton: some View {
        let muted = model.micMuted
        return VStack(spacing: 8) {
            Button { model.toggleMicMuted() } label: {
                Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 24, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(muted ? Color.white : VoiceBrand.ink.opacity(0.9))
                    .frame(width: 64, height: 64)
                    .background(muted ? AnyShapeStyle(VoiceBrand.danger) : AnyShapeStyle(.regularMaterial), in: Circle())
                    .overlay(Circle().strokeBorder(muted ? VoiceBrand.danger : VoiceBrand.border, lineWidth: 1))
                    .shadow(color: VoiceBrand.navy.opacity(0.08), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(!model.isConnected)
            .opacity(model.isConnected ? 1 : 0.45)
            .sensoryFeedback(.impact(weight: .medium), trigger: muted)
            .accessibilityLabel(muted ? tr("Rouvrir le micro", "Unmute", "Activar micrófono") : tr("Couper le micro", "Mute", "Silenciar micrófono"))
            
            // The label names the current state, as call apps do.
            Text(muted ? tr("Coupé", "Muted", "Silenciado") : tr("Micro", "Mic", "Micro"))
                .font(.caption.weight(.medium))
                .foregroundStyle(muted ? VoiceBrand.danger : VoiceBrand.inkSecondary)
                .accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.2), value: muted)
    }
    
    private var hangUpButton: some View {
        VStack(spacing: 8) {
            Button {
                hangUpTaps += 1
                onHangUp()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(VoiceBrand.danger, in: Circle())
                    .shadow(color: VoiceBrand.danger.opacity(0.35), radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .heavy), trigger: hangUpTaps)
            .accessibilityLabel(tr("Raccrocher", "Hang up", "Colgar"))
            
            Text(tr("Raccrocher", "Hang up", "Colgar"))
                .font(.caption.weight(.medium))
                .foregroundStyle(VoiceBrand.inkSecondary)
                .accessibilityHidden(true)
        }
    }
    
    // MARK: - Bindings
    
    private var previewBinding: Binding<PreviewItem?> {
        Binding(get: { model.previewURL.map { PreviewItem(url: $0) } },
                set: { if $0 == nil { model.previewURL = nil } })
    }
    
    private var downloadErrorBinding: Binding<Bool> {
        Binding(get: { model.downloadError != nil },
                set: { if !$0 { model.downloadError = nil } })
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

/// The screen's background: the fork's cream, lit from behind the orb by the colour of whose turn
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
                    .fill(VoiceBrand.turquoise.opacity(tone == .dormant ? 0.05 : 0.10))
                    .frame(width: w * 0.8, height: w * 0.8)
                    .blur(radius: 80)
                    .offset(x: -w * 0.35 + CGFloat(cos(t * 0.13)) * 30, y: geometry.size.height * 0.30)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}
