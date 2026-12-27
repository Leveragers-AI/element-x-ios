import CryptoKit
import Foundation

/// What the phone and Voice write to each other in Matrix device messages. Both sides number their messages from 0.
enum MatrixVoiceMessages {
    static let maximumSize = 40000
    static let maximumFrames = 200
    
    /// The bytes of a body or of a sound that go in one frame: a third longer in base64, they still leave room for the rest.
    static let pieceSize = 27000
    
    /// From the phone, encrypted by the Matrix session.
    struct Outgoing: Encodable {
        let v = 1
        let s: String
        let n: Int
        /// Only in the first message.
        let key: Data?
        let device: String
        var f: [OutgoingFrame] = []
    }
    
    struct OutgoingFrame: Encodable {
        enum Kind: String, Encodable { case req, open, text, data, close }
        
        let t: Kind
        let id: Int
        var m: String?
        var p: String?
        var a: String?
        var b: String?
        var d: String?
        /// The same message goes on in the next frame.
        var more: Bool?
    }
    
    /// From Voice: sealed with the key of the session, or `gone` when Voice doesn't know the session.
    struct Incoming: Decodable {
        let v: Int
        let s: String
        let n: Int?
        let x: Data?
        let gone: Bool?
    }
    
    struct IncomingFrame: Decodable, Equatable {
        let t: String
        let id: Int
        /// An HTTP status, or the code of a closed WebSocket.
        var c: Int?
        var len: Int?
        var more: Bool?
    }
    
    typealias OpenedFrame = (frame: IncomingFrame, bytes: Data)
    
    static func encoded(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(value)) ?? Data() // Texts and numbers always encode
    }
    
    /// These bytes in base64, cut for as many frames as they need.
    static func pieces(of data: Data) -> [(base64: String, more: Bool?)] {
        guard !data.isEmpty else { return [("", nil)] }
        return stride(from: 0, to: data.count, by: pieceSize).map { start in
            let piece = data.dropFirst(start).prefix(pieceSize)
            return (piece.base64EncodedString(), start + pieceSize < data.count ? true : nil)
        }
    }
    
    /// The frames of a sealed message, which starts with its nonce, each with its bytes. The number of the message is part of the seal.
    static func open(_ sealed: Data, key: SymmetricKey, session: String, number: Int) throws -> [OpenedFrame] {
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: Data("\(session):\(number)".utf8))
        
        var rest = plain[...]
        func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= rest.count else { throw CocoaError(.coderReadCorrupt) }
            defer { rest = rest.dropFirst(count) }
            return Data(rest.prefix(count))
        }
        let listSize = try take(4).reduce(0) { $0 << 8 | Int($1) }
        return try JSONDecoder().decode([IncomingFrame].self, from: take(listSize)).map { try ($0, take($0.len ?? 0)) }
    }
}
