import Foundation
import SwiftData

/// 仅保存 Provider 配置元数据，绝不保存 API Key 本体。
@Model
final class ProviderRecord {
    var id: UUID
    var name: String
    var kindRaw: String
    var baseURLString: String
    var keychainAccount: String
    var defaultModel: String
    var modelsData: Data
    var isBuiltIn: Bool
    var createdAt: Date

    init(provider: ProviderConfig) {
        self.id = provider.id
        self.name = provider.name
        self.kindRaw = provider.kind.rawValue
        self.baseURLString = provider.baseURLString
        self.keychainAccount = provider.keychainAccount
        self.defaultModel = provider.defaultModel
        self.modelsData = (try? JSONEncoder().encode(provider.models)) ?? Data()
        self.isBuiltIn = provider.isBuiltIn
        self.createdAt = provider.createdAt
    }

    var entity: ProviderConfig {
        ProviderConfig(
            id: id,
            name: name,
            kind: ProviderKind(rawValue: kindRaw) ?? .openAICompatible,
            baseURLString: baseURLString,
            keychainAccount: keychainAccount,
            defaultModel: defaultModel,
            models: (try? JSONDecoder().decode([String].self, from: modelsData)) ?? [],
            isBuiltIn: isBuiltIn,
            createdAt: createdAt
        )
    }

    func update(from provider: ProviderConfig) {
        self.name = provider.name
        self.kindRaw = provider.kind.rawValue
        self.baseURLString = provider.baseURLString
        self.keychainAccount = provider.keychainAccount
        self.defaultModel = provider.defaultModel
        self.modelsData = (try? JSONEncoder().encode(provider.models)) ?? Data()
        self.isBuiltIn = provider.isBuiltIn
        self.createdAt = provider.createdAt
    }
}
