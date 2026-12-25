import Foundation
import SwiftData

@MainActor
final class SwiftDataProviderRepository: ProviderRepository {
    private let context: ModelContext

    init(container: ModelContainer) {
        self.context = ModelContext(container)
    }

    func fetchAll() async throws -> [ProviderConfig] {
        let descriptor = FetchDescriptor<ProviderRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        return try context.fetch(descriptor).map { $0.entity }
    }

    func save(_ provider: ProviderConfig) async throws {
        let providerID = provider.id
        let predicate = #Predicate<ProviderRecord> { $0.id == providerID }
        let existing = try context.fetch(FetchDescriptor<ProviderRecord>(predicate: predicate))
        if let record = existing.first {
            record.update(from: provider)
        } else {
            context.insert(ProviderRecord(provider: provider))
        }
        try context.save()
    }

    func delete(id: UUID) async throws {
        let predicate = #Predicate<ProviderRecord> { $0.id == id }
        let records = try context.fetch(FetchDescriptor<ProviderRecord>(predicate: predicate))
        for record in records { context.delete(record) }
        try context.save()
    }

    func seedBuiltInsIfNeeded() async throws {
        guard try context.fetch(FetchDescriptor<ProviderRecord>()).isEmpty else { return }
        for provider in PresetProviderCatalog.all {
            context.insert(ProviderRecord(provider: provider))
        }
        try context.save()
    }
}
