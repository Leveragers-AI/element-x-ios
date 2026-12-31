//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Accelerate
import AVFoundation

/// How loud a recording is over time, from 0 (silence) to 1.
nonisolated struct VoiceLevels {
    static let perSecond = 8.0
    
    private(set) var values: [Float] = []
    
    private let silenceThreshold: Float = -50.0
    /// What was heard since the last level.
    private var sumOfSquares: Float = 0
    private var sampleCount = 0
    
    mutating func append(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?.pointee else { return }
        
        let samplesPerLevel = Int(buffer.format.sampleRate / Self.perSecond)
        let frameLength = Int(buffer.frameLength)
        var position = 0
        while position < frameLength {
            let count = min(samplesPerLevel - sampleCount, frameLength - position)
            var sum: Float = 0
            vDSP_svesq(samples + position, 1, &sum, vDSP_Length(count))
            sumOfSquares += sum
            sampleCount += count
            position += count
            
            if sampleCount == samplesPerLevel {
                values.append(level(meanSquare: sumOfSquares / Float(sampleCount)))
                sumOfSquares = 0
                sampleCount = 0
            }
        }
    }
    
    private func level(meanSquare: Float) -> Float {
        guard meanSquare > 0 else { return 0 }
        let decibels = 10 * log10(meanSquare)
        return min(max(1 - decibels / silenceThreshold, 0), 1)
    }
}
