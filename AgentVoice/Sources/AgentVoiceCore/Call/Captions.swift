import Foundation

/// Un morceau du texte d'une réponse, et sa place dans le son de cette réponse, en ms.
struct CaptionPiece: Codable, Sendable, Equatable {
    var at: Double
    var text: String
    /// L'outil montré juste avant ce texte.
    var after: String?
}

/// Le texte de l'agent, montré quand le haut-parleur le dit : ni avant, ni si personne ne l'entend.
struct Captions {
    /// Le texte d'une même réponse, d'un outil à l'autre, tient dans une bulle.
    struct Block: Sendable, Equatable {
        var turn: Int?
        var after: String?
    }
    
    struct Caption: Sendable, Equatable {
        var at: Double
        var text: String
        var block: Block
    }
    
    /// Dans l'ordre où il se dira.
    private var waiting: [Caption] = []
    /// La dernière réponse commencée, et où son son commence dans ce que joue le haut-parleur.
    private var reply: (turn: Int?, start: Double)?
    /// Plus rien ne joue : ce qui arrive encore ne se dira pas, et se lit.
    private var isSilent = false
    
    var isEmpty: Bool {
        waiting.isEmpty
    }
    
    /// Une réponse va se dire, derrière `start` ms de son déjà reçues.
    mutating func begin(turn: Int?, after start: Double) {
        reply = (turn, start)
        isSilent = false
    }
    
    /// Rend ce qui se montre aussitôt. Le texte d'une réponse qu'on n'écoute plus ne se montre pas.
    mutating func receive(_ pieces: [CaptionPiece], turn: Int?) -> [Caption] {
        guard let reply, reply.turn == turn else { return [] }
        waiting += pieces.map { Caption(at: reply.start + $0.at, text: $0.text, block: Block(turn: turn, after: $0.after)) }
        return isSilent ? finish() : []
    }
    
    /// Ce qui se dit maintenant que `heard` ms sont sorties du haut-parleur.
    mutating func take(heard: Double) -> [Caption] {
        let count = waiting.firstIndex { $0.at >= heard } ?? waiting.count
        defer { waiting.removeFirst(count) }
        return Array(waiting.prefix(count))
    }
    
    /// Le son est fini : tout ce qui restait se montre.
    mutating func finish() -> [Caption] {
        defer { waiting = [] }
        isSilent = true
        return waiting
    }
    
    /// La réponse est coupée, ou jetée : ce qu'il en restait ne se dira pas.
    mutating func drop() {
        waiting = []
        reply = nil
    }
}
