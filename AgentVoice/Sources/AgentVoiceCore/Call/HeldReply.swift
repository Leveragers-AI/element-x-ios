import Foundation

/// Une réponse arrivée pendant que la personne avait la parole : son son attend, le temps de savoir si elle disait
/// quelque chose.
struct HeldReply {
    /// Une voix qui commence a ce temps pour s'installer ; sinon c'était un bruit.
    static let voiceWait = VoiceAudio.preexistingSpeechMin
    /// Une voix sans un seul mot reconnu.
    static let firstWordWait = 1.5
    /// Des mots, puis plus rien, alors que le micro entend toujours quelque chose : la rue. Plus long que le plafond de
    /// silence d'une phrase, pour qu'une pause ne compte pas.
    static let nextWordWait = 5.0
    
    /// Depuis quand la voix en cours est la seule raison d'attendre.
    private(set) var since: ContinuousClock.Instant
    var sound: [Data] = []
    /// Le serveur n'en enverra pas plus.
    var complete = false
    
    /// Plus personne n'a la parole, ou la voix qui la garde n'est qu'un bruit.
    mutating func canPlay(over voice: VoiceAudio.Voice, lastWordAt: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        // Une phrase est close : son texte tranchera, et une voix qui a repris entre-temps se jugera après lui.
        if voice.awaitsText {
            since = now
            return false
        }
        guard voice.speech > 0 else { return true }
        let waited = since.duration(to: now)
        if voice.speech < Self.voiceWait {
            return waited >= .seconds(Self.voiceWait)
        }
        guard let lastWordAt else { return waited >= .seconds(Self.firstWordWait) }
        return lastWordAt.duration(to: now) >= .seconds(Self.nextWordWait)
    }
}
