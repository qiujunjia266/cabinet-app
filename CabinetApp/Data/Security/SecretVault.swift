import Foundation
import Security

/// 内存解锁态密钥库：仅生物识别通过后 preload 一次，讨论期间只从内存读取。
/// 使用 NSLock 保证任意 actor / 主线程调用安全；lock() 立即清零。
/// 锁屏清零后不会把「已配置」误判为「未配置」，而是通过 waitUntilUnlocked() 让在途讨论暂停等待重新解锁。
final class SecretVault: SecretVaultProviding, @unchecked Sendable {
    private let keychain: KeychainStoring
    private let mutex = NSLock()
    private var cache: [String: String] = [:]
    private var unlockedFlag = false
    private var unlockWaiters: [CheckedContinuation<Void, Never>] = []

    init(keychain: KeychainStoring) {
        self.keychain = keychain
    }

    var isUnlocked: Bool {
        mutex.lock()
        defer { mutex.unlock() }
        return unlockedFlag
    }

    /// 生物识别通过后调用，将已存在的 Keychain 条目一次性读入内存，并唤醒等待解锁的在途讨论。
    func unlock(accounts: [String]) throws {
        var loaded: [String: String] = [:]
        for account in accounts where keychain.hasSecret(for: account) {
            loaded[account] = try keychain.secret(for: account)
        }
        let waiters: [CheckedContinuation<Void, Never>]
        mutex.lock()
        cache = loaded
        unlockedFlag = true
        waiters = unlockWaiters
        unlockWaiters.removeAll()
        mutex.unlock()
        for waiter in waiters { waiter.resume() }
    }

    func secret(for provider: ProviderConfig) throws -> String {
        mutex.lock()
        let unlocked = unlockedFlag
        let cached = cache[provider.keychainAccount]
        mutex.unlock()
        if unlocked, let secret = cached, !secret.isEmpty {
            return secret
        }
        // 内存已清零：先查钥匙串原始状态，区分「真的未配置」与「锁屏暂不可读」
        switch availability(for: provider.keychainAccount) {
        case .missing:
            throw NetworkError.missingAPIKey(providerName: provider.name)
        case .available, .locked:
            throw NetworkError.vaultLocked(providerName: provider.name)
        }
    }

    func containsSecret(for account: String) -> Bool {
        availability(for: account) != .missing
    }

    /// 三态判定：内存命中即已配置；否则以钥匙串 OSStatus 为准。
    /// errSecInteractionNotAllowed / errSecNotAvailable 表示设备仍处于锁屏，不能当成未配置。
    func availability(for account: String) -> KeyAvailability {
        mutex.lock()
        let cached = unlockedFlag && !(cache[account] ?? "").isEmpty
        mutex.unlock()
        if cached { return .available }
        switch keychain.status(for: account) {
        case errSecSuccess:
            return .available
        case errSecItemNotFound:
            return .missing
        case errSecInteractionNotAllowed, errSecNotAvailable:
            return .locked
        default:
            return .locked
        }
    }

    /// 在途讨论遇到锁屏清零时挂起，待 App 回前台并重新解锁后自动继续执行。
    func waitUntilUnlocked() async {
        await withCheckedContinuation { continuation in
            mutex.lock()
            if unlockedFlag {
                mutex.unlock()
                continuation.resume()
                return
            }
            unlockWaiters.append(continuation)
            mutex.unlock()
        }
    }

    /// 401/403 时清除失效的内存密钥，同时删除 Keychain 条目以便重新录入。
    func invalidate(account: String) {
        mutex.lock()
        cache.removeValue(forKey: account)
        mutex.unlock()
        try? keychain.deleteSecret(for: account)
    }

    func setSecret(_ secret: String, for account: String) throws {
        try keychain.setSecret(secret, for: account)
        mutex.lock()
        if isUnlocked { cache[account] = secret }
        mutex.unlock()
    }

    func deleteSecret(for account: String) throws {
        try keychain.deleteSecret(for: account)
        mutex.lock()
        cache.removeValue(forKey: account)
        mutex.unlock()
    }

    func lock() {
        mutex.lock()
        cache.removeAll()
        unlockedFlag = false
        mutex.unlock()
    }
}
