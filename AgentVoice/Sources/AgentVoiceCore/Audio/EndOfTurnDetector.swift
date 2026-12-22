import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "end-of-turn")

final class EndOfTurnDetector: @unchecked Sendable {
    private let url: URL
    private let token: @Sendable () async -> String?
    private let timeout: TimeInterval = 3.0
    
    init(url: URL, token: @escaping @Sendable () async -> String?) {
        self.url = url
        self.token = token
        log.info("Fin de tour — endpoint=\(url.path, privacy: .public)")
    }
    
    func endOfTurnProbability(int16 pcm: [Int16]) async -> Float? {
        let maxSamples = 8 * 16000
        let start = max(0, pcm.count - maxSamples)
        let n = pcm.count - start
        var body = Data(count: n * 2)
        body.withUnsafeMutableBytes { dst in
            pcm.withUnsafeBufferPointer { src in
                let s = (src.baseAddress! + start)
                dst.baseAddress!.copyMemory(from: UnsafeRawPointer(s), byteCount: n * 2)
            }
        }
        
        guard let token = await token() else { return nil }
        
        var req = VoiceHTTP.authorizedRequest(url, token: token, method: "POST", timeout: timeout)
        req.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
        req.httpBody = body
        
        let t0 = Date()
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            if http.statusCode == 503 {
                log.error("EOU: 503 — indisponible")
                return nil
            }
            if http.statusCode != 200 {
                log.error("EOU: HTTP \(http.statusCode, privacy: .public)")
                return nil
            }
            let r = try JSONDecoder().decode(EOUResponse.self, from: data)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log.info("EOU prob=\(r.prob, privacy: .public) finalize=\(r.finalize, privacy: .public) total=\(ms)ms")
            return Float(r.prob)
        } catch {
            log.error("EOU: appel KO (\(error.localizedDescription, privacy: .public))")
            return nil
        }
    }
    
    private struct EOUResponse: Decodable {
        let prob: Double
        let finalize: Bool
        let ms: Int
    }
}
