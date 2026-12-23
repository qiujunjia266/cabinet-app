import Foundation

struct AppSettings: Codable, Sendable, Equatable {
    var hostMemberID: UUID?
    var defaultProviderID: UUID?
    var config: DiscussionConfig
    var requireBiometry: Bool = true
    var presetVersion: String = "V4.3.0"
}

protocol MemberRepository: Sendable {
    func fetchAll() async throws -> [Member]
    func save(_ member: Member) async throws
    func delete(id: UUID) async throws
    func restoreBuiltIns() async throws
}

protocol ProviderRepository: Sendable {
    func fetchAll() async throws -> [ProviderConfig]
    func save(_ provider: ProviderConfig) async throws
    func delete(id: UUID) async throws
}

protocol SessionRepository: Sendable {
    func fetchAll(query: String?) async throws -> [SessionSnapshot]
    func fetch(id: UUID) async throws -> SessionSnapshot?
    func delete(id: UUID) async throws
}

protocol SettingsRepository: Sendable {
    func load() async throws -> AppSettings
    func save(_ settings: AppSettings) async throws
}
