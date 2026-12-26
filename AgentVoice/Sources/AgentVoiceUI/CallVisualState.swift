import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// A call reduced to what drives its display, and nothing else: the orb's mode and colour, the
/// short status and its colour, the call screen's phrase.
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
    
    public var isConnected: Bool {
        input.connection == .connected
    }
    
    /// Is the muted microphone shown? Only during a call: on a lost link "Micro coupé" would name
    /// the wrong problem.
    public var showsMuted: Bool {
        isConnected && input.micMuted
    }
    
    // MARK: - Derivations
    
    /// What the agent does. Muting does not change the motion; the floor's owner is in `orbTone`.
    public var orbMode: AgentOrb.Mode {
        if input.connection == .connecting {
            return .connecting
        }
        if !isConnected {
            return .offline
        }
        // Socket open, session not confirmed: still connecting, the agent does not exist yet.
        if !input.sessionReady {
            return .connecting
        }
        // Waiting for the reply joins the conic ring: the one moment one needs to know the
        // machine works was the one where it looked inert.
        if input.tooling || input.introWaiting || input.awaitingReply {
            return .thinking
        }
        // "Speaking" needs it to be heard: until sound comes out, it is still thinking.
        if input.assistantSpeaking {
            return input.assistantAudible ? .speaking : .thinking
        }
        return .listening
    }
    
    /// Whose turn it is: indigo mine, amber the agent's, grey when no one is heard (no conversation,
    /// or my turn with a closed microphone: indigo would promise "I hear you"). While the agent
    /// speaks the colour is its own, even when barge-in is armed (the phrase says I can interrupt).
    public var orbTone: AgentOrb.Tone {
        if !isConnected {
            return .dormant
        }
        if !input.sessionReady {
            return .dormant
        }
        if input.introWaiting || input.tooling || input.awaitingReply {
            return .blocked
        }
        if input.assistantSpeaking {
            return .blocked
        }
        return input.listening && !input.micMuted ? .open : .dormant
    }
    
    /// The short status of the minimized pill and the lock screen: what the agent does. Order: microphone failure (lasting and
    /// actionable), incident, muted microphone (my decision), link, then the agent's activity
    /// from the most specific to the most general.
    public var status: String {
        if let micFailure = input.micFailure {
            return micFailure.status
        }
        if let notice = input.notice {
            return notice.status
        }
        if showsMuted {
            return tr("Micro coupé", "Mic muted", "Micrófono silenciado")
        }
        if input.connection == .connecting {
            return connectingLabel
        }
        if !isConnected {
            return tr("Déconnecté", "Disconnected", "Desconectado")
        }
        if !input.sessionReady {
            return connectingLabel
        }
        if input.introWaiting {
            return tr("Initialisation en cours", "Getting ready", "Preparando")
        }
        if input.tooling {
            return tr("Petit instant…", "One moment…", "Un momento…")
        }
        if input.assistantSpeaking {
            return input.assistantAudible
                ? tr("Réponse…", "Answering…", "Respondiendo…")
                : tr("Je réfléchis…", "Thinking…", "Pensando…")
        }
        if input.awaitingReply {
            return tr("Je réfléchis…", "Thinking…", "Pensando…")
        }
        if !input.listening {
            return tr("Micro fermé", "Mic closed", "Micrófono cerrado")
        }
        return tr("À l'écoute", "Listening", "Escuchando")
    }
    
    /// "Connecting" or "Reconnecting": the second says that what was said is not lost.
    private var connectingLabel: String {
        input.reconnecting
            ? tr("Reconnexion…", "Reconnecting…", "Reconectando…")
            : tr("Connexion…", "Connecting…", "Conectando…")
    }
    
    /// The call screen's one sentence: what is happening and, when there is something to do, what.
    /// The agent says "tu"; what the app says uses "vous".
    public var phrase: String {
        // The microphone failure first: the most lasting failure, the only one asking for a gesture.
        if let micFailure = input.micFailure {
            return micFailure.hint
        }
        if let notice = input.notice, !isConnected {
            return notice.hint ?? notice.status
        }
        if showsMuted {
            return tr("Micro coupé, je ne t'entends plus", "Mic muted, I can't hear you", "Micrófono silenciado, no te oigo")
        }
        if let notice = input.notice {
            return notice.hint ?? notice.status
        }
        if input.connection == .connecting {
            return connectingLabel
        }
        if !isConnected {
            return tr("Appel terminé", "Call ended", "Llamada finalizada")
        }
        if !input.sessionReady {
            return connectingLabel
        }
        if input.introWaiting {
            return tr("J'arrive dans un instant…", "I'll be right with you…", "Enseguida estoy contigo…")
        }
        if input.tooling {
            return tr("Je m'en occupe, je t'écoute juste après", "I'm on it, I'll listen right after", "Me encargo, te escucho enseguida")
        }
        if input.assistantSpeaking {
            guard input.assistantAudible else { return thinkingLabel }
            // Barge-in not armed yet: promising the interruption would be false.
            return input.bargeIn && input.bargeInArmed
                ? tr("Tu peux m'interrompre", "You can interrupt me", "Puedes interrumpirme")
                : tr("Je te réponds…", "Answering you…", "Te respondo…")
        }
        if input.awaitingReply {
            return thinkingLabel
        }
        if input.pushToTalk {
            return tr("Maintenez le portrait pour parler", "Hold the portrait to talk", "Mantén pulsado el retrato para hablar")
        }
        if !input.listening {
            return tr("Touchez le portrait pour ouvrir le micro", "Tap the portrait to open the mic", "Toca el retrato para abrir el micrófono")
        }
        return tr("Je t'écoute", "I'm listening", "Te escucho")
    }
    
    private var thinkingLabel: String {
        tr("Je réfléchis…", "Thinking…", "Pensando…")
    }
    
    /// The call ended by itself: there is nothing left to hang up, only to close. False while a
    /// call the person hung up leaves the screen, so the buttons do not change under the finger.
    public var isOver: Bool {
        guard input.connection == .disconnected, input.notice != .ending else { return false }
        return input.notice != nil || input.micFailure != nil
    }
    
    /// Calling again can help.
    public var canRedial: Bool {
        isOver && !needsMicPermission && (input.notice?.allowsRedial == true || input.micFailure == .unavailable)
    }
    
    /// Only the Settings app can help.
    public var needsMicPermission: Bool {
        isOver && input.micFailure == .denied
    }
    
    /// The call goes on without its microphone, and trying again can help.
    public var canRestartMic: Bool {
        isConnected && input.micFailure != nil
    }
    
    /// Muting means something once the agent can listen: neither while connecting nor during its
    /// greeting's preparation.
    public var canToggleMic: Bool {
        isConnected && input.sessionReady && !input.introWaiting
    }
    
    /// Is the floor mine right now? An empty call must not invite a question into a closed
    /// microphone.
    public var canSpeakNow: Bool {
        orbTone == .open
    }
}

// MARK: - To the Live Activity

public extension CallActivityAttributes.ContentState {
    /// The card carries only what is already derived: `status` word for word, the orb's tone, and
    /// the muted microphone for the glyph and the button. No timer off the line: it would keep
    /// counting a call that is lost.
    init(_ visual: CallVisualState, startedAt: Date? = nil) {
        self.init(status: visual.status, tone: Tone(visual.orbTone), micMuted: visual.showsMuted,
                  startedAt: visual.isConnected ? startedAt : nil, isOver: visual.isOver)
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
