import Foundation

/// 内存解锁态密钥库：仅生物识别通过后 preload 一次，讨论期间只从内存读取。
/// 使用 NSLock 保证任意 actor / 主线程调用安全；lock() 立即清零。
final class SecretVault: SecretVaultProviding, @unchecked Sendable {
    private let keychain: KeychainStoring
    private let mutex = NSLock()
    private var cache: [String: String] = [:]
    private var isUnlocked = false

    init(keychain: KeychainStoring) {
        self.keychain = keychain
    }

    /// 生物识别通过后调用，将已存在的 Keychain 条目一次性读入内存。
    func unlock(accounts: [String]) throws {
        var loaded: [String: String] = [:]
        for account in accounts where keychain.hasSecret(for: account) {
            loaded[account] = try keychain.secret(for: account)
        }
        mutex.lock()
        cache = loaded
        isUnlocked = true
        mutex.unlock()
    }

    func secret(for provider: ProviderConfig) throws -> String {
        mutex.lock()
        defer { mutex.unlock() }
        guard isUnlocked, let secret = cache[provider.keychainAccount], !secret.isEmpty else {
            throw NetworkError.missingAPIKey(providerName: provider.name)
        }
        return secret
    }

    func containsSecret(for account: String) -> Bool {
        keychain.hasSecret(for: account)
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
        isUnlocked = false
        mutex.unlock()
    }
}
