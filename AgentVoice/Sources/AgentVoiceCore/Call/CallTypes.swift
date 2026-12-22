import Foundation

public extension CallModel {
    enum Connection: Sendable, Equatable { case disconnected, connecting, connected }
    
    enum AgentActivity: Sendable, Equatable { case idle, responding, tooling }
    
    struct ChatMessage: Identifiable, Sendable, Equatable {
        public enum Role: Sendable, Equatable { case user, assistant, tool, call, file, handoff, topicReply }
        public let id: UUID
        public let role: Role
        public var text: String
        public var time: Date?
        
        public var toolID: String
        public var toolName: String
        public var toolSummary: String?
        public var toolRunning: Bool
        public var toolDurationMs: Int?
        
        public var callUuid: String?
        public var callDurationSec: Int?
        
        public enum CallCardState: Sendable, Equatable {
            case done
            case pending
            case failed
        }
        
        public var callState: CallCardState
        
        public var fileName: String?
        public var filePath: String?
        public var fileSender: Role
        public var fileUploading: Bool
        
        public var source: String?
        public var sender: String?
        
        public init(id: UUID = UUID(), role: Role, text: String, time: Date? = nil,
                    toolID: String = "", toolName: String = "", toolSummary: String? = nil,
                    toolRunning: Bool = false, toolDurationMs: Int? = nil,
                    callUuid: String? = nil, callDurationSec: Int? = nil, callState: CallCardState = .done,
                    fileName: String? = nil, filePath: String? = nil, fileSender: Role = .user,
                    fileUploading: Bool = false, source: String? = nil, sender: String? = nil) {
            self.id = id
            self.role = role
            self.text = text
            self.time = time
            self.toolID = toolID
            self.toolName = toolName
            self.toolSummary = toolSummary
            self.toolRunning = toolRunning
            self.toolDurationMs = toolDurationMs
            self.callUuid = callUuid
            self.callDurationSec = callDurationSec
            self.callState = callState
            self.fileName = fileName
            self.filePath = filePath
            self.fileSender = fileSender
            self.fileUploading = fileUploading
            self.source = source
            self.sender = sender
        }
    }
    
    enum MicFailure: Sendable, Equatable {
        case busy
        case interrupted
        case denied
        case unavailable
        case unknown(Int)
        
        public init(_ error: Error) {
            switch (error as NSError).code {
            case 560_030_580, 561_145_187: self = .busy
            case 560_557_684, 1_837_988_724: self = .interrupted
            default: self = .unknown((error as NSError).code)
            }
        }
        
        public var status: String {
            switch self {
            case .busy, .interrupted: return tr("Micro occupé", "Mic busy", "Micrófono ocupado")
            case .denied: return tr("Micro refusé", "Mic denied", "Micrófono denegado")
            case .unavailable: return tr("Audio indisponible", "Audio unavailable", "Audio no disponible")
            case .unknown: return tr("Micro indisponible", "Mic unavailable", "Micrófono no disponible")
            }
        }
        
        public var hint: String {
            switch self {
            case .busy:
                return tr("Une autre app utilise le micro. Fermez-la, puis touchez le portrait.", "Another app is using the mic. Once it's closed, tap the avatar.", "Otra app está usando el micrófono. Cuando la cierres, toca el avatar.")
            case .interrupted:
                return tr("Une autre app a pris le micro. Touchez le portrait pour reprendre.", "The mic was taken over. Tap the avatar to resume.", "Otra app tomó el micrófono. Toca el avatar para continuar.")
            case .denied:
                return tr("Autorisez le micro dans Réglages › Agents, puis rappelez.", "Allow the mic in Settings › Agents, then call again.", "Permite el micrófono en Ajustes › Agents y vuelve a llamar.")
            case .unavailable:
                return tr("L'audio n'a pas pu démarrer. Raccrochez, puis rappelez.", "Audio couldn't start. Hang up, then call again.", "El audio no pudo iniciarse. Cuelga y vuelve a llamar.")
            case .unknown:
                return tr("Le micro n'a pas démarré. Touchez le portrait pour réessayer.", "The mic didn't start. Tap the avatar to try again.", "El micrófono no se inició. Toca el avatar para reintentarlo.")
            }
        }
    }
    
    enum CallNotice: Sendable, Equatable {
        case busy
        case agentSilent
        case voiceFailed
        case notHeard
        case agentFailed
        case sendFailed
        case noSession
        case unreachable
        case lost
        case ending
        case noAccess
        case signInRequired
        case callUnavailable
        
        public var status: String {
            switch self {
            case .busy: return tr("Occupé", "Busy", "Ocupado")
            case .agentSilent: return tr("Sans réponse", "No answer", "Sin respuesta")
            case .voiceFailed: return tr("Voix indisponible", "Voice unavailable", "Voz no disponible")
            case .notHeard: return tr("Pas compris", "Didn't catch that", "No entendido")
            case .agentFailed: return tr("Réponse impossible", "Couldn't answer", "Respuesta imposible")
            case .sendFailed: return tr("Non envoyé", "Not sent", "No enviado")
            case .noSession: return tr("Connexion impossible", "Couldn't connect", "Conexión imposible")
            case .unreachable: return tr("Pas de connexion au serveur", "No connection to the server", "Sin conexión con el servidor")
            case .lost: return tr("Liaison perdue", "Connection lost", "Conexión perdida")
            case .ending: return tr("Fin d'appel", "Ending call", "Fin de la llamada")
            case .noAccess: return tr("Accès refusé", "Access denied", "Acceso denegado")
            case .signInRequired: return tr("Connexion requise", "Sign-in required", "Inicio de sesión necesario")
            case .callUnavailable: return tr("Appel impossible", "Call unavailable", "Llamada imposible")
            }
        }
        
