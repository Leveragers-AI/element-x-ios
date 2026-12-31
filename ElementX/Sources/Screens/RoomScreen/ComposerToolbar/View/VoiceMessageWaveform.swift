//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The sound of a voice message in the composer, as on the desktop: one bar per level, a dot for silence.
nonisolated struct VoiceMessageWaveform: Shape {
    enum Content {
        /// What is being recorded, up to the given time. It comes in on the right and goes left.
        case live(time: TimeInterval)
        /// The whole recording.
        case whole
    }
    
    struct Bar: Equatable {
        /// Its middle, from the left.
        let x: CGFloat
        let level: Float
    }
    
    static let barWidth: CGFloat = 3
    static let barStep: CGFloat = 5
    
    let levels: [Float]
    let content: Content
    
    func path(in rect: CGRect) -> Path {
        Path { path in
            for bar in bars(width: rect.width) {
                let height = Self.barWidth + CGFloat(bar.level) * (rect.height - Self.barWidth)
                path.addRoundedRect(in: CGRect(x: rect.minX + bar.x - Self.barWidth / 2, y: rect.midY - height / 2, width: Self.barWidth, height: height),
                                    cornerSize: CGSize(width: Self.barWidth / 2, height: Self.barWidth / 2))
            }
        }
    }
    
    func bars(width: CGFloat) -> [Bar] {
        switch content {
        case .live(let time): liveBars(width: width, time: time)
        case .whole: wholeBars(width: width)
        }
    }
    
    private func liveBars(width: CGFloat, time: TimeInterval) -> [Bar] {
        let position = time * VoiceLevels.perSecond
        var bars: [Bar] = []
        var index = min(Int(position), levels.count) - 1
        while true {
            let x = width - Self.barWidth / 2 - (position - Double(index + 1)) * Self.barStep
            guard x >= Self.barWidth / 2 else { return bars.reversed() }
            // Dots before the beginning, so the line is whole from the start.
            bars.append(Bar(x: x, level: index < 0 ? 0 : levels[index]))
            index -= 1
        }
    }
    
    private func wholeBars(width: CGFloat) -> [Bar] {
        let count = Int((width + Self.barStep - Self.barWidth) / Self.barStep)
        guard count > 1, !levels.isEmpty else { return [] }
        
        let step = (width - Self.barWidth) / CGFloat(count - 1)
        let levelsPerBar = Double(levels.count) / Double(count)
        return (0..<count).map { index in
            Bar(x: Self.barWidth / 2 + CGFloat(index) * step,
                level: level(from: Double(index) * levelsPerBar, to: Double(index + 1) * levelsPerBar))
        }
    }
    
    private func level(from start: Double, to end: Double) -> Float {
        guard end - start < 1 else {
            return levels[Int(start)..<min(Int(end.rounded(.up)), levels.count)].max() ?? 0
        }
        // A recording shorter than the line: from one level to the next.
        let position = min(max((start + end) / 2 - 0.5, 0), Double(levels.count - 1))
        let before = levels[Int(position)]
        let after = levels[min(Int(position) + 1, levels.count - 1)]
        return before + (after - before) * Float(position.truncatingRemainder(dividingBy: 1))
    }
}

extension VoiceMessageWaveform {
    static let height: CGFloat = 28
    
    static var mockLevels: [Float] {
        (0..<80).map { abs(sin(Float($0) * 0.45) * cos(Float($0) * 0.11)) }
    }
}

/// The waveform of a voice message being recorded.
struct LiveVoiceMessageWaveform: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    let levels: [Float]
    let time: TimeInterval
    
    var body: some View {
        VoiceMessageWaveform(levels: levels, content: .live(time: reduceMotion ? Double(levels.count) / VoiceLevels.perSecond : time))
            .fill(.compound.iconTertiary)
            .frame(height: VoiceMessageWaveform.height)
            .accessibilityHidden(true)
    }
}

/// The waveform of a recorded voice message. Touching it anywhere plays the message from there.
struct RecordedVoiceMessageWaveform: View {
    let levels: [Float]
    let progress: Double
    let onSeek: (Double) -> Void
    let onScrubbing: (Bool) -> Void
    
    @GestureState private var isTouched = false
    @State private var isScrubbing = false
    
    private let cursorSize: CGFloat = 10
    
    var body: some View {
        GeometryReader { geometry in
            let playedWidth = geometry.size.width * progress
            let waveform = VoiceMessageWaveform(levels: levels, content: .whole)
            
            waveform
                .fill(.compound.iconTertiary)
                .overlay {
                    waveform
                        .fill(.compound.bgActionPrimaryRest)
                        .mask(alignment: .leading) { Rectangle().frame(width: playedWidth) }
                }
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(.compound.bgActionPrimaryRest)
                        .frame(width: cursorSize, height: cursorSize)
                        .offset(x: playedWidth - cursorSize / 2)
                        .opacity(progress > 0 ? 1 : 0)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($isTouched) { _, isTouched, _ in isTouched = true }
                    .onChanged { gesture in
                        if !isScrubbing {
                            isScrubbing = true
                            onScrubbing(true)
                        }
                        onSeek(min(max(gesture.location.x / geometry.size.width, 0), 1))
                    }
                    .onEnded { _ in endScrubbing() })
        }
        .frame(height: VoiceMessageWaveform.height)
        // A recording goes from left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: isTouched) { _, isTouched in
            // The gesture doesn't end when the system cancels it.
            if !isTouched {
                endScrubbing()
            }
        }
    }
    
    private func endScrubbing() {
        guard isScrubbing else { return }
        isScrubbing = false
        onScrubbing(false)
    }
}

// MARK: - Previews

struct VoiceMessageWaveform_Previews: PreviewProvider {
    static let levels = VoiceMessageWaveform.mockLevels
    
    static var previews: some View {
        VStack(spacing: 16) {
            LiveVoiceMessageWaveform(levels: Array(levels.prefix(12)), time: 1.5)
            LiveVoiceMessageWaveform(levels: levels, time: 10)
            RecordedVoiceMessageWaveform(levels: levels, progress: 0) { _ in } onScrubbing: { _ in }
            RecordedVoiceMessageWaveform(levels: levels, progress: 0.4) { _ in } onScrubbing: { _ in }
        }
        .padding()
    }
}
