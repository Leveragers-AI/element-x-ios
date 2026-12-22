import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The agent's orb: during a call, the one living element of the screen. Not an icon in a circle
/// but a material always in motion, whose rhythm says the state.
///
/// Motion comes from continuous clocks (`TimelineView(.animation)` and `CloudClock`), never from
/// state-triggered SwiftUI animations: a `withAnimation` on a scale reads as a blinking circle; a
/// clock whose terms move at non-harmonic rates never visibly repeats.
///
/// Three layers, each with one speaker:
/// - the portrait's scale and the escaping rings: the agent speaks;
/// - the smoke aura swells, saturates and speeds up: I speak.
///
/// Two independent axes:
/// - `mode` drives the motion: what the agent does (listens, speaks, thinks, absent);
/// - `tone` drives the colour: whose turn it is (indigo mine, turquoise the agent's, grey none).
///
/// The muted microphone is not in this table on purpose: it does not change whose turn it is. The
/// status pill (red, crossed microphone) and the mute button say it.
public struct AgentOrb: View {
    public enum Mode: Sendable {
        case listening, speaking, thinking, offline
        /// Connecting. Distinct from `offline`: "it's coming" and "it's lost" must not look alike.
        case connecting
    }
    
    /// Whose turn it is: the only thing that decides the colour.
    public enum Tone: Sendable {
        /// Indigo: the floor is mine.
        case open
        /// Turquoise: the floor is the agent's, or no one's because the audio engine did not start.
        case blocked
        /// Grey: there is no conversation.
        case dormant
    }
    
    public var mode: Mode
    public var tone: Tone
    /// The agent's picture (from Element). `nil`: a cloudy sky instead.
    public var avatar: UIImage?
    /// Diameter of the sphere.
    public var diameter: CGFloat
    /// Loudness 0…1 of whoever has the floor: my microphone when it is mine, the agent's voice
    /// when it is the agent's.
    public var level: CGFloat
    
    public init(mode: Mode, tone: Tone = .open, avatar: UIImage? = nil,
                diameter: CGFloat = AgentOrb.coreDiameter, level: CGFloat = 0) {
        self.mode = mode
        self.tone = tone
        self.avatar = avatar
        self.diameter = diameter
        self.level = level
    }
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    /// Survives redraws, otherwise the phase would restart at every frame.
    @State private var clock = CloudClock()
    
    /// Voice level that falls with the clock, not with its source. Levels arrive 25 times a second
    /// and the screen draws 60 or 120 frames: wired directly the scale would move in steps. Each
    /// measure is an impulse that lifts the level; the clock lets it fall between two.
    @State private var voiceLevel: CGFloat = 0
    @State private var lastRawLevel: CGFloat = -1
    @State private var lastVoiceTick: Double = 0
    
    /// Fall time constant: slow enough that gaps between words do not chop the motion.
    private static let voiceFallTau = 0.22
    
    private func advanceVoiceLevel(to now: Double) {
        // Capped: after coming back to the foreground the gap counts in seconds.
        let dt = lastVoiceTick > 0 ? min(now - lastVoiceTick, 0.1) : 0
        lastVoiceTick = now
        if dt > 0 {
            voiceLevel *= CGFloat(exp(-dt / Self.voiceFallTau))
        }
        let raw = max(0, min(1, level))
        if raw != lastRawLevel {
            lastRawLevel = raw
            if raw > voiceLevel {
                voiceLevel = raw
            }
        }
    }
    
    /// The level every layer reads. Without motion there is no clock: the raw measure, a posture.
    private var vLevel: CGFloat {
        reduceMotion ? max(0, min(1, level)) : voiceLevel
    }
    
    /// Diameter of the visible sphere on the call screen.
    public static let coreDiameter: CGFloat = 196
    
