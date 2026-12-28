//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation
import Network

class NetworkMonitor: NetworkMonitorProtocol {
    private let pathMonitor: NWPathMonitor
    private let queue: DispatchQueue
    
    private let reachabilitySubject: CurrentValueSubject<NetworkMonitorReachability, Never>
    var reachabilityPublisher: CurrentValuePublisher<NetworkMonitorReachability, Never> {
        reachabilitySubject.asCurrentValuePublisher()
    }
    
    /// Leveragers: tells the server unreachable indicator whether to suggest turning off Wi-Fi.
    private(set) var isUsingWiFi = false
    
    init() {
        // Leveragers: not `.background` as in Element, which iOS can pause in Low Power Mode: requests wait for `LostConnections`.
        queue = DispatchQueue(label: "io.element.elementx.network_monitor", qos: .userInitiated)
        pathMonitor = NWPathMonitor()
        reachabilitySubject = CurrentValueSubject<NetworkMonitorReachability, Never>(.reachable)
        
        pathMonitor.pathUpdateHandler = { [weak self] path in
            // Leveragers: only with a network to send again over. Without one, a request would use up its retries and fail for good.
            if path.status == .satisfied {
                let lostConnections = LostConnections.close()
                if lostConnections > 0 {
                    MXLog.info("Closed \(lostConnections) connection(s) that lost their network")
                }
            }
            
            DispatchQueue.main.async {
                self?.isUsingWiFi = path.usesInterfaceType(.wifi)
                if path.status == .satisfied {
                    MXLog.info("Network reachability changed to reachable")
                    self?.reachabilitySubject.send(.reachable)
                } else {
                    MXLog.info("Network reachability changed to unreachable")
                    self?.reachabilitySubject.send(.unreachable)
                }
            }
        }
        pathMonitor.start(queue: queue)
    }
}
