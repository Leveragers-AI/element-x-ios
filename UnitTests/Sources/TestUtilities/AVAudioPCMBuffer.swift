//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//
import AVFoundation

extension AVAudioPCMBuffer {
    static func sine(duration: Double, amplitude: Float, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let frameCount = AVAudioFrameCount((duration * format.sampleRate).rounded())
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?.pointee else {
            throw CocoaError(.featureUnsupported)
        }
        buffer.frameLength = frameCount
        for frame in 0..<Int(frameCount) {
            samples[frame] = amplitude * Float(sin(2 * .pi * 440 * Double(frame) / format.sampleRate))
        }
        return buffer
    }
}
