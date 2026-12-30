@testable import AgentVoiceCore
import XCTest

final class SpokenTextTests: XCTestCase {
    func testAFinalTextThatIsLateLeavesTheWordsShown() {
        var text = SpokenText()
        let segment = text.restart()
        text.receive("Je voudrais partir", isFinal: true, of: segment)
        text.receive(" samedi", isFinal: false, of: segment)
        XCTAssertEqual(text.outcome, .words("Je voudrais partir samedi"))
    }
    
    func testAnEmptyFinalTextLeavesTheWordsShown() {
        var text = SpokenText()
        let segment = text.restart()
        text.receive("Je voudrais partir", isFinal: false, of: segment)
        text.receive("", isFinal: true, of: segment)
        XCTAssertEqual(text.outcome, .words("Je voudrais partir"))
        text.receive(" Je voudrais partir samedi.", isFinal: true, of: segment)
        XCTAssertEqual(text.outcome, .words("Je voudrais partir samedi."), "written once")
    }
    
    func testAFinalTextReplacesItsHypothesis() {
        var text = SpokenText()
        let segment = text.restart()
        text.receive("Je voudrez", isFinal: false, of: segment)
        text.receive("Je voudrais", isFinal: false, of: segment)
        XCTAssertEqual(text.shown, "Je voudrais")
        text.receive("Je voudrais.", isFinal: true, of: segment)
        text.receive(" Merci", isFinal: false, of: segment)
        XCTAssertEqual(text.shown, "Je voudrais. Merci")
    }
    
    func testTheLastWordIsNotSettled() {
        XCTAssertEqual(SpokenText.settled("Je voudrais partir sam"), "Je voudrais partir")
        XCTAssertEqual(SpokenText.settled(" Samedi "), "")
        XCTAssertEqual(SpokenText.settled(""), "")
    }
    
    func testNoWordIsNoSentence() {
        var text = SpokenText()
        let segment = text.restart()
        XCTAssertEqual(text.outcome, .nothing)
        text.receive(" ", isFinal: true, of: segment)
        XCTAssertEqual(text.outcome, .nothing)
    }
    
    func testAFailedTranscriptionIsNotSilence() {
        var text = SpokenText()
        let segment = text.restart()
        text.fail(of: segment)
        XCTAssertEqual(text.outcome, .failed)
        text.receive("Je voudrais partir", isFinal: false, of: segment)
        XCTAssertEqual(text.outcome, .words("Je voudrais partir"), "words shown are words said")
        text.restart()
        text.fail(of: segment)
        XCTAssertEqual(text.outcome, .nothing, "the failure of the sentence before")
    }
    
    func testALateResultDoesNotLeakIntoTheNextSentence() {
        var text = SpokenText()
        let segment = text.restart()
        text.receive("Je voudrais partir", isFinal: false, of: segment)
        let next = text.restart()
        text.receive("Je voudrais partir samedi.", isFinal: true, of: segment)
        XCTAssertEqual(text.outcome, .nothing)
        text.receive("Et le retour ?", isFinal: true, of: next)
        XCTAssertEqual(text.outcome, .words("Et le retour ?"))
    }
    
    func testAFinalTextThatIsLateIsNotWaitedFor() async {
        let late: Task<Void, Never> = Task { try? await Task.sleep(for: .seconds(4)) }
        let start = ContinuousClock.now
        let lateEnded = await waitForEnd(of: late, atMost: .milliseconds(100))
        XCTAssertFalse(lateEnded)
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
        
        let soon = Task { }
        let again = ContinuousClock.now
        let soonEnded = await waitForEnd(of: soon, atMost: .seconds(30))
        XCTAssertTrue(soonEnded)
        XCTAssertLessThan(again.duration(to: .now), .seconds(5))
    }
}

final class TurnPatienceTests: XCTestCase {
    func testPatienceGrowsWithTheSentence() {
        XCTAssertEqual(TurnPatience.silence(afterSpeaking: 0.5), 0.4, accuracy: 0.001)
        XCTAssertEqual(TurnPatience.silence(afterSpeaking: 5), 0.4, accuracy: 0.001)
        XCTAssertEqual(TurnPatience.silence(afterSpeaking: 17.5), 1.2, accuracy: 0.001)
        XCTAssertEqual(TurnPatience.silence(afterSpeaking: 30), 2.0, accuracy: 0.001)
        XCTAssertEqual(TurnPatience.silence(afterSpeaking: 300), 2.0, accuracy: 0.001)
    }
}
