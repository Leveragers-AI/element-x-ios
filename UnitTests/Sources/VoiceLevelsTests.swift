//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//
import AVFoundation
@testable import ElementX
import Testing

struct VoiceLevelsTests {
    @Test("Buffers of any size give one level for each eighth of a second, louder when the sound is")
    func appendBuffers() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        var levels = VoiceLevels()
        #expect(levels.values.isEmpty)
        
        // A second in buffers of 100 ms, as the microphone gives them.
        for amplitude: Float in [0, 0, 0, 0, 0, 0.05, 0.05, 0.05, 0.5, 0.5] {
            try levels.append(.sine(duration: 0.1, amplitude: amplitude, format: format))
        }
        
        #expect(levels.values.count == 8)
        #expect(levels.values.prefix(4).allSatisfy { $0 == 0 })
        #expect(levels.values[5] > 0.2)
        #expect(levels.values[7] > levels.values[5])
        #expect(levels.values.allSatisfy { (0...1).contains($0) })
    }
}
