@testable import AgentVoiceCore
import XCTest

/// Le vrai modèle, tel qu'il part dans l'app.
final class EndOfTurnDetectorTests: XCTestCase {
    func testTheModelInTheAppAnswers() async throws {
        let detector = EndOfTurnDetector()
        await detector.loading.value
        let quiet = await detector.endOfTurnProbability(int16: [Int16](repeating: 0, count: 16000))
        XCTAssertTrue(try (0...1).contains(XCTUnwrap(quiet)))
        let note = (0..<(12 * 16000)).map { Int16(8000 * sin(Double($0) / 12)) }
        let heard = await detector.endOfTurnProbability(int16: note)
        let lastSeconds = await detector.endOfTurnProbability(int16: Array(note.suffix(EndOfTurnDetector.window)))
        XCTAssertEqual(heard, lastSeconds, "only the last eight seconds count")
        XCTAssertNotEqual(heard, quiet)
    }
    
    func testAShortSentenceEndsTheWindow() throws {
        let input = try EndOfTurnDetector.input([16384, -32768])
        XCTAssertEqual(input.shape, [1, 128_000])
        XCTAssertEqual(input[127_998].floatValue, 0.5)
        XCTAssertEqual(input[127_999].floatValue, -1)
        XCTAssertEqual(input[127_997].floatValue, 0)
        XCTAssertEqual(input[0].floatValue, 0)
    }
    
    func testWithoutItsModelItDoesNotJudge() async {
        let detector = EndOfTurnDetector(url: nil)
        await detector.loading.value
        let missing = await detector.endOfTurnProbability(int16: [1])
        XCTAssertNil(missing)
    }
}
