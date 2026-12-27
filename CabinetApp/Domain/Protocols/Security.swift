import Foundation
import Security

/// 密钥可读状态：区分「已配置」「仅因锁屏暂不可读」「确未配置」，避免把锁屏误报成未配置 API Key。
enum KeyAvailability: Sendable, Equatable {
    case available
    case locked
    case missing
}

protocol KeychainStoring: Sendable {
    func setSecret(_ secret: String, for account: String) throws
    func secret(for account: String) throws -> String
    func deleteSecret(for account: String) throws
    func hasSecret(for account: String) -> Bool
    func status(for account: String) -> OSStatus
}

protocol BiometryAuthenticating: Sendable {
    var isAvailable: Bool { get }
    func evaluate(reason: String) async throws
}

protocol SecretVaultProviding: Sendable {
    var isUnlocked: Bool { get }
    func secret(for provider: ProviderConfig) throws -> String
    func containsSecret(for account: String) -> Bool
    func availability(for account: String) -> KeyAvailability
    func waitUntilUnlocked() async
    func invalidate(account: String)
    func lock()
}
