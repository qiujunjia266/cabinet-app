import Foundation

protocol KeychainStoring: Sendable {
    func setSecret(_ secret: String, for account: String) throws
    func secret(for account: String) throws -> String
    func deleteSecret(for account: String) throws
    func hasSecret(for account: String) -> Bool
}

protocol BiometryAuthenticating: Sendable {
    var isAvailable: Bool { get }
    func evaluate(reason: String) async throws
}

protocol SecretVaultProviding: Sendable {
    func secret(for provider: ProviderConfig) throws -> String
    func containsSecret(for account: String) -> Bool
    func invalidate(account: String)
    func lock()
}
