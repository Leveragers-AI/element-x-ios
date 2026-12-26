//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// "Mark as unread from here": the chosen message travels in an extra field of the room's `m.marked_unread`
/// account data, shared with Element Web. The SDK only reads and writes `unread`, hence the direct requests.
nonisolated enum UnreadFrom {
    enum Response {
        case success(Data)
        case unauthorized
        case failed
    }
    
    enum RequestError: Error {
        case failed
    }
    
    /// The ID of the new messages line drawn above the chosen message.
    static let lineID = TimelineItemIdentifier.UniqueID("leveragers-unread-from")
    
    private struct Content: Codable {
        let unread: Bool
        let from: String?
        
        enum CodingKeys: String, CodingKey {
            case unread
            case from = "com.leveragers.from"
        }
    }
    
    // MARK: - Account data
    
    /// The message the room is marked as unread from, if any.
    static func eventID(fromJSON data: Data) -> String? {
        guard let content = try? JSONDecoder().decode(Content.self, from: data),
              content.unread,
              let from = content.from,
              from.hasPrefix("$") else {
            return nil
        }
        return from
    }
    
    static func json(eventID: String) throws -> Data {
        try JSONEncoder().encode(Content(unread: true, from: eventID))
    }
    
    /// Reads the room's `m.marked_unread` account data, or replaces it when there's a body.
    static func send(roomID: String, body: Data?, homeserverURL: URL, userID: String, accessToken: String) async -> Response {
        let url = homeserverURL.appending(components: "_matrix", "client", "v3", "user", userID, "rooms", roomID, "account_data", "m.marked_unread")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let statusCode = (response as? HTTPURLResponse)?.statusCode else {
            MXLog.warning("The marked unread request failed")
            return .failed
        }
        
        switch statusCode {
        case 200:
            return .success(data)
        case 401:
            return .unauthorized
        default:
            MXLog.warning("The marked unread request failed with status \(statusCode)")
            return .failed
        }
    }
    
    // MARK: - Timeline
    
    /// Moves the new messages line right above the chosen message. Without that message, the items are left as they are.
    static func movingLine(above eventID: String?, in items: [RoomTimelineItemProtocol]) -> [RoomTimelineItemProtocol] {
        guard let eventID, items.contains(where: { $0.contains(eventID: eventID) }) else { return items }
        
        var items = items.filter { !($0 is ReadMarkerRoomTimelineItem) }
        guard let index = items.firstIndex(where: { $0.contains(eventID: eventID) }) else { return items }
        items.insert(ReadMarkerRoomTimelineItem(id: .virtual(uniqueID: lineID)), at: index)
        return items
    }
}

private nonisolated extension RoomTimelineItemProtocol {
    func contains(eventID: String) -> Bool {
        if let group = self as? CollapsibleTimelineItem {
            return group.itemIDs.contains { $0.eventID == eventID }
        }
        return id.eventID == eventID
    }
}
