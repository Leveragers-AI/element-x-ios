//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation

/// Puts the parts of a paused recording back together.
nonisolated enum AudioFileJoiner {
    /// Writes the parts one after the other. They must have the sample rate and the channels of the destination.
    static func join(_ parts: [URL], into destination: AVAudioFile) throws {
        for part in parts {
            let file = try AVAudioFile(forReading: part)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000) else {
                throw AudioRecorderError.unsupportedAudioFormat
            }
            
            while file.framePosition < file.length {
                try file.read(into: buffer)
                guard buffer.frameLength > 0 else { break }
                try destination.write(from: buffer)
            }
        }
        destination.close()
    }
}
