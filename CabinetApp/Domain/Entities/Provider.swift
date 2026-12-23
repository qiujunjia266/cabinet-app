import Foundation

enum ProviderKind: String, Codable, Sendable, Equatable {
    case openAICompatible
    case anthropicMessages
    case googleGemini
}

struct ProviderConfig: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var name: String
    var kind: ProviderKind
    var baseURLString: String
    var keychainAccount: String
    var defaultModel: String
    var models: [String]
    var isBuiltIn: Bool
    var createdAt: Date
}

struct ModelPreset: Identifiable, Codable, Sendable, Equatable {
    var id: String { model }
    let model: String
    let displayName: String
    let note: String?
}
