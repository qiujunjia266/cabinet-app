import Foundation
import SwiftData

@MainActor
final class SwiftDataSettingsRepository: SettingsRepository {
    private let context: ModelContext

    init(container: ModelContainer) {
        self.context = ModelContext(container)
    }

    func load() async throws -> AppSettings {
        let descriptor = FetchDescriptor<AppSettingsRecord>()
        if let record = try context.fetch(descriptor).first {
            return record.entity
        }
        let defaults = AppSettings(config: DiscussionConfig())
        context.insert(AppSettingsRecord(settings: defaults))
        try context.save()
        return defaults
    }

    func save(_ settings: AppSettings) async throws {
        let descriptor = FetchDescriptor<AppSettingsRecord>()
        if let record = try context.fetch(descriptor).first {
            record.update(from: settings)
        } else {
            context.insert(AppSettingsRecord(settings: settings))
        }
        try context.save()
    }
}