        public var hint: String? {
            switch self {
            case .busy: return tr("Je terminais autre chose. Peux-tu me repartager ton dernier message ?", "I was finishing something else. Could you share your last message again?", "Estaba terminando otra cosa. ¿Puedes repetirme tu último mensaje?")
            case .agentSilent: return tr("Petit souci. Peux-tu me repartager ton dernier message ?", "Small hiccup. Could you share your last message again?", "Un pequeño problema. ¿Puedes repetirme tu último mensaje?")
            case .voiceFailed: return tr("Petit problème de voix. Ma réponse s'est écrite mais n'a pas pu être dite à voix haute.", "Small voice problem. My answer was written but couldn't be spoken aloud.", "Un pequeño problema de voz. Mi respuesta se escribió pero no pudo decirse en voz alta.")
            case .notHeard: return tr("Je n'ai pas réussi à te transcrire. Répète, s'il te plaît.", "I couldn't transcribe you. Please say it again.", "No pude transcribirte. Repítelo, por favor.")
            case .agentFailed: return tr("Petit incident de mon côté. Peux-tu me repartager ton dernier message ?", "A small glitch on my side. Could you share your last message again?", "Un pequeño fallo por mi parte. ¿Puedes repetirme tu último mensaje?")
            case .sendFailed: return tr("Votre phrase n'est pas partie. Répétez-la.", "Your sentence wasn't sent. Please repeat it.", "Tu frase no se envió. Repítela.")
            case .noSession: return tr("L'appel n'a pas pu s'ouvrir. Rappelez.", "The call couldn't open. Call again.", "La llamada no pudo abrirse. Vuelve a llamar.")
            case .unreachable: return tr("Vérifiez votre connexion, puis rappelez.", "Check your connection, then call again.", "Revisa tu conexión y vuelve a llamar.")
            case .lost: return tr("La liaison est perdue. Rappelez pour reprendre.", "The connection was lost. Call again to resume.", "Se perdió la conexión. Vuelve a llamar para continuar.")
            case .ending: return nil
            case .noAccess: return tr("Ce compte n'a pas accès aux agents.", "This account has no access to the agents.", "Esta cuenta no tiene acceso a los agentes.")
            case .signInRequired: return tr("Connectez-vous pour reprendre l'appel.", "Sign in to resume the call.", "Inicia sesión para retomar la llamada.")
            case .callUnavailable: return tr("Je ne peux pas prendre l'appel pour le moment. Rappelle dans un instant.", "I can't take the call right now. Call again in a moment.", "No puedo atender la llamada ahora. Vuelve a llamar en un momento.")
            }
        }
        
        /// Can calling again help? Not without access, nor before signing in.
        public var allowsRedial: Bool {
            switch self {
            case .lost, .unreachable, .noSession, .callUnavailable: return true
            default: return false
            }
        }
        
        public init(serverError code: String) {
            switch code {
            case "busy": self = .busy
            case "turn_stalled": self = .agentSilent
            case "tts_failed": self = .voiceFailed
            case "asr_failed": self = .notHeard
            case "access_revoked": self = .noAccess
            case "no_slot", "worker_error", "launch_refused": self = .callUnavailable
            default: self = .agentFailed
            }
        }
        
        public var endsCall: Bool {
            switch self {
            case .noAccess, .signInRequired, .callUnavailable: return true
            default: return false
            }
        }
    }
    
    struct VisualInput: Sendable, Equatable {
        public var connection: Connection
        public var micMuted: Bool
        public var assistantSpeaking: Bool
        public var tooling: Bool
        public var introWaiting: Bool
        public var listening: Bool
        public var pushToTalk: Bool
        public var bargeIn: Bool
        public var bargeInArmed: Bool
        public var micFailure: MicFailure?
        public var sessionReady: Bool
        public var awaitingReply: Bool
        public var assistantAudible: Bool
        public var notice: CallNotice?
        public var reconnecting: Bool
        
        public init(connection: Connection = .connected, micMuted: Bool = false, assistantSpeaking: Bool = false,
                    tooling: Bool = false, introWaiting: Bool = false, listening: Bool = true,
                    pushToTalk: Bool = false, bargeIn: Bool = true, bargeInArmed: Bool = false,
                    micFailure: MicFailure? = nil, sessionReady: Bool = true, awaitingReply: Bool = false,
                    assistantAudible: Bool = false, notice: CallNotice? = nil, reconnecting: Bool = false) {
            self.connection = connection
            self.micMuted = micMuted
            self.assistantSpeaking = assistantSpeaking
            self.tooling = tooling
            self.introWaiting = introWaiting
            self.listening = listening
            self.pushToTalk = pushToTalk
            self.bargeIn = bargeIn
            self.bargeInArmed = bargeInArmed
            self.micFailure = micFailure
            self.sessionReady = sessionReady
            self.awaitingReply = awaitingReply
            self.assistantAudible = assistantAudible
            self.notice = notice
            self.reconnecting = reconnecting
        }
    }
    
    struct CallEnded: Sendable, Equatable {
        public let roomID: String
        public let duration: TimeInterval?
        public let reason: Reason
        public let notice: CallNotice?
        
        public enum Reason: Sendable, Equatable {
            case user
            case agent
        }
        
        public init(roomID: String, duration: TimeInterval?, reason: Reason, notice: CallNotice?) {
            self.roomID = roomID
            self.duration = duration
            self.reason = reason
            self.notice = notice
        }
    }
}
