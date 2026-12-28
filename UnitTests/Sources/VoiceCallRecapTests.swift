//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct VoiceCallRecapTests {
    @Test("The duration and the call come from the marker")
    func marker() throws {
        let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":184,"call_id":"5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77"}}"#)
        let recap = try #require(VoiceCallRecap(eventJSON: json))
        
        #expect(recap.durationSeconds == 184)
        #expect(recap.callID == "5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77")
    }
    
    @Test("A fraction of a second is rounded")
    func fractionalDuration() {
        let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":59.6,"call_id":"c"}}"#)
        #expect(VoiceCallRecap(eventJSON: json)?.durationSeconds == 60)
    }
    
    @Test("There is no recap without a valid marker")
    func invalidMarker() {
        let invalidContents = [
            #"{"msgtype":"m.notice","body":"Recap"}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":true}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"call_id":"c"}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":"184","call_id":"c"}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":true,"call_id":"c"}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":-3,"call_id":"c"}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":184}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":184,"call_id":" "}}"#,
            #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":184,"call_id":42}}"#
        ]
        for content in invalidContents {
            #expect(VoiceCallRecap(eventJSON: event(content: content)) == nil, "\(content)")
        }
    }
    
    @Test("A call of more than a day is refused")
    func hugeDuration() {
        for duration in ["1e300", "9.3e18", "9223372036854775807", "86401"] {
            let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":\#(duration),"call_id":"c"}}"#)
            #expect(VoiceCallRecap(eventJSON: json) == nil, "\(duration)")
        }
        let day = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":86400,"call_id":"c"}}"#)
        #expect(VoiceCallRecap(eventJSON: day)?.durationSeconds == 86400)
    }
    
    @Test("The marker only counts in the content")
    func markerOutsideContent() {
        let json = #"{"type":"m.room.message","content":{"msgtype":"m.notice","body":"Recap"},"com.leveragers.voice_call":{"duration_s":184,"call_id":"c"}}"#
        #expect(VoiceCallRecap(eventJSON: json) == nil)
    }
    
    @Test("There is no recap without readable JSON")
    func unreadableJSON() {
        #expect(VoiceCallRecap(eventJSON: nil) == nil)
        #expect(VoiceCallRecap(eventJSON: "") == nil)
        #expect(VoiceCallRecap(eventJSON: "not json") == nil)
        #expect(VoiceCallRecap(eventJSON: "[1,2]") == nil)
    }
    
    @Test("The duration is exact, without empty units")
    func durationText() {
        #expect(VoiceCallRecap(durationSeconds: 0, callID: "c").formattedDuration == "0 s")
        #expect(VoiceCallRecap(durationSeconds: 45, callID: "c").formattedDuration == "45 s")
        #expect(VoiceCallRecap(durationSeconds: 60, callID: "c").formattedDuration == "1 min")
        #expect(VoiceCallRecap(durationSeconds: 184, callID: "c").formattedDuration == "3 min 04 s")
        #expect(VoiceCallRecap(durationSeconds: 210, callID: "c").formattedDuration == "3 min 30 s")
    }
    
    @Test("The line that repeats the header is left out of the summary", arguments: [
        ("📞 Appel vocal avec Atlas · 1min04\n\nLa démo passe à jeudi.\nLe devis est parti.", "La démo passe à jeudi.\nLe devis est parti."),
        ("\u{1F4DE}\u{FE0F} Voice call with Atlas\nThe demo moves.", "The demo moves."),
        ("📞 Appel vocal avec Atlas · 1min04", ""),
        ("La démo passe à jeudi.\n📞 Rappeler Claire.", "La démo passe à jeudi.\n📞 Rappeler Claire."),
        ("", "")
    ])
    func summary(text: String, expected: String) {
        #expect(String(VoiceCallRecap.summary(of: AttributedString(text)).characters) == expected)
    }
    
    @Test("The summary keeps its formatting")
    func formattedSummary() {
        var bold = AttributedString("jeudi")
        bold.inlinePresentationIntent = .stronglyEmphasized
        #expect(VoiceCallRecap.summary(of: AttributedString("📞 Appel vocal\n\nLa démo passe à ") + bold) == AttributedString("La démo passe à ") + bold)
    }
    
    // MARK: - Helpers
    
    private func event(content: String) -> String {
        #"{"type":"m.room.message","sender":"@atlas:leveragers.com","event_id":"$1","room_id":"!r:leveragers.com","origin_server_ts":1,"content":\#(content)}"#
    }
}
