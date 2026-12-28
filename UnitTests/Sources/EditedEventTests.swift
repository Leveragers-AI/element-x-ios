//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct EditedEventTests {
    @Test("An edit tells which message it edits, encrypted or not; anything else doesn't",
          arguments: [(#"{"m.relates_to":{"rel_type":"m.replace","event_id":"$1"},"algorithm":"m.megolm.v1.aes-sha2","ciphertext":"a"}"#, "$1"),
                      (#"{"m.relates_to":{"rel_type":"m.replace","event_id":"$1"},"body":"* a","msgtype":"m.text"}"#, "$1"),
                      (#"{"m.relates_to":{"rel_type":"m.thread","event_id":"$1"}}"#, nil),
                      (#"{"m.relates_to":{"m.in_reply_to":{"event_id":"$1"}}}"#, nil),
                      (#"{"body":"a","msgtype":"m.text"}"#, nil)] as [(String, String?)])
    func editedEvent(content: String, expectedEventID: String?) {
        #expect(EditedEvent.eventID(fromJSON: Data(#"{"type":"m.room.message","event_id":"$2","content":\#(content)}"#.utf8)) == expectedEventID)
    }
}
