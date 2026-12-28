//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

enum RoomSearchScreenViewModelAction {
    /// The query comes along so that the search can be picked up again from there.
    case presentMessage(eventID: String, searchQuery: String)
}

nonisolated enum RoomSearchScreenStatus {
    case idle
    case searching
    /// It stopped by itself, there may be more to find.
    case paused
    case finished
}

struct RoomSearchScreenViewState: BindableState {
    var messages = [RoomSearchScreenMessage]()
    var status = RoomSearchScreenStatus.idle
    var bindings: RoomSearchScreenViewStateBindings
    
    var isSearching: Bool {
        !bindings.searchQuery.isEmpty
    }
}

struct RoomSearchScreenViewStateBindings {
    var searchQuery = ""
}

enum RoomSearchScreenViewAction: CustomStringConvertible {
    case selectMessage(eventID: String)
    case reachedBottom
    case searchFurther
    
    var description: String {
        switch self {
        case .selectMessage(let eventID): "selectMessage(\(eventID))"
        case .reachedBottom: "reachedBottom"
        case .searchFurther: "searchFurther"
        }
    }
}

struct RoomSearchScreenMessage: Identifiable, Equatable {
    let sender: TimelineItemSender
    let message: SearchScreenMessage
    
    var id: String {
        message.id
    }
    
    init(_ result: SearchServiceResult, isOutgoing: Bool) {
        sender = result.sender
        message = SearchScreenMessage(result, roomSummary: nil, isOutgoing: isOutgoing)
    }
}
