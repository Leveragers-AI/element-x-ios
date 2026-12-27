import AVFoundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "audio")

/// La voix de l'agent telle que le serveur l'envoie (`reply_start` en dit le format), rendue en PCM 24 kHz 16-bit mono.
///
/// En Opus, une trame porte des paquets entiers de 20 ms, chacun précédé de sa longueur (16 bits, octet faible d'abord).
final class ReplyDecoder {
    private static let rate = 24000.0
    private static let packetFrames: AVAudioFrameCount = 480
    private static let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
    
    let format: ReplyAudioFormat
    private let opus: (converter: AVAudioConverter, format: AVAudioFormat)?
    
    /// Vrai sur tous les iPhone connus. Sinon la voix est demandée en PCM : la recevoir illisible rendrait l'agent muet.
    static let readsOpus = ReplyDecoder(ReplyAudioFormat(format: "opus", rate: Int(rate), channels: 1)).opus != nil
    
    init(_ format: ReplyAudioFormat) {
        self.format = format
        var description = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                                      mBytesPerPacket: 0, mFramesPerPacket: Self.packetFrames, mBytesPerFrame: 0,
                                                      mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        opus = format == .pcm ? nil : AVAudioFormat(streamDescription: &description).flatMap { input in
            AVAudioConverter(from: input, to: Self.pcm).map { ($0, input) }
        }
    }
    
    func decode(_ frame: Data) -> Data {
        guard format != .pcm else { return frame }
        guard format.format == "opus", let opus else {
            log.error("voix de l'agent illisible : format \(self.format.format, privacy: .public)")
            return Data()
        }
        var sound = Data()
        var rest = frame
        while rest.count >= 2 {
            let size = Int(rest[rest.startIndex]) | Int(rest[rest.startIndex + 1]) << 8
            rest = rest.dropFirst(2)
            guard size > 0, size <= rest.count else {
                log.error("voix de l'agent illisible : paquet de \(size, privacy: .public) octets, \(rest.count, privacy: .public) reçus")
                break
            }
            sound.append(decode(packet: rest.prefix(size), with: opus.converter, format: opus.format))
            rest = rest.dropFirst(size)
        }
        return sound
    }
    
    private func decode(packet: Data, with converter: AVAudioConverter, format: AVAudioFormat) -> Data {
        let input = AVAudioCompressedBuffer(format: format, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.copyBytes(to: input.data.assumingMemoryBound(to: UInt8.self), count: packet.count)
        input.byteLength = UInt32(packet.count)
        input.packetCount = 1
        input.packetDescriptions![0] = .init(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.pcm, frameCapacity: Self.packetFrames) else { return Data() }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow; return nil
            }
            given = true
            status.pointee = .haveData
            return input
        }
        if let error {
            log.error("voix de l'agent illisible : \(error.localizedDescription, privacy: .public)")
        }
        return Data(bytes: output.int16ChannelData![0], count: Int(output.frameLength) * 2)
    }
}
