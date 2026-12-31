//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//
@testable import ElementX
import Foundation
import Testing

struct VoiceMessageWaveformTests {
    private let width: CGFloat = 103
    
    @Test("A recording that starts fills the line with dots, its last level on the right")
    func liveStart() {
        let bars = VoiceMessageWaveform(levels: [0.5, 1], content: .live(time: 0.25)).bars(width: width)
        #expect(bars.count == 21)
        #expect(bars.last == .init(x: 101.5, level: 1))
        #expect(bars.dropLast().last?.level == 0.5)
        #expect(bars.dropLast(2).allSatisfy { $0.level == 0 })
    }
    
    @Test("The bars go left between two levels")
    func liveBetweenLevels() {
        let bars = VoiceMessageWaveform(levels: [0.5, 1], content: .live(time: 0.3125)).bars(width: width)
        #expect(bars.last == .init(x: 99, level: 1))
    }
    
    @Test("The whole recording takes the whole line, short or long", arguments: [1, 5, 21, 1000])
    func whole(levelCount: Int) {
        var levels = [Float](repeating: 0.2, count: levelCount)
        levels[levelCount - 1] = 0.9
        let bars = VoiceMessageWaveform(levels: levels, content: .whole).bars(width: width)
        #expect(bars.count == 21)
        #expect(bars.first?.x == 1.5)
        #expect(bars.last?.x == 101.5)
        #expect(bars.last?.level == 0.9)
    }
    
    @Test("Nothing is drawn without any room or any level")
    func nothingToDraw() {
        #expect(VoiceMessageWaveform(levels: [], content: .whole).bars(width: width).isEmpty)
        #expect(VoiceMessageWaveform(levels: [1], content: .whole).bars(width: 0).isEmpty)
        #expect(VoiceMessageWaveform(levels: [1], content: .live(time: 1)).bars(width: 0).isEmpty)
    }
}
