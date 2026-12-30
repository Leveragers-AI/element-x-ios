import Foundation

/// Les derniers instants d'une phrase. Passé la limite, c'est le début qui part : la fin d'une phrase se juge sur ce
/// qui vient d'être dit.
struct RecentSound {
    let limit: Int
    private(set) var samples: [Int16] = []
    
    mutating func append(_ new: [Int16]) {
        samples.append(contentsOf: new)
        if samples.count > limit {
            samples.removeFirst(samples.count - limit)
        }
    }
    
    mutating func removeAll() {
        samples.removeAll(keepingCapacity: true)
    }
}

/// Le silence qu'une phrase jugée finie attend avant de partir : plus on parle depuis longtemps, plus une pause peut
/// n'être qu'une pause.
enum TurnPatience {
    static func silence(afterSpeaking speech: Double) -> Double {
        let share = min(max((speech - 5) / (30 - 5), 0), 1)
        return 0.4 + share * (2.0 - 0.4)
    }
}

/// Ce qu'une transcription a donné. Un échec ne dit pas que la personne n'a rien dit.
enum Transcription: Sendable, Equatable {
    case words(String), nothing, failed
}

/// Le texte d'une phrase au fil de la transcription : ce qui est définitif, puis l'hypothèse en cours.
struct SpokenText {
    private(set) var segment = 0
    private var finalized = ""
    private var volatile = ""
    private var failed = false
    
    var shown: String {
        finalized + volatile
    }
    
    /// Le dernier mot entendu est celui que la suite corrige : sans lui, ce qui reste ne bouge presque plus.
    static func settled(_ heard: String) -> String {
        heard.split(whereSeparator: \.isWhitespace).dropLast().joined(separator: " ")
    }
    
    /// Rien de ce qui a été montré ne se perd : l'hypothèse compte tant que son texte définitif n'est pas arrivé.
    var outcome: Transcription {
        let text = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty else { return .words(text) }
        return failed ? .failed : .nothing
    }
    
    /// Une phrase commence, ou finit ; rend le numéro que ses résultats doivent porter.
    @discardableResult
    mutating func restart() -> Int {
        self = SpokenText(segment: segment + 1)
        return segment
    }
    
    mutating func fail(of segment: Int) {
        if segment == self.segment {
            failed = true
        }
    }
    
    /// Les résultats en retard d'une phrase précédente ne comptent pas.
    mutating func receive(_ chunk: String, isFinal: Bool, of segment: Int) {
        guard segment == self.segment else { return }
        // Un résultat vide n'efface pas des mots déjà montrés.
        guard !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if isFinal {
            finalized += chunk
            volatile = ""
        } else {
            volatile = chunk
        }
    }
}
