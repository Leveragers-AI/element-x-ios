//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import SwiftUI

protocol TimelineViewModelProtocol {
    var actions: AnyPublisher<TimelineViewModelAction, Never> { get }
    var context: TimelineViewModel.Context { get }
    /// Leveragers: the user marked the room as unread from a message during this visit.
    var isMarkedAsUnreadFromHere: Bool { get }
    /// Leveragers: whether something covers the conversation.
    var isCovered: Bool { get }
    /// Leveragers: a message arrived while something covered the conversation, which still does.
    var hasUnseenItems: Bool { get }
    /// Leveragers: the conversation has messages the screen never showed, not even in part.
    var hasMessagesNeverShown: Bool { get }
    
    func process(composerAction: ComposerToolbarViewModelAction)
    /// Updates the timeline to show and highlight the item with the corresponding event ID.
    func focusOnEvent(eventID: String) async
    /// Leveragers: stops the microphone when leaving the conversation, whose voice message is kept.
    func leaveVoiceMessage()
    /// Stops the current live location sharing
    func stopLiveLocationSharing() async
    /// Handles getting the contents to forward the given items, keeping the order of the given IDs.
    func makeForwardingPayload(for itemIDs: [TimelineItemIdentifier]) async -> MessageForwardingPayload?
    /// Leveragers: moves the room's fully read marker to the newest message shown, for the new messages line of the next visit.
    func markShownMessagesAsFullyRead()
    /// Ends the message selection, e.g. once the selected messages have been forwarded.
    func clearMessageSelection()
}
