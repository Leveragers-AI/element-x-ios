//
// Copyright 2026 Leveragers.
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import MatrixRustSDK

/// Leveragers: the few requests about the account's keys that the SDK doesn't offer, sent with the session's access token.
///
/// Never log a body nor the access token: HTTP statuses only.
struct HomeserverRequests {
    enum RequestError: Error {
        case invalidURL
        /// There is no access token: signed out.
        case signedOut
        case network
    }
    
    static let timeout: TimeInterval = 30
    
    let homeserverURL: URL
    let userID: String
    /// Read before each request: the SDK may have refreshed it in the meantime.
    let accessToken: @MainActor () -> String?
    var session: URLSession = .shared
    
    /// The status and the body of the answer, whatever the status.
    func send(_ method: String, _ path: String, body: Data? = nil) async throws(RequestError) -> (status: Int, data: Data) {
        guard let url = URL(string: homeserverBase + path) else { throw .invalidURL }
        guard let token = accessToken(), !token.isEmpty else { throw .signedOut }
        
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        
        do {
            let (data, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            throw .network
        }
    }
    
    /// An account data event, read from the server rather than from the SDK's cache.
    func accountData(_ type: String) async throws(RequestError) -> (status: Int, data: Data) {
        try await send("GET", "/_matrix/client/v3/user/\(Self.encode(userID))/account_data/\(Self.encode(type))")
    }
    
    static func encode(_ component: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return component.addingPercentEncoding(withAllowedCharacters: unreserved) ?? component
    }
    
    // MARK: - Private
    
    private var homeserverBase: String {
        var base = homeserverURL.absoluteString
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return base
    }
}

extension HomeserverRequests {
    /// The requests of a signed-in client, `nil` without a session.
    init?(client: ClientProtocol) {
        guard let session = try? client.session(), let homeserverURL = URL(string: session.homeserverUrl) else { return nil }
        
        self.init(homeserverURL: homeserverURL, userID: session.userId) { [client] in
            try? client.session().accessToken
        }
    }
}
