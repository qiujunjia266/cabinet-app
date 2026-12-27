import Foundation

actor RequestScheduler {
    private let isOnline: @Sendable () -> Bool
    private let onRateLimited: (@Sendable (Int, Int) -> Void)?
    private var globalSemaphore: AsyncSemaphore
    private var providerSemaphores: [UUID: AsyncSemaphore] = [:]
    private var providerLimits: [UUID: Int] = [:]
    private var rateLimitStrikes: [UUID: Int] = [:]

    init(
        globalMaxConcurrent: Int = 6,
        isOnline: @escaping @Sendable () -> Bool,
        onRateLimited: (@Sendable (Int, Int) -> Void)? = nil
    ) {
        self.globalSemaphore = AsyncSemaphore(globalMaxConcurrent)
        self.isOnline = isOnline
        self.onRateLimited = onRateLimited
    }

    func updateGlobalLimit(_ limit: Int) async {
        await globalSemaphore.updateLimit(limit)
    }

    func run<T: Sendable>(
        providerID: UUID,
        maxConcurrentPerProvider: Int,
        globalMaxConcurrent: Int,
        retryAttempts: Int,
        retryBaseDelay: TimeInterval,
        operation: @escaping @Sendable (Int) async throws -> T
    ) async throws -> T {
        await globalSemaphore.updateLimit(globalMaxConcurrent)
        let providerSemaphore = semaphore(for: providerID, limit: maxConcurrentPerProvider)

        while !isOnline() {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 500_000_000)
        }

        do {
            try await globalSemaphore.wait()
        } catch {
            throw error
        }
        do {
            try await providerSemaphore.wait()
        } catch {
            await globalSemaphore.signal()
            throw error
        }
        do {
            let value = try await executeWithRetry(
                providerID: providerID,
                configuredProviderLimit: maxConcurrentPerProvider,
                retryAttempts: retryAttempts,
                retryBaseDelay: retryBaseDelay,
                operation: operation
            )
            await providerSemaphore.signal()
            await globalSemaphore.signal()
            return value
        } catch {
            await providerSemaphore.signal()
            await globalSemaphore.signal()
            throw error
        }
    }

    /// 立即复位所有 Provider 并发上限与限流计数（丢弃旧信号量，新请求使用全新满额信号量）。
    func resetLimits() {
        providerSemaphores.removeAll()
        providerLimits.removeAll()
        rateLimitStrikes.removeAll()
    }

    // MARK: - Private

    private func semaphore(for providerID: UUID, limit: Int) -> AsyncSemaphore {
        if let existing = providerSemaphores[providerID] {
            return existing
        }
        let created = AsyncSemaphore(max(1, limit))
        providerSemaphores[providerID] = created
        providerLimits[providerID] = max(1, limit)
        return created
    }

    private func executeWithRetry<T: Sendable>(
        providerID: UUID,
        configuredProviderLimit: Int,
        retryAttempts: Int,
        retryBaseDelay: TimeInterval,
        operation: @escaping @Sendable (Int) async throws -> T
    ) async throws -> T {
        var attempt = 0
        var timeoutRetries = 0
        let normalRetries = max(0, retryAttempts)
        let timeoutRetryLimit = min(2, normalRetries)
        let maxTotalAttempts = max(1, normalRetries + timeoutRetryLimit + 1)

        while true {
            try Task.checkCancellation()
            guard isOnline() else { throw NetworkError.networkUnavailable }

            do {
                // 传入当前尝试序号，调用方据此逐级放宽超时（慢响应不再两次都卡死在同一时限）
                return try await operation(attempt)
            } catch let error as NetworkError {
                let isTimeout: Bool
                if case .timeout = error { isTimeout = true } else { isTimeout = false }
                let allowed = isTimeout ? timeoutRetries < timeoutRetryLimit : attempt < normalRetries
                guard error.isRetryable, allowed, attempt + 1 < maxTotalAttempts else {
                    throw error
                }
                let currentAttempt = attempt
                if isTimeout { timeoutRetries += 1 }
                attempt += 1

                var delay = retryBaseDelay * pow(2.0, Double(min(currentAttempt, 3)))
                delay *= Double.random(in: 0.5...1.0)

                if case .rateLimited(let retryAfter) = error {
                    onRateLimited?(currentAttempt + 1, normalRetries)
                    let strikes = (rateLimitStrikes[providerID] ?? 0) + 1
                    rateLimitStrikes[providerID] = strikes
                    if strikes >= 2 {
                        let reduced = max(1, (providerLimits[providerID] ?? configuredProviderLimit) / 2)
                        providerLimits[providerID] = reduced
                        await providerSemaphores[providerID]?.updateLimit(reduced)
                        scheduleLimitRestore(providerID: providerID, to: configuredProviderLimit)
                    }
                    if let retryAfter {
                        delay = max(delay, min(120.0, retryAfter) + 0.2)
                    }
                }

                let cappedDelay = min(max(0.05, delay), 60.0)
                try await Task.sleep(nanoseconds: UInt64(cappedDelay * 1_000_000_000))
            } catch {
                throw error
            }
        }
    }

    private func scheduleLimitRestore(providerID: UUID, to limit: Int) {
        Task { [self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            await self.restoreLimit(providerID: providerID, to: limit)
        }
    }

    private func restoreLimit(providerID: UUID, to limit: Int) {
        rateLimitStrikes[providerID] = 0
        providerLimits[providerID] = max(1, limit)
        if let semaphore = providerSemaphores[providerID] {
            Task { await semaphore.updateLimit(max(1, limit)) }
        }
    }
}
