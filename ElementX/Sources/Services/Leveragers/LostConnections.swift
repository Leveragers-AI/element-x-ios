//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: closes the app's connections that lost their network.
///
/// The SDK sends everything over one connection. With Wi-Fi turned off, that connection stays on the address the phone no
/// longer has, and every request waits on it until the SDK's own check gives it up: 5 to 15 seconds. Closed, its requests
/// fail at once and the SDK sends them again over the new network.
nonisolated enum LostConnections {
    /// - Parameter addresses: the addresses the phone has now.
    /// - Returns: how many connections were closed.
    @discardableResult
    static func close(addresses: Set<Data> = currentAddresses()) -> Int {
        // Without any address the list couldn't be read: the loopback is always there.
        guard !addresses.isEmpty else { return 0 }
        
        return (0..<getdtablesize()).count { descriptor in
            guard let address = localAddress(ofConnection: descriptor), !addresses.contains(address) else { return false }
            // Its owner reads the end of the connection and closes it. Not the sending side: writing to it could then stop the app.
            // Refused for a socket without a connection.
            return shutdown(descriptor, SHUT_RD) == 0
        }
    }
    
    static func currentAddresses() -> Set<Data> {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        
        return Set(sequence(first: first) { $0?.pointee.ifa_next }.compactMap { $0?.pointee.ifa_addr.flatMap(address) })
    }
    
    // MARK: - Private
    
    /// `nil` for anything but a TCP socket.
    private static func localAddress(ofConnection descriptor: Int32) -> Data? {
        var type: Int32 = 0
        var typeSize = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_TYPE, &type, &typeSize) == 0, type == SOCK_STREAM else { return nil }
        
        var storage = sockaddr_storage()
        return withUnsafeMutablePointer(to: &storage) { storage in
            storage.withMemoryRebound(to: sockaddr.self, capacity: 1) { name in
                var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
                guard getsockname(descriptor, name, &size) == 0 else { return nil }
                return address(name)
            }
        }
    }
    
    private static func address(_ name: UnsafeMutablePointer<sockaddr>) -> Data? {
        switch Int32(name.pointee.sa_family) {
        case AF_INET:
            return name.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Data($0) } }
        case AF_INET6:
            let address = name.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Data($0) } }
            // Neither an IPv4 address written as an IPv6 one, nor a link-local one: the phone's list writes them differently.
            return address[0] == 0 || address[0] == 0xFE ? nil : address
        default:
            return nil
        }
    }
}
