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
        operation: @escaping @Sendable () async throws -> T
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
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        var attempt = 0
        var timeoutRetries = 0

        while true {
            try Task.checkCancellation()
            guard isOnline() else { throw NetworkError.networkUnavailable }

            do {
                return try await operation()
            } catch let error as NetworkError {
                let maxAttempts: Int
                if case .timeout = error {
                    maxAttempts = min(1, max(0, retryAttempts))
                } else {
                    maxAttempts = max(0, retryAttempts)
                }

                let currentAttemptsForError: Int
                if case .timeout = error {
                    currentAttemptsForError = timeoutRetries
                } else {
                    currentAttemptsForError = attempt
                }

                guard error.isRetryable, currentAttemptsForError < maxAttempts else {
                    throw error
                }

                if case .timeout = error {
                    timeoutRetries += 1
                } else {
                    attempt += 1
                }

                var delay = retryBaseDelay * pow(2.0, Double(currentAttemptsForError))
                delay *= Double.random(in: 0.5...1.0)

                if case .rateLimited(let retryAfter) = error {
                    onRateLimited?(currentAttemptsForError + 1, maxAttempts)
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
