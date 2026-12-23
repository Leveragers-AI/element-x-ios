//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct VoiceCallRecapTests {
    private func event(content: String) -> String {
        #"{"type":"m.room.message","sender":"@atlas:leveragers.com","event_id":"$1","room_id":"!r:leveragers.com","origin_server_ts":1,"content":\#(content)}"#
    }
    
    @Test
    func readsTheMarker() throws {
        let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":184,"call_id":"5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77"}}"#)
        let recap = try #require(VoiceCallRecap(eventJSON: json))
        
        #expect(recap.durationSeconds == 184)
        #expect(recap.callID == "5a3c1f0e-7b2d-4c55-9a51-2f1e0c9d8b77")
    }
    
    @Test
    func roundsAFractionalDuration() {
        let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":59.6,"call_id":"c"}}"#)
        #expect(VoiceCallRecap(eventJSON: json)?.durationSeconds == 60)
    }
    
    @Test
    func noRecapWithoutAValidMarker() {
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
    
    @Test
    func aHugeDurationIsRefusedWithoutCrashing() {
        for duration in ["1e300", "9.3e18", "9223372036854775807", "86401"] {
            let json = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":\#(duration),"call_id":"c"}}"#)
            #expect(VoiceCallRecap(eventJSON: json) == nil, "\(duration)")
        }
        let day = event(content: #"{"msgtype":"m.notice","body":"Recap","com.leveragers.voice_call":{"duration_s":86400,"call_id":"c"}}"#)
        #expect(VoiceCallRecap(eventJSON: day)?.durationSeconds == 86400)
    }
    
    @Test
    func theMarkerMustBeInTheContent() {
        let json = #"{"type":"m.room.message","content":{"msgtype":"m.notice","body":"Recap"},"com.leveragers.voice_call":{"duration_s":184,"call_id":"c"}}"#
        #expect(VoiceCallRecap(eventJSON: json) == nil)
    }
    
    @Test
    func noRecapWithoutJSON() {
        #expect(VoiceCallRecap(eventJSON: nil) == nil)
        #expect(VoiceCallRecap(eventJSON: "") == nil)
        #expect(VoiceCallRecap(eventJSON: "not json") == nil)
        #expect(VoiceCallRecap(eventJSON: "[1,2]") == nil)
    }
    
    @Test
    func formatsTheDuration() {
        #expect(VoiceCallRecap(durationSeconds: 0, callID: "c").formattedDuration == "0 s")
        #expect(VoiceCallRecap(durationSeconds: 45, callID: "c").formattedDuration == "45 s")
        #expect(VoiceCallRecap(durationSeconds: 60, callID: "c").formattedDuration == "1 min")
        #expect(VoiceCallRecap(durationSeconds: 184, callID: "c").formattedDuration == "3 min")
        #expect(VoiceCallRecap(durationSeconds: 210, callID: "c").formattedDuration == "4 min")
    }
}
