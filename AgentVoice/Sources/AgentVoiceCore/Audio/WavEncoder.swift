import Foundation

enum WavEncoder {
    static func wav(fromInt16 samples: [Int16], sampleRate: Int = 16000) -> Data {
        let channels = 1
        let bitsPerSample = 16
        let byteRate = sampleRate * channels * bitsPerSample / 8
        let blockAlign = channels * bitsPerSample / 8
        let dataBytes = samples.count * 2
        
        var d = Data(capacity: 44 + dataBytes)
        func str(_ s: String) {
            d.append(contentsOf: s.utf8)
        }
        func u32(_ v: UInt32) {
            var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        func u16(_ v: UInt16) {
            var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) }
        }
        
        str("RIFF"); u32(UInt32(36 + dataBytes)); str("WAVE")
        str("fmt "); u32(16); u16(1); u16(UInt16(channels))
        u32(UInt32(sampleRate)); u32(UInt32(byteRate)); u16(UInt16(blockAlign)); u16(UInt16(bitsPerSample))
        str("data"); u32(UInt32(dataBytes))
        samples.withUnsafeBytes { raw in
            d.append(contentsOf: raw)
        }
        return d
    }
}
