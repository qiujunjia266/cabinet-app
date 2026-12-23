import Foundation
import SwiftData

enum SwiftDataContainer {
    static func make(memoryOnly: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            MemberRecord.self,
            ProviderRecord.self,
            SessionRecord.self,
            TurnRecord.self,
            DisagreementRecord.self,
            AppSettingsRecord.self
        ])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: memoryOnly,
            allowsSave: true
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
