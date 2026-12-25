import Foundation

enum MemberTier: String, Codable, Sendable, Equatable {
    case core
    case specialist
    case custom
}

struct ProviderBinding: Codable, Sendable, Equatable {
    var providerID: UUID?
    var model: String?
    var temperature: Double?
    var topP: Double?
    var maxTokens: Int?
    var timeoutSeconds: TimeInterval?
}

struct Member: Identifiable, Codable, Sendable, Equatable {
    var id: UUID
    var name: String
    var shortName: String
    var tier: MemberTier
    var roleDefinition: String
    var fusionLogic: String?
    var mentalModels: [String]
    var decisionHeuristics: [String]
    var scenarios: [String]
    var usageWarnings: [String]
    var triggerWords: [String]
    var promptOverride: String?
    var promptAppend: String?
    var isBuiltIn: Bool
    var isEnabled: Bool
    var sortOrder: Int
    var binding: ProviderBinding
    var createdAt: Date
    var updatedAt: Date
}