    /// Frame of the smoke, wider than the orb's (the aura always fades at the edge of its frame).
    static let auraFrame: CGFloat = 2.1
    /// Radius of the portrait in the aura's frame, under which the smoke draws nothing.
    static let auraInner: CGFloat = 0.5 / (auraFrame / 2)
    /// The orb's frame is 1.7× the sphere to hold the halo and the rings. That transparent crown
    /// must not be tappable: callers inset their hit shape by this amount.
    public static func haloInset(for diameter: CGFloat = coreDiameter) -> CGFloat {
        diameter * 0.35
    }
    
    private var size: CGFloat {
        diameter
    }
    
    public var body: some View {
        Group {
            if reduceMotion {
                // Motion off: the material and the scale stay, the figure is still.
                ZStack { outerGlow; core(0) }
                    .frame(width: size * 1.7, height: size * 1.7)
            } else {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    ZStack {
                        outerGlow
                        // Before the core: "behind". The disc is clipped, so the smoke only
                        // shows around it.
                        if showsAura {
                            smokeAura(t)
                        }
                        if ringStrength > 0.02 {
                            escapingHalos(t, strength: ringStrength)
                        }
                        if mode == .thinking || mode == .connecting {
                            thinkingRing(t)
                        }
                        core(t)
                    }
                    .frame(width: size * 1.7, height: size * 1.7)
                    // The clocks advance here, once per frame: mutating state while evaluating a
                    // body is not allowed.
                    .onChange(of: ctx.date) { _, d in
                        let now = d.timeIntervalSinceReferenceDate
                        advanceVoiceLevel(to: now)
                        clock.advance(to: now, level: Double(voiceLevel))
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }
    
    // MARK: - Material
    
    /// The disc: a sky (vertical gradient with a cloud layer) or the agent's portrait, never both.
    private func core(_ t: TimeInterval) -> some View {
        ZStack {
            // A window on a sky: saturated at the top, almost white at the bottom, the cloud being
            // the transition between the two. Saturation holds on the top half, then drops fast;
            // the bottom stops just short of white so the white cloud still shows.
            Circle().fill(LinearGradient(stops: [.init(color: palette.mid, location: 0.00),
                                                 .init(color: palette.mid, location: 0.50),
                                                 .init(color: palette.light, location: 0.85),
                                                 .init(color: skyFloor, location: 1.00)],
                                         startPoint: .top, endPoint: .bottom))
                // A short fade on tone changes only: turquoise to indigo reads as "it just opened",
                // a cut reads as a glitch.
                .animation(.easeInOut(duration: 0.18), value: tone)
            
            // The cloud, with or without portrait, but never out of conversation: the grey says
            // nothing happens, and its stillness says it. Nothing over a portrait: it is opaque.
            if tone != .dormant, avatar == nil {
                cloudVeil(t)
            }
            
            if let avatar {
                Image(uiImage: avatar)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            }
        }
        .compositingGroup()
        .frame(width: size, height: size)
        .clipShape(Circle())
        // Slow breathing plus the posture of the turn; they add up.
        .scaleEffect(1 + CGFloat(sin(t * 0.9)) * 0.02 + vLevel * postureGain
            + thinkingPulse(t) + speakingPulse(t))
        .shadow(color: palette.mid.opacity(0.45), radius: size * 0.17, y: size * 0.06)
    }
    
    /// The cloud: a domain-warped fBm computed per pixel (`CloudField.metal`). The shader only
    /// modulates the alpha of a white disc; the colours stay here with the turn-taking code.
    private func cloudVeil(_ t: TimeInterval) -> some View {
        // The phase, not the time: it only advances at the pace `CloudClock` decides, so the cloud
        // slows down without jumping. Folded: Metal uniforms are Float32.
        let phase = Float(clock.phase.truncatingRemainder(dividingBy: 3600))
        
        return Circle()
            .fill(Color.white)
            .colorEffect(VoiceShaders.library.cloudField(.float2(size, size),
                                                         .float(phase),
                                                         .float(Float(vLevel)),
                                                         .float(0.50),
                                                         .float(0.40),
                                                         .float(Float(agentVoice))))
            .blur(radius: size * 0.004)
            .opacity(0.66)
    }
    
    /// The agent's voice alone, which raises the cloud's swell.
    private var agentVoice: CGFloat {
        mode == .speaking ? vLevel : 0
    }
    
    /// My voice, the exact complement: the aura gives each its own reach and wave rhythm.
    private var userVoice: CGFloat {
        mode == .speaking ? 0 : vLevel
    }
    
    /// Smoke around the disc, with or without portrait: it ties a face and a sky together so two
    /// agents never look like two products. Never out of conversation.
    private var showsAura: Bool {
        tone != .dormant
    }
    
    private func smokeAura(_ t: TimeInterval) -> some View {
        let phase = Float(clock.surge.truncatingRemainder(dividingBy: 3600))
        let frame = size * Self.auraFrame
        let voiced = Double(vLevel)
        return Circle()
            .fill(tint)
            .frame(width: frame, height: frame)
            .colorEffect(VoiceShaders.library.smokeAura(.float2(frame, frame),
                                                        .float(phase),
                                                        .float(Float(agentVoice)),
                                                        .float(Float(userVoice)),
                                                        .float(Float(Self.auraInner)),
                                                        // The ramp is washed out in silence and saturates with the voice: a milky veil
                                                        // while someone speaks reads as fog, not as a reaction.
                                                        .color(palette.mid.mix(with: .white, by: 0.30 * (1 - voiced))
                                                            .mix(with: palette.deep, by: 0.34 * voiced)),
                                                        .color(palette.light.mix(with: .white, by: 0.20 * (1 - voiced)))))
            .blur(radius: size * 0.042)
            .opacity(0.80)
            .animation(.easeInOut(duration: 0.18), value: tone)
    }
    
    /// Diffuse light behind the orb: what lights up the background.
    private var outerGlow: some View {
        Circle()
            .fill(tint.opacity(tone == .dormant ? 0.10 : 0.28))
            .frame(width: size * 1.15, height: size * 1.15)
            .blur(radius: size * 0.33)
            .animation(.easeInOut(duration: 0.45), value: tone)
    }
    
    /// Rings escaping while the agent speaks: the sound going out. Two rings half a cycle apart.
    /// The voice changes their presence, never their geometry, so they keep their pace.
    private func escapingHalos(_ t: TimeInterval, strength: CGFloat) -> some View {
        ForEach(0..<2, id: \.self) { i in
            let p = (t * 0.55 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
            Circle()
                .strokeBorder(tint.opacity((1 - p) * 0.62 * strength), lineWidth: max(1, size * 0.012))
                .frame(width: size * (1 + 0.5 * p), height: size * (1 + 0.5 * p))
        }
    }
    
    /// Non-zero only while the agent speaks, with a floor so the rings do not blink on syllables.
    private var ringStrength: CGFloat {
        guard tone != .dormant, mode == .speaking else { return 0 }
        return max(0.4, vLevel)
    }
    
    /// A conic ring turning while the agent works: a point of light going round.
    private func thinkingRing(_ t: TimeInterval) -> some View {
        Circle()
            .strokeBorder(AngularGradient(colors: [tint.opacity(0), tint, tint.opacity(0)], center: .center),
                          lineWidth: max(1.5, size * 0.021))
            .frame(width: size * 1.18, height: size * 1.18)
            .rotationEffect(.degrees(t * 140))
            .blur(radius: 1)
    }
    
    /// Wider breathing while thinking: one looks at the centre of the orb, not at its edge.
    private func thinkingPulse(_ t: TimeInterval) -> CGFloat {
        guard mode == .thinking else { return 0 }
        return CGFloat(sin(t * 2.2)) * 0.03
    }
    
    /// The speaking beat, independent of the measured level (which can be absent): two
    /// non-harmonic frequencies in the band of speech.
    private func speakingPulse(_ t: TimeInterval) -> CGFloat {
        guard mode == .speaking else { return 0 }
        return CGFloat(sin(t * 2.6)) * 0.045 + CGFloat(sin(t * 3.9)) * 0.025
    }
    
    /// How the level acts on the size: zero when I speak (the agent's face must not move with my
    /// voice), wide when the agent speaks.
    private var postureGain: CGFloat {
        switch mode {
        case .listening: return 0
        case .speaking: return 0.18
        default: return 0.04
        }
    }
    
    // MARK: - Palette
    
    /// Light, mid and deep per tone: the light-to-deep gradient makes a volume. The motion
    /// says whose turn it is too: the colour is never the only sign.
    struct Palette { let light: Color; let mid: Color; let deep: Color }
    
    var palette: Palette {
        switch tone {
        case .open: return Palette(light: VoiceBrand.orbOpenLight, mid: VoiceBrand.orbOpen, deep: VoiceBrand.orbOpenDeep)
        case .blocked: return Palette(light: VoiceBrand.orbAgentLight, mid: VoiceBrand.orbAgent, deep: VoiceBrand.orbAgentDeep)
        case .dormant: return Palette(light: VoiceBrand.orbDormantLight, mid: VoiceBrand.orbDormant, deep: VoiceBrand.orbDormantDeep)
        }
    }
    
    private var tint: Color {
        palette.mid
    }
    
    /// Bottom of the sky: each tone ends in its own white.
    private var skyFloor: Color {
        palette.light.mix(with: .white, by: 0.62)
    }
    
    /// Third person on purpose: this is the screen describing an element, not the agent speaking.
    /// The indigo/turquoise distinction is visual only, so it must be said here.
    private var accessibilityText: String {
        switch mode {
        case .speaking:
            return tone == .open
                ? tr("L'agent parle, vous pouvez l'interrompre", "The agent is speaking, you can interrupt", "El agente está hablando, puedes interrumpirlo")
                : tr("L'agent parle, impossible de l'interrompre", "The agent is speaking, it can't be interrupted", "El agente está hablando, no se puede interrumpir")
        case .thinking: return tr("L'agent travaille, il ne vous écoute pas", "The agent is working, it isn't listening", "El agente está trabajando, no te escucha")
        case .listening:
            return tone == .open
                ? tr("Micro ouvert, à l'écoute", "Mic open, listening", "Micrófono abierto, escuchando")
                : tr("Le micro n'est pas ouvert", "The mic isn't open", "El micrófono no está abierto")
        case .connecting: return tr("Connexion en cours", "Connecting", "Conectando")
        case .offline: return tr("Déconnecté", "Disconnected", "Desconectado")
        }
    }
}

/// The cloud's clock: an integrated phase, not a reading of the time. Multiplying the time by a
/// speed that changes with every syllable would make the value (hence the whole cloud) jump; the
/// phase advances by `dt × speed`, so speeding up only changes the slope.
///
/// A class: the phase accumulates from frame to frame. Not observable on purpose: the timeline
/// already redraws every frame.
final class CloudClock {
    private(set) var phase: Double = 0
    /// The aura's phase, over a much wider speed range: the halo is the agent's reaction to my
    /// voice, and a reaction shows by its acceleration.
    private(set) var surge: Double = 0
    
    private var last: Double?
    /// Slow envelope of the voice: the cloud follows the conversation, not the syllables.
    private var envelope: Double = 0
    
    private static let idleRate = 0.55
    private static let peakRate = 0.78
    private static let auraIdleRate = 0.55
    private static let auraPeakRate = 2.1
    /// Quick rise, long fall: the cloud carries on between two sentences.
    private static let riseTau = 0.7
    private static let fallTau = 2.4
    
    func advance(to now: Double, level: Double) {
        defer { last = now }
        guard let last else { return }
        let dt = min(0.1, max(0, now - last))
        let tau = level > envelope ? Self.riseTau : Self.fallTau
        envelope += (level - envelope) * (1 - exp(-dt / tau))
        phase += dt * (Self.idleRate + (Self.peakRate - Self.idleRate) * envelope)
        surge += dt * (Self.auraIdleRate + (Self.auraPeakRate - Self.auraIdleRate) * envelope)
    }
}
