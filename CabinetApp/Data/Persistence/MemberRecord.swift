import Foundation
import SwiftData

@Model
final class MemberRecord {
    var id: UUID
    var name: String
    var shortName: String
    var tierRaw: String
    var roleDefinition: String
    var fusionLogic: String?
    var mentalModelsData: Data
    var decisionHeuristicsData: Data
    var scenariosData: Data
    var usageWarningsData: Data
    var triggerWordsData: Data
    var promptOverride: String?
    var promptAppend: String?
    var isBuiltIn: Bool
    var isEnabled: Bool
    var sortOrder: Int
    var bindingData: Data
    var createdAt: Date
    var updatedAt: Date

    init(member: Member) {
        self.id = member.id
        self.name = member.name
        self.shortName = member.shortName
        self.tierRaw = member.tier.rawValue
        self.roleDefinition = member.roleDefinition
        self.fusionLogic = member.fusionLogic
        self.mentalModelsData = Self.encode(member.mentalModels)
        self.decisionHeuristicsData = Self.encode(member.decisionHeuristics)
        self.scenariosData = Self.encode(member.scenarios)
        self.usageWarningsData = Self.encode(member.usageWarnings)
        self.triggerWordsData = Self.encode(member.triggerWords)
        self.promptOverride = member.promptOverride
        self.promptAppend = member.promptAppend
        self.isBuiltIn = member.isBuiltIn
        self.isEnabled = member.isEnabled
        self.sortOrder = member.sortOrder
        self.bindingData = Self.encode(member.binding)
        self.createdAt = member.createdAt
        self.updatedAt = member.updatedAt
    }

    var entity: Member {
        Member(
            id: id,
            name: name,
            shortName: shortName,
            tier: MemberTier(rawValue: tierRaw) ?? .custom,
            roleDefinition: roleDefinition,
            fusionLogic: fusionLogic,
            mentalModels: Self.decodeArray(mentalModelsData),
            decisionHeuristics: Self.decodeArray(decisionHeuristicsData),
            scenarios: Self.decodeArray(scenariosData),
            usageWarnings: Self.decodeArray(usageWarningsData),
            triggerWords: Self.decodeArray(triggerWordsData),
            promptOverride: promptOverride,
            promptAppend: promptAppend,
            isBuiltIn: isBuiltIn,
            isEnabled: isEnabled,
            sortOrder: sortOrder,
            binding: Self.decode(bindingData) ?? ProviderBinding(),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    func update(from member: Member) {
        self.name = member.name
        self.shortName = member.shortName
        self.tierRaw = member.tier.rawValue
        self.roleDefinition = member.roleDefinition
        self.fusionLogic = member.fusionLogic
        self.mentalModelsData = Self.encode(member.mentalModels)
        self.decisionHeuristicsData = Self.encode(member.decisionHeuristics)
        self.scenariosData = Self.encode(member.scenarios)
        self.usageWarningsData = Self.encode(member.usageWarnings)
        self.triggerWordsData = Self.encode(member.triggerWords)
        self.promptOverride = member.promptOverride
        self.promptAppend = member.promptAppend
        self.isBuiltIn = member.isBuiltIn
        self.isEnabled = member.isEnabled
        self.sortOrder = member.sortOrder
        self.bindingData = Self.encode(member.binding)
        self.createdAt = member.createdAt
        self.updatedAt = member.updatedAt
    }

    private static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    private static func decode<T: Decodable>(_ data: Data) -> T? {
        try? JSONDecoder().decode(T.self, from: data)
    }

    private static func decodeArray<T: Decodable>(_ data: Data) -> [T] {
        (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
}
