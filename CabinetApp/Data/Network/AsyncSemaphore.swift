import Foundation

actor AsyncSemaphore {
    private var limit: Int
    private var available: Int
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
                    continuation.resume()
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    func signal() {
        guard let id = waiters.keys.min() else {
            if available < limit { available += 1 }
            return
        }
        let continuation = waiters.removeValue(forKey: id)
        continuation?.resume()
    }

    func cancelWaiter(id: UInt64) {
        guard let continuation = waiters.removeValue(forKey: id) else { return }
        continuation.resume(throwing: CancellationError())
    }

    func updateLimit(_ newLimit: Int) {
        let oldLimit = limit
        limit = max(1, newLimit)
        if available > limit { available = limit }
        var free = available + max(0, limit - oldLimit)
        while free > 0, let id = waiters.keys.min(),
              let continuation = waiters.removeValue(forKey: id) {
            continuation.resume()
            free -= 1
        }
        available = free
    }

    func currentLimit() -> Int { limit }
}
