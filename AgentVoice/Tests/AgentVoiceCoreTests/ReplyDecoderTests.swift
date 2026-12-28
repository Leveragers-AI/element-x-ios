@testable import AgentVoiceCore
import XCTest

/// De l'Opus comme la voix de l'agent : 0,4 s d'un la (440 Hz).
final class ReplyDecoderTests: XCTestCase {
    private static let opus = ReplyAudioFormat(format: "opus", rate: 24000, channels: 1)
    private static let frames = [
        "cABoglsDbJ6ZrAAACjSnrGDWLuBuaTB2WnSS5rJ8636RmGpW4vXmsYkSeObU9oxcVB+J44r1mlCs8Llq2pvLv37YVnHkfFL/QajoqfLo3Yy8Fs86xfaoLejwnzyhNvLhrwaMnjxQoTJ/" +
            "JCfiXtVoMPCYSwBooz/3rJUA76bNlCnn1QzWBnfWRJrBfa26QZqH9MGNpfwFbskbt+2yZpEICKE5AzibDiIigB2HQzXNkWXTKr+9TWjyQC+aiIj8A09NAGibo191nPxLOUZBVlmm5/8n" +
            "tiUAY6PyOWmwAxZcWdLg+qpxBMUZYeE8oquE34AfnmxtlE4DJiJUD43O7/zhbjDx6q8Kqxq1XP3QGW+VVABom6Nfcy3SMTEkPf1U/pXWPqgPt4ck74zoNwg09wTrVVTz1N3oN/Idfolf" +
            "e/k3shKq4WaGp2m9sUx0xF6PzoS0P5hHHJBNVT/xPhIDJTsSZDq9lYxUAGibo19zLdIxMr4XZSrjBrgU7pBPQkJ9fBE3CDserjTEIjBzcCoPaqbfZXlF/GBZbZaUEpgQ2wDxB2DqtLTF" +
            "3Lk9s+P1pKzCRhe+r9SLdx4T7byKFQ==",
        "UgBom6NfdZz8S1RpIExmBrMIkxowLORNZn3qY6YjeG68fGP4+S9L8Z6pjxTRZrXQpmQTlMKnaDy8D66uTl6ko2fN0UxnBD1uWt7nIu9hcAkQRSkVUABom6Nfcy3SMTKsYktK7tR9pB2K" +
            "fdcexmEwhHs8G4+HjM3Uf0wfA0l0MG/I8tw0n9x9Dpqg3ynyxWXUxji1PyoiQI/amtCqWq/sL5qIiPwDVFQAaJujX3Mt0jNVHHBJUUNNIctLCqCBeP2VioTfqigIT4CN8M7Izc5oI6DC" +
            "TILjcFsrz/pkdJAaoPnVLcxPqKg/FBCQg7W4yAj1V4VVjVoYmbnHqk3VTwBom6Nfcy3SMTEkiO5os34UC5H03CqCu8Es/k0LNtvCYRu0HbruQAXk12OIm8yzaWqTInLQylv6QWv2uS1m" +
            "8l3HPcqiAyU/E+FsSZjVPZWMUgBom6Nfcy3SMTOzJ8mUf/1Ecdpi9jKcGG+hgXesBEZ67pA8Wv97K4csWn7JiRtboflFl8Rj+J6pTjSn7PJ/V04AZthDZswfqRbC99au3+5FB9tVTQBo" +
            "m6NfdZz8SQ2Ij2s+R+D4c1InhObOlAPKokXZtrVxCeCOP6ul5wEu2B2dhW0cY2GibeGwVjXR5p6FtPzOwHIet05ksutcLOYt7dGNFVEAaJujX3Mt0i3PTu/glZRiwVxu6+xnek0ImSd5" +
            "R9UyIjfJ0moZ+8Vrvux2zB5gjCZAHAUw/l8apHvmkss9jyLgHEXS0yq/vU1o8kAvmoiI/ANUVQBom6Nfcy3SM1UclN51I0tLLmqQgffiFkbDh4fBe/H3T4LFNoQTXVENPIgJVord+2BH" +
            "quizpsQsXwfNmlQ6/R8U+dNMrDaj07j1V4VVjVoYmbnHqk3VUABom6Nfcy3SLc035yclwxGTdhZ0Pgashhr8MqJYljAOhVUjAdHH7fWQUH9uqkjRkprni8gO55MG7thFjJFWScN8BVUp" +
            "/4nwkBkpHZyJ6/6SDEkAaJujX3Mt0i2ec+7bo7h+pOtJkAcIF0WdiLzvhqpSB0k2BMSAWV/+IGLiAny0IkHG7uK9mlvuh06ycJHISNtEZuzCrt/j7byKFU8AaJujX3Wc/EtTQe85pSD7" +
            "CADpPTeAOfy7W9ZNzN2nM4lNhnuyKkbRxhhXF3edjUuqUu5gwONVyQzMy13MraIQ6KHrc61ws5kszmLZEEUpFVYAaJujX3Mt0i3PZyS8JRI3Z+N3RS5RIRKhuTurOmCR1RYLoX7fMdJi" +
            "OnTNdeonLf2slijHulMk+RIZz3fsZ8NYW1bB/C4tS7/mmVX96mtHkg5DAiITL5R9AGibo19zLdIzOkZB3LP3wSWOhmil5nwZOBzF3bgS765MYWG2YOhBcCLBbGzXQG4dZwOrJujZt1nF" +
            "56dMOchwBwHbfScyCnkCQD+48eqvCqsatVz9gj6A1WMMwNIoAmgL6lS8c4sLSYYnYxZ/5hpfCYj26llk5IxNWlkOBhq6WADYrKZZhQk0zF9jdKq471s7bBraNv2Tp4qAYAOpg46uUn95" +
            "GoJljxx5UNbosghO6JNVIOU6/EF6cTcGUEignZiNk6rVh7jZYPbBi8fHWlKXc1sSjYJlm6+uVgDYsE6b49crNkPIAqW9DRLkhU06O5Bjtbw3xciuBT0otxxSx48qAk5t1iGwqVvGd5uX" +
            "BEByAXfwr+c9MuBq5cieeVrhG1LOfcrKhML++9yLO8Pkmiorrg==",
        "hQDYtUA4krrCA76z0QwDcPyJR/KgslVC039HALop7lpO78xfMTszwNXn0Ev2HsV9Ysi1biN5m2L+EdZK/Zxd5Y8TvwBcDLciO5zVehX9tkcAALu8vvKk5vgsI6Jr3bMWyruvEhAAb7n4" +
            "K/s7sE51MbgX+U8I0rUhwmUAjtJ6UZYfkUQP5xDs"
    ].map { Data(base64Encoded: $0)! }
    
