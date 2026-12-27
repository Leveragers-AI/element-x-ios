//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

@Suite(.serialized) // The first test would end the connections of the others.
struct LostConnectionsTests {
    /// 127.0.0.1, the only address these connections use.
    private static let loopback = Data([127, 0, 0, 1])
    
    @Test("A connection whose address the phone no longer has ends at once")
    func lost() throws {
        let connection = try Connection()
        
        let closed = LostConnections.close(addresses: LostConnections.currentAddresses().subtracting([Self.loopback]))
        
        #expect(closed >= 1)
        #expect(connection.read() == .ended)
    }
    
    @Test("A connection whose address the phone still has goes on")
    func kept() throws {
        let connection = try Connection()
        
        LostConnections.close()
        
        #expect(connection.read() == .waiting)
        connection.answer()
        #expect(connection.read() == .received)
    }
    
    @Test("Nothing is closed when the addresses can't be read")
    func unknownAddresses() throws {
        let connection = try Connection()
        
        #expect(LostConnections.close(addresses: []) == 0)
        #expect(connection.read() == .waiting)
    }
}

/// A TCP connection to a server of the test.
private final class Connection {
    enum Reading { case waiting, received, ended }
    
    private let listener = socket(AF_INET, SOCK_STREAM, 0)
    private let client = socket(AF_INET, SOCK_STREAM, 0)
    private var server: Int32 = -1
    
    init() throws {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        
        let isConnected = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, size) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &size) == 0 && connect(client, $0, size) == 0
            }
        }
        try #require(isConnected)
        server = accept(listener, nil, nil)
        try #require(server >= 0)
    }
    
    deinit {
        [listener, client, server].forEach { close($0) }
    }
    
    func answer() {
        send(server, "a", 1, 0)
    }
    
    func read() -> Reading {
        var byte: UInt8 = 0
        // A local answer is there within that time; without one, the connection is waiting.
        var limit = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        return switch recv(client, &byte, 1, 0) {
        case 1: .received
        case 0: .ended
        default: .waiting
        }
    }
}
