import Foundation
import Network

/// Observes macOS network reachability so offline -> online transitions trigger automatic retries.
@MainActor
public final class NetworkMonitor: ObservableObject {
    public static let shared = NetworkMonitor()

    @Published public private(set) var isConnected: Bool = true
    public var onReconnect: (() -> Void)?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.lyrica.networkmonitor")
    private var hasStarted = false

    private init() {}

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasDisconnected = !self.isConnected
                self.isConnected = connected
                if wasDisconnected && connected {
                    DiagnosticLogger.shared.log("Network", "Connectivity restored")
                    self.onReconnect?()
                } else if !connected {
                    DiagnosticLogger.shared.log("Network", "Network connection offline", isError: true)
                }
            }
        }
        monitor.start(queue: queue)
    }

    public func stop() {
        guard hasStarted else { return }
        hasStarted = false
        monitor.cancel()
    }
}
