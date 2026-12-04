//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// The room that opens beside the room list when the app starts on a wide screen (iPad, Mac), as on Element Web:
/// the last room visited on this device, otherwise the first room of the space shown on the home screen.
enum LaunchRoom {
    /// The room to open, `nil` when there is none to show: the empty screen stays.
    static func roomID(userSession: UserSessionProtocol) async -> String? {
        let clientProxy = userSession.clientProxy
        let recentRoomIDs = await (try? clientProxy.recentlyVisitedRoomIDs().get()) ?? []
        let rooms = clientProxy.staticRoomSummaryProvider.roomListPublisher.value
            .filter { !$0.isSpace }
            .map { HomeScreenRoom(summary: $0) }
        let webSections = userSession.userSettings.account.webRoomListSectionsData
            .flatMap { try? JSONDecoder().decode(WebRoomListSections.self, from: $0) } ?? .empty
        
        return roomID(recentRoomIDs: recentRoomIDs,
                      rooms: rooms,
                      spaceFilters: clientProxy.spaceService.spaceFilterPublisher.value,
                      homeScreenSpaceID: userSession.userSettings.app.homeScreenSpaceID,
                      webSections: webSections)
    }
    
    static func roomID(recentRoomIDs: [String],
                       rooms: [HomeScreenRoom],
                       spaceFilters: [SpaceServiceFilter],
                       homeScreenSpaceID: String?,
                       webSections: WebRoomListSections) -> String? {
        let joinedRoomIDs = Set(rooms.filter { $0.type == .room }.compactMap(\.roomID))
        if let recentRoomID = recentRoomIDs.first(where: joinedRoomIDs.contains) {
            return recentRoomID
        }
        
        // The space the home screen shows: the last one picked, or the first one.
        let topLevelFilters = spaceFilters.filter { $0.level == 0 }
        if let spaceFilter = topLevelFilters.first(where: { $0.id == homeScreenSpaceID }) ?? topLevelFilters.first {
            return SpaceFirstRoom.roomID(in: spaceFilter, rooms: rooms, webSections: webSections)
        }
        
        let homeRooms = HomeScreenRoomSection.sections(from: rooms, in: nil, webSections: webSections)
            .flatMap(\.rooms)
            .filter { $0.type == .room }
        return (homeRooms.first { !$0.isDirect } ?? homeRooms.first)?.roomID
    }
}
