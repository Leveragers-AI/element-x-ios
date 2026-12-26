import AVFoundation

/// Où sort la voix de l'agent.
enum AudioRoute: String, Sendable {
    case speaker, headphones, bluetooth, other
    
    init(_ port: AVAudioSession.Port?) {
        switch port {
        case .builtInSpeaker: self = .speaker
        case .headphones: self = .headphones
        case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE: self = .bluetooth
        default: self = .other
        }
    }
    
    static var current: AudioRoute {
        .init(AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType)
    }
}

/// Ce qu'on entend à un instant : le micro, ce que le haut-parleur joue, et le niveau à partir duquel le micro capte
/// quelqu'un d'autre que l'agent.
struct CrossLevels: Sendable, Equatable {
    var mic = 0.0
    var speaker = 0.0
    var threshold = 0.0
}

/// Une voix a croisé celle de l'agent. Des nombres, jamais de son ni de texte.
struct CrossTalk: Sendable, Equatable {
    enum Event: String, Sendable { case cut, dropped, held }
    
    var event: Event
    var levels: CrossLevels
    /// Parole entendue jusque-là dans la phrase, en ms.
    var ms: Int
    var route: AudioRoute
}

/// Quel niveau, au micro, est une voix qui coupe l'agent ?
///
/// Le micro entend aussi le haut-parleur, plus ou moins fort selon le volume et le téléphone. Ce rapport se mesure
/// pendant l'accueil, puis à chaque réponse ; sans mesure, la réponse en cours en donne une dès qu'elle est assez longue.
/// Une voix coupe quand le micro dépasse nettement ce que l'écho seul donnerait.
struct AgentCut {
    /// Ce que le micro a entendu des dernières réponses, rapporté à ce que le haut-parleur jouait.
    struct Measure: Sendable {
        private var heard: [(ratio: Double, seconds: Double)] = []
        
        /// Le quart le plus bas : une voix ne fait que monter le rapport, et devrait couvrir les trois quarts de ce que
        /// l'agent a dit pour compter. Un mot dit sur l'accueil s'efface donc avec les réponses suivantes.
        private(set) var echo: Double?
        
        mutating func add(_ ratio: Double, for seconds: Double) {
            heard.append((ratio, seconds))
        }
        
        mutating func add(_ answer: Measure) {
            heard += answer.heard
            var seconds = 0.0
            let start = heard.lastIndex {
                seconds += $0.seconds
                return seconds >= AgentCut.memory
            }
            heard.removeFirst(start ?? 0)
            echo = nil
            guard seconds >= AgentCut.measureMin else { return }
            let low = heard.map(\.ratio).sorted()[heard.count / 4]
            if low <= AgentCut.believable {
                echo = low
            }
        }
    }
    
    /// Deux fois le seuil d'une voix : au-dessus d'un souffle ou d'un froissement, en dessous d'une voix posée.
    static let floor = 0.04
    /// L'écho varie d'un instant à l'autre : il lui faut huit décibels de plus que sa mesure pour passer pour une voix.
    static let margin = 2.5
    /// Le micro entend le haut-parleur en retard, et la pièce résonne : on retient le plus fort de ce temps-là.
    static let echoTail = 0.3
    /// En dessous, le haut-parleur ne joue rien qui se mesure.
    static let audible = 0.02
    /// Le temps de voix de l'agent qu'il faut pour une mesure : une toux ne doit pas en décider.
    static let measureMin = 1.0
    /// Le volume se règle pendant un appel : seules comptent les dernières trente secondes de voix de l'agent.
    static let memory = 30.0
    /// Au-delà, même le quart le plus bas dit que le micro entend l'agent à peu près aussi fort qu'il joue : quelqu'un
    /// parlait, ou l'écho n'est pas annulé et rien ne le distingue d'une voix.
    static let believable = 0.75
    
    /// La règle sans mesure.
    let unmeasured: Double
    
    var route = AudioRoute.other {
        didSet {
            if route != oldValue {
                learn(on: oldValue)
            }
        }
    }
    
    /// Chaque sortie audio a la sienne.
    var measures: [AudioRoute: Measure] = [:]
    /// La réponse en cours, qui comptera une fois finie.
    private var answer = Measure()
    /// Son écho, tant qu'aucune mesure n'existe : l'accueil n'en laisse pas si la sortie audio change pendant qu'il joue.
    private var echoSoFar: Double?
    private var heard: [(at: Double, level: Double)] = []
    private var played: [(at: Double, level: Double)] = []
    /// Le plus fort de la réponse, quand l'heure de ses sons est perdue.
    private var undated: Double?
    
    init(unmeasured: Double) {
        self.unmeasured = unmeasured
    }
    
    private var echo: Double? {
        measures[route]?.echo ?? echoSoFar
    }
    
    /// Sait-on ce qui sépare une voix de l'écho ? Oui avec un casque, sinon après une mesure. Le Bluetooth se mesure
    /// aussi : iOS ne distingue pas des écouteurs, que le micro n'entend pas, d'une voiture ou d'une enceinte.
    var isKnown: Bool {
        route == .headphones || echo != nil
    }
    
    mutating func agentPlays(_ level: Double, at time: Double) {
        played.append((time, level))
        if let loudest = undated {
            undated = max(loudest, level)
        }
    }
    
    mutating func agentStops() {
        learn(on: route)
        played.removeAll()
        undated = nil
    }
    
    /// La sortie audio a changé pendant une réponse : la suite se joue en décalé. Jusqu'à la fin de cette réponse, son
    /// niveau le plus fort fait foi.
    mutating func loseTrackOfTime() {
        undated = [undated, played.map(\.level).max()].compactMap { $0 }.max()
    }
    
    mutating func hears(_ mic: Double, for seconds: Double, at now: Double) -> CrossLevels {
        played.removeAll { $0.at < now - Self.echoTail }
        let speaker = undated ?? played.reduce(0) { $1.at <= now ? max($0, $1.level) : $0 }
        if undated == nil {
            measure(mic: mic, speaker: speaker, for: seconds, at: now)
        }
        return CrossLevels(mic: mic, speaker: speaker, threshold: threshold(over: speaker))
    }
    
    private func threshold(over speaker: Double) -> Double {
        if route == .headphones {
            return Self.floor
        }
        guard let echo else { return unmeasured }
        // Jamais plus que ce que donnerait, par-dessus l'écho, une voix aussi forte que l'agent : elle coupe toujours.
        return max(Self.floor, min(Self.margin * echo, hypot(1, echo)) * speaker)
    }
    
    /// Le plus fort au micro rapporté au plus fort du haut-parleur, sur les mêmes derniers instants.
    private mutating func measure(mic: Double, speaker: Double, for seconds: Double, at now: Double) {
        heard.removeAll { $0.at < now - Self.echoTail }
        heard.append((now, mic))
        guard speaker >= Self.audible else { return }
        answer.add(heard.reduce(0) { max($0, $1.level) } / speaker, for: seconds)
        guard measures[route]?.echo == nil else { return }
        var soFar = Measure()
        soFar.add(answer)
        echoSoFar = soFar.echo
    }
    
    private mutating func learn(on route: AudioRoute) {
        measures[route, default: Measure()].add(answer)
        answer = Measure()
        echoSoFar = nil
        heard = []
    }
}
