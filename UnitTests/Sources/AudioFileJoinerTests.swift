//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//
import AVFoundation
@testable import ElementX
import Foundation
import Testing

final class AudioFileJoinerTests {
    private let folder = URL.temporaryDirectory.appending(component: UUID().uuidString)
    private let sampleRate = 48000.0
    
    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    
    isolated deinit {
        try? FileManager.default.removeItem(at: folder)
    }
    
    @Test("Three parts make one file with all their sound, in order, up to the voice message that is sent")
    func joinThreeParts() throws {
        // Not whole numbers of AAC packets, as when pausing at any time.
        let durations = [1.3, 0.47, 2.011]
        let amplitudes: [Float] = [0.1, 0.8, 0.3]
        let parts = try zip(durations, amplitudes).enumerated().map { index, part in
            try makePart(name: "part-\(index)", duration: part.0, amplitude: part.1)
        }
        let joinedURL = folder.appending(component: "joined.m4a")
        
        try AudioFileJoiner.join(parts, into: makeFile(at: joinedURL))
        
        let expectedDuration = durations.reduce(0, +)
        let samples = try readSamples(at: joinedURL)
        #expect(abs(Double(samples.count) / sampleRate - expectedDuration) < 0.001)
        
        // The middle of each part has its own loudness.
        var start = 0.0
        for (duration, amplitude) in zip(durations, amplitudes) {
            #expect(abs(peak(of: samples, from: start + duration * 0.25, to: start + duration * 0.75) - amplitude) < 0.05)
            start += duration
        }
        
        // No silence where the parts meet: the sound is never away for longer than a few milliseconds.
        for joint in [durations[0], durations[0] + durations[1]] {
            for offset in stride(from: -0.03, to: 0.03, by: 0.01) {
                #expect(peak(of: samples, from: joint + offset, to: joint + offset + 0.01) > 0.05)
            }
        }
        
        let oggURL = folder.appending(component: "sent.ogg")
        let decodedURL = folder.appending(component: "decoded.m4a")
        try AudioConverter().convertToOpusOgg(sourceURL: joinedURL, destinationURL: oggURL)
        try AudioConverter().convertToMPEG4AAC(sourceURL: oggURL, destinationURL: decodedURL)
        let decodedFile = try AVAudioFile(forReading: decodedURL)
        #expect(abs(Double(decodedFile.length) / decodedFile.processingFormat.sampleRate - expectedDuration) < 0.1)
    }
    
    // MARK: - Helpers
    
    private func makeFile(at url: URL) throws -> AVAudioFile {
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                                                    AVSampleRateKey: Int(sampleRate),
                                                    AVEncoderBitRateKey: 128_000,
                                                    AVNumberOfChannelsKey: 1])
    }
    
    private func makePart(name: String, duration: Double, amplitude: Float) throws -> URL {
        let url = folder.appending(component: name + ".m4a")
        let file = try makeFile(at: url)
        try file.write(from: .sine(duration: duration, amplitude: amplitude, format: file.processingFormat))
        file.close()
        return url
    }
    
    private func readSamples(at url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        var samples: [Float] = []
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try samples.append(contentsOf: UnsafeBufferPointer(start: #require(buffer.floatChannelData).pointee, count: Int(buffer.frameLength)))
        }
        return samples
    }
    
    private func peak(of samples: [Float], from start: Double, to end: Double) -> Float {
        samples[Int(start * sampleRate)..<Int(end * sampleRate)].map(abs).max() ?? 0
    }
}
