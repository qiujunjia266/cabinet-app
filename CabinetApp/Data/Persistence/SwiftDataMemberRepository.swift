import Foundation
import SwiftData

@MainActor
final class SwiftDataMemberRepository: MemberRepository {
    private let context: ModelContext

    init(container: ModelContainer) {
        self.context = ModelContext(container)
    }

    func fetchAll() async throws -> [Member] {
        let descriptor = FetchDescriptor<MemberRecord>(
            sortBy: [SortDescriptor(\.sortOrder, order: .forward), SortDescriptor(\.createdAt, order: .forward)]
        )
        return try context.fetch(descriptor).map { $0.entity }
    }

    func save(_ member: Member) async throws {
        let memberID = member.id
        let predicate = #Predicate<MemberRecord> { $0.id == memberID }
        let existing = try context.fetch(FetchDescriptor<MemberRecord>(predicate: predicate))
        if let record = existing.first {
            record.update(from: member)
        } else {
            context.insert(MemberRecord(member: member))
        }
        try context.save()
    }

    func delete(id: UUID) async throws {
        let predicate = #Predicate<MemberRecord> { $0.id == id }
        let records = try context.fetch(FetchDescriptor<MemberRecord>(predicate: predicate))
        for record in records { context.delete(record) }
        try context.save()
    }

    func restoreBuiltIns() async throws {
        let predicate = #Predicate<MemberRecord> { $0.isBuiltIn == true }
        let existing = try context.fetch(FetchDescriptor<MemberRecord>(predicate: predicate))
        for record in existing { context.delete(record) }
        for member in PresetMemberCatalog.all {
            context.insert(MemberRecord(member: member))
        }
        try context.save()
    }

    func seedBuiltInsIfNeeded() async throws {
        guard try context.fetch(FetchDescriptor<MemberRecord>()).isEmpty else { return }
        for member in PresetMemberCatalog.all {
            context.insert(MemberRecord(member: member))
        }
        try context.save()
    }
}
