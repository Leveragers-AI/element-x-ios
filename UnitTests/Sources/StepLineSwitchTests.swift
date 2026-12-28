//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@MainActor
struct StepLineSwitchTests {
    private let personID = "@camille.martin:example.com"
    private let on = #"{"sender":"@camille.main:example.com","content":{"v":1,"steps":true,"users":["@camille.martin:example.com"]}}"#
    
    @Test
    func theMainAgentOfThePersonSwitchesItOn() async {
        #expect(await mainAgent(on) == AgentAccount(userID: "@camille.main:example.com"))
    }
    
    @Test(arguments: [("off", #""steps":true"#, #""steps":false"#),
                      ("unknown version", #""v":1"#, #""v":2"#),
                      ("another person", #"["@camille.martin:"#, #"["@morgane:"#),
                      ("written by the agent of somebody else", "@camille.main", "@morgane.main"),
                      ("written by another agent", "@camille.main", "@camille.coach"),
                      ("written by the person", "@camille.main", "@camille.martin")])
    func nothingElseDoes(_ reason: String, of text: String, with replacement: String) async {
        #expect(await mainAgent(on.replacingOccurrences(of: text, with: replacement)) == nil, "\(reason)")
    }
    
    @Test
    func theAnswerIsKeptOnlyWhenItIsCertain() async {
        var answers: [Result<Data?, ClientProxyError>] = [.failure(.forbiddenAccess), .success(nil), .success(Data(on.utf8))]
        let stepLineSwitch = StepLineSwitch(userID: personID) { ["!space:example.com"] } event: { _ in answers.removeFirst() }
        #expect(await stepLineSwitch.mainAgent() == nil)
        #expect(answers.count == 2)
        #expect(await stepLineSwitch.mainAgent() == nil)
        #expect(answers.count == 1)
        #expect(await stepLineSwitch.mainAgent() == nil)
        #expect(answers.count == 1)
    }
    
    private func mainAgent(_ eventJSON: String) async -> AgentAccount? {
        await StepLineSwitch(userID: personID) { ["!other:example.com", "!space:example.com"] } event: {
            .success($0 == "!space:example.com" ? Data(eventJSON.utf8) : nil)
        }.mainAgent()
    }
}
