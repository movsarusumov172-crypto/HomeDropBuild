import Foundation
import Network

struct NetworkRoute: Equatable {
    let cellularOnly: Bool
    let hasTunnelInterface: Bool
    let available: Bool

    static func updates() -> AsyncStream<NetworkRoute> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                let local = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
                continuation.yield(NetworkRoute(
                    cellularOnly: path.usesInterfaceType(.cellular) && !local,
                    hasTunnelInterface: path.availableInterfaces.contains { $0.type == .other },
                    available: path.status == .satisfied
                ))
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "HomeDrop.network"))
        }
    }

    static func canRetry(_ error: URLError) -> Bool {
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .timedOut,
             .networkConnectionLost, .notConnectedToInternet:
            true
        default:
            false
        }
    }
}
