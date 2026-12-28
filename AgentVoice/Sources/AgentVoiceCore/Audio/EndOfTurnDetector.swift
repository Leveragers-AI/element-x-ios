import CoreML
import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "end-of-turn")

/// La probabilité que la phrase soit finie, d'après le ton des dernières secondes. Rien ne quitte l'iPhone.
///
/// Smart Turn v3.2 (Daily, BSD-2, `smart_turn-LICENSE.txt`), converti en Core ML par
/// `huggingface.co/aufklarer/Smart-Turn-v3.2-CoreML`, révision 75f0697.
final class EndOfTurnDetector: Sendable {
    static let window = 8 * 16000
    
    private let model = OSAllocatedUnfairLock<MLModel?>(uncheckedState: nil)
    /// Finie quand le modèle est prêt, ou qu'il ne le sera pas.
    let loading: Task<Void, Never>
    
    init(url: URL? = Bundle.module.url(forResource: "smart_turn", withExtension: "mlmodelc")) {
        loading = Task.detached(priority: .userInitiated) { [model] in
            let configuration = MLModelConfiguration()
            // Pour la puce neuronale, le système compile d'abord le modèle : cela a pris 112 s sur un Mac.
            configuration.computeUnits = .cpuOnly
            let start = ContinuousClock.now
            do {
                guard let url else { throw CocoaError(.fileNoSuchFile) }
                let loaded = try MLModel(contentsOf: url, configuration: configuration)
                model.withLockUnchecked { $0 = loaded }
                log.info("détecteur prêt en \(start.duration(to: .now).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            } catch {
                log.error("détecteur absent : \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    
    /// `nil` tant que le modèle n'est pas prêt : la phrase part alors au bout d'un silence.
    func endOfTurnProbability(int16 pcm: [Int16]) async -> Float? {
        guard let model = model.withLockUnchecked({ $0 }) else { return nil }
        do {
            let start = ContinuousClock.now
            let input = try MLDictionaryFeatureProvider(dictionary: ["audio": Self.input(pcm)])
            guard let probability = try await model.prediction(from: input).featureValue(for: "probability")?.multiArrayValue?[0].floatValue else { return nil }
            log.info("fin de tour : p=\(probability, privacy: .public) en \(start.duration(to: .now).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
            return probability
        } catch {
            log.error("fin de tour : \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
    
    /// Les huit dernières secondes ; une phrase plus courte finit la fenêtre, le début reste muet.
    static func input(_ pcm: [Int16]) throws -> MLMultiArray {
        let heard = pcm.suffix(window)
        let input = try MLMultiArray(shape: [1, NSNumber(value: window)], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float32.self) { samples, _ in
            let silence = window - heard.count
            samples[..<silence].update(repeating: 0)
            for (i, sample) in heard.enumerated() {
                samples[silence + i] = Float32(sample) / 32768
            }
        }
        return input
    }
}