    private func samples(_ sound: Data) -> [Int16] {
        sound.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
    }
    
    /// La force de cette note dans le son, de 0 à 1.
    private func strength(of hertz: Double, in samples: ArraySlice<Int16>) -> Double {
        var sine = 0.0, cosine = 0.0, power = 0.0
        for (i, sample) in samples.enumerated() {
            let angle = 2 * Double.pi * hertz * Double(i) / 24000
            sine += Double(sample) * sin(angle)
            cosine += Double(sample) * cos(angle)
            power += Double(sample) * Double(sample)
        }
        return power == 0 ? 0 : 2 * (sine * sine + cosine * cosine) / (power * Double(samples.count))
    }
    
    func testWhatTheServerCompressedIsHeardWhole() {
        let decoder = ReplyDecoder(Self.opus)
        let parts = Self.frames.map { samples(decoder.decode($0)) }
        // Chaque trame rend tout de suite ce qu'elle porte : rien n'attend la suivante. Le système retire 2,5 ms de silence au début.
        for (part, frame) in zip(parts, Self.frames) {
            XCTAssertEqual(Double(part.count), Double(packets(frame) * 480), accuracy: 60)
        }
        let sound = parts.flatMap(\.self)
        XCTAssertGreaterThanOrEqual(sound.count, 9600 + 156 - 60)
        XCTAssertGreaterThan(strength(of: 440, in: sound[600..<9600]), 0.95)
        let loudest = sound[600..<9600].map { abs(Int($0)) }.max() ?? 0
        XCTAssertEqual(Double(loudest), 8000, accuracy: 1200)
    }
    
    private func packets(_ frame: Data) -> Int {
        var count = 0, at = 0
        while at < frame.count {
            at += 2 + (Int(frame[at]) | Int(frame[at + 1]) << 8)
            count += 1
        }
        return count
    }
    
    func testAnUncompressedVoiceIsLeftAlone() {
        XCTAssertEqual(ReplyDecoder(.pcm).decode(Self.frames[0]), Self.frames[0])
    }
    
    func testAnUnreadableFrameIsSilent() {
        let decoder = ReplyDecoder(Self.opus)
        XCTAssertEqual(decoder.decode(Data([200, 0, 1, 2])), Data(), "cut short")
        XCTAssertEqual(decoder.decode(Data([1])), Data())
        XCTAssertEqual(decoder.decode(Data([0, 0, 1, 2])), Data())
        // Un morceau d'une autre donnée ne commence pas à zéro.
        XCTAssertGreaterThan(decoder.decode((Data([9]) + Self.frames[0]).dropFirst()).count, 0)
    }
}
