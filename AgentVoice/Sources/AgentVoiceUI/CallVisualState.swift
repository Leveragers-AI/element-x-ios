import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// A call reduced to what drives its display, and nothing else: the orb's mode and colour, the
/// status pill's text and colour, the hint under the orb.
///
/// Pure functions of `CallModel.VisualInput`. The call screen, the minimized pill, the Live
/// Activity and the debug gallery all read the same rules, so none of them can drift.
///
/// The order of the tests in `status` is what decides between two states.
public struct CallVisualState: Equatable, Sendable {
    public var input: CallModel.VisualInput
    
    public init(_ input: CallModel.VisualInput = .init()) {
        self.input = input
    }
    
    public var isConnected: Bool { input.connection == .connected }
    
    /// Is the muted microphone shown? Only during a call: on a lost link "Micro coupé" would name
    /// the wrong problem.
    public var showsMuted: Bool { isConnected && input.micMuted }
    
    // MARK: - Derivations
    
    /// What the agent does. Muting does not change the motion; the floor's owner is in `orbTone`.
    public var orbMode: AgentOrb.Mode {
        if input.connection == .connecting { return .connecting }
        if !isConnected { return .offline }
        // Socket open, session not confirmed: still connecting, the agent does not exist yet.
        if !input.sessionReady { return .connecting }
        // Waiting for the reply joins the conic ring: the one moment one needs to know the
        // machine works was the one where it looked inert.
        if input.tooling || input.introWaiting || input.awaitingReply { return .thinking }
        // "Speaking" needs it to be heard: until sound comes out, it is still thinking.
        if input.assistantSpeaking { return input.assistantAudible ? .speaking : .thinking }
        return .listening
    }
    
    /// Whose turn it is: indigo mine, amber the agent's, grey no conversation. While the agent
    /// speaks the colour is its own, even when barge-in is armed (the hint says I can interrupt).
    /// The muted microphone does not change whose turn it is, so it is not here.
    public var orbTone: AgentOrb.Tone {
        if !isConnected { return .dormant }
        if !input.sessionReady { return .dormant }
        if input.introWaiting || input.tooling || input.awaitingReply { return .blocked }
        if input.assistantSpeaking { return .blocked }
        // Audio engine not started: nothing can be captured.
        if !input.listening { return .blocked }
        return .open
    }
    
    /// The pill's text: what the agent does, derived. Order: microphone failure (lasting and
    /// actionable), incident, muted microphone (my decision), link, then the agent's activity
    /// from the most specific to the most general.
    public var status: String {
        if let micFailure = input.micFailure { return micFailure.status }
        if let notice = input.notice { return notice.status }
        if showsMuted { return tr("Micro coupé", "Mic muted", "Micrófono silenciado") }
        if input.connection == .connecting { return connectingLabel }
        if !isConnected { return tr("Déconnecté", "Disconnected", "Desconectado") }
        if !input.sessionReady { return connectingLabel }
        if input.introWaiting { return tr("Initialisation en cours", "Getting ready", "Preparando") }
        if input.tooling { return tr("Petit instant…", "One moment…", "Un momento…") }
        if input.assistantSpeaking {
            return input.assistantAudible
                ? tr("Réponse…", "Answering…", "Respondiendo…")
                : tr("Je réfléchis…", "Thinking…", "Pensando…")
        }
        if input.awaitingReply { return tr("Je réfléchis…", "Thinking…", "Pensando…") }
        if !input.listening { return tr("Micro fermé", "Mic closed", "Micrófono cerrado") }
        return tr("À l'écoute", "Listening", "Escuchando")
    }
    
    /// "Connecting" or "Reconnecting": the second says that what was said is not lost.
    private var connectingLabel: String {
        input.reconnecting
            ? tr("Reconnexion…", "Reconnecting…", "Reconectando…")
            : tr("Connexion…", "Connecting…", "Conectando…")
    }
    
    /// The status dot follows the orb's code; the muted microphone alone stays red: it is the
    /// only state about me and not about the agent.
    public var statusColor: Color {
        if showsMuted { return VoiceBrand.danger }
        switch orbTone {
        case .open: return VoiceBrand.orbOpenDeep
        case .blocked: return VoiceBrand.toolAccent
        case .dormant: return VoiceBrand.orbDormantDeep
        }
    }
    
    /// The line under the orb: what I can do now, `nil` when there is nothing to do or know.
    public var hint: String? {
        // The microphone failure first: the most lasting failure, the only one asking for a gesture.
        if let micFailure = input.micFailure { return micFailure.hint }
        if showsMuted {
            return input.assistantSpeaking
                ? tr("Ton micro est coupé, je ne t'entends plus", "Your mic is muted, I can't hear you", "Tu micrófono está silenciado, ya no te oigo")
                : tr("Rouvre le micro pour me parler", "Unmute the mic to talk to me", "Activa el micrófono para hablarme")
        }
        if let notice = input.notice { return notice.hint }
        if input.connection == .connecting { return nil }
        if !isConnected { return tr("Essaye de raccrocher et rappeler", "Try hanging up and calling again", "Prueba a colgar y volver a llamar") }
        if !input.sessionReady { return nil }
        if input.introWaiting { return tr("Tu pourras parler d'ici quelques instants", "You'll be able to talk in a moment", "Podrás hablar en unos instantes") }
        if input.tooling { return tr("Je ne t'entends pas pendant que je travaille", "I can't hear you while I'm working", "No te oigo mientras trabajo") }
        if input.pushToTalk { return tr("Maintiens l'avatar pour parler", "Hold the avatar to talk", "Mantén pulsado el avatar para hablar") }
        if input.assistantSpeaking {
            if !input.bargeIn { return tr("Impossible de m'interrompre pour le moment", "You can't interrupt me right now", "No puedes interrumpirme por ahora") }
            // Barge-in not armed yet: promising the interruption would be false.
            return input.bargeInArmed ? tr("Tu peux parler pour m'interrompre", "You can speak to interrupt me", "Puedes hablar para interrumpirme") : nil
        }
        if !input.listening { return tr("Touche l'avatar pour ouvrir le micro", "Tap the avatar to open the mic", "Toca el avatar para abrir el micrófono") }
        return nil
    }
    
    /// Is the floor mine right now? `orbTone` answers, plus the muted microphone: the empty thread
    /// must not invite a question into a closed microphone.
    public var canSpeakNow: Bool { orbTone == .open && !input.micMuted }
}

// MARK: - To the Live Activity

public extension CallActivityAttributes.ContentState {
    /// The card carries only what is already derived: `status` word for word, the orb's tone
    /// (not `statusColor`: the ring is the orb, and the orb ignores the muted microphone), and the
    /// muted microphone for the dot and the button.
    init(_ visual: CallVisualState, startedAt: Date? = nil) {
        self.init(status: visual.status, tone: Tone(visual.orbTone), micMuted: visual.showsMuted, startedAt: startedAt)
    }
}

public extension CallActivityAttributes.ContentState.Tone {
    init(_ tone: AgentOrb.Tone) {
        switch tone {
        case .open: self = .open
        case .blocked: self = .blocked
        case .dormant: self = .dormant
        }
    }
}

public extension CallActivityLanguage {
    /// The card's language from the app's.
    init(_ language: AppLanguage) {
        self = CallActivityLanguage(rawValue: language.rawValue) ?? .fr
    }
}
