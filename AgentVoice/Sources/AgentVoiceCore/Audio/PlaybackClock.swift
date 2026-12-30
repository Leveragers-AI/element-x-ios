/// Où en est le haut-parleur dans la voix de l'agent, en ms. Le système dit quand un tampon a fini de s'entendre ; entre
/// deux tampons, l'heure fait le reste, sans jamais dépasser celui qui joue : un son en retard retient la suite.
struct PlaybackClock {
    /// La durée des tampons qui restent à jouer, le premier étant en cours.
    private var scheduled: [Double] = []
    private var firstSince = 0.0
    private var done = 0.0
    
    /// Heures en secondes. `start` : quand ce tampon commencera, si rien ne joue avant lui.
    mutating func schedule(_ duration: Double, at start: Double) {
        if scheduled.isEmpty {
            firstSince = start
        }
        scheduled.append(duration)
    }
    
    mutating func firstEnded(at now: Double) {
        guard !scheduled.isEmpty else { return }
        done += scheduled.removeFirst()
        firstSince = now
    }
    
    /// Un son que le haut-parleur ne jouera pas : la suite garde sa place.
    mutating func skip(_ duration: Double) {
        done += duration
    }
    
    func heard(at now: Double) -> Double {
        guard let first = scheduled.first else { return done }
        return done + min(max(now - firstSince, 0) * 1000, first)
    }
}
