import Foundation

actor AsyncSemaphore {
    private var limit: Int
    private var available: Int
    private var inFlight = 0
    private var nextWaiterID: UInt64 = 0
    private var waiters: [UInt64: CheckedContinuation<Void, Error>] = [:]

    init(_ limit: Int) {
        let safeLimit = max(1, limit)
        self.limit = safeLimit
        self.available = safeLimit
    }

    func wait() async throws {
        try Task.checkCancellation()
        let id = nextWaiterID
        nextWaiterID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if available > 0 {
                    available -= 1
                    inFlight += 1
                    continuation.resume()
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: { Task { await self.cancelWaiter(id: id) } }
    }

    func signal() {
        inFlight = max(0, inFlight - 1)
        if let id = waiters.keys.min(),
           let continuation = waiters.removeValue(forKey: id) {
            inFlight += 1          // 许可直接移交 waiter，inFlight 不净增
            continuation.resume()
            return
        }
        available = min(available + 1, max(0, limit - inFlight))
    }

    func cancelWaiter(id: UInt64) {
        guard let continuation = waiters.removeValue(forKey: id) else { return }
        continuation.resume(throwing: CancellationError())
    }

    func updateLimit(_ newLimit: Int) {
        let oldLimit = limit
        limit = max(1, newLimit)
        let capacity = max(0, limit - inFlight)
        available = min(max(0, available + max(0, limit - oldLimit)), capacity)
        while available > 0,
              let id = waiters.keys.min(),
              let continuation = waiters.removeValue(forKey: id) {
            available -= 1
            inFlight += 1
            continuation.resume()
        }
    }

    func currentLimit() -> Int { limit }
}
