import Foundation
import Network

/// Whether the phone has a network: now, then each time it changes, from one network to another too.
protocol MatrixVoiceNetwork: Sendable {
    func changes() -> AsyncStream<Bool>
}

struct PhoneNetwork: MatrixVoiceNetwork {
    func changes() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "com.leveragers.agentvoice.network"))
        }
    }
}
