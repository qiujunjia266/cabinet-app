import Foundation
import Network

final class ReachabilityMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.liaotian.cabinet.reachability")
    private let mutex = NSLock()
    private var connected = true

    var isConnected: Bool {
        mutex.lock()
        defer { mutex.unlock() }
        return connected
    }

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.mutex.lock()
            self.connected = (path.status == .satisfied)
            self.mutex.unlock()
        }
    }

    func start() {
        monitor.start(queue: queue)
    }

    func stop() {
        monitor.cancel()
    }
}
