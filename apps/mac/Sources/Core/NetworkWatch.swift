import Foundation
import Network

/// Whether the Mac is on Wi-Fi (or a cable): Tor sync only runs then, never over a phone's
/// shared connection, which macOS marks as expensive.
@MainActor
final class NetworkWatch: ObservableObject {
    static let shared = NetworkWatch()

    @Published private(set) var onWifi = false
    /// Called on the main actor each time `onWifi` changes.
    var onChange: ((Bool) -> Void)?

    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied && !path.isExpensive
                && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor in
                let w = NetworkWatch.shared
                guard w.onWifi != ok else { return }
                w.onWifi = ok
                w.onChange?(ok)
            }
        }
        monitor.start(queue: DispatchQueue(label: "hush-network"))
    }
}
