import Foundation
import SwiftData

@MainActor
final class SwiftDataSessionRepository: SessionRepository, DiscussionWriting {
    private let context: ModelContext

    init(container: ModelContainer) {
        self.context = ModelContext(container)
    }

    // MARK: - SessionRepository

    func fetchAll(query: String?) async throws -> [SessionSnapshot] {
        let descriptor = FetchDescriptor<SessionRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        let records = try context.fetch(descriptor)
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let filtered: [SessionRecord]
        if trimmed.isEmpty {
            filtered = records
        } else {
            filtered = records.filter { record in
                record.title.localizedCaseInsensitiveContains(trimmed)
                    || record.question.localizedCaseInsensitiveContains(trimmed)
                    || (record.result?.finalConclusion.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
        }
        return filtered.map { snapshot(for: $0) }
    }

    func fetch(id: UUID) async throws -> SessionSnapshot? {
        let predicate = #Predicate<SessionRecord> { $0.id == id }
        guard let record = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else {
            return nil
        }
        return snapshot(for: record)
    }

    func delete(id: UUID) async throws {
        let sessionPredicate = #Predicate<SessionRecord> { $0.id == id }
        for record in try context.fetch(FetchDescriptor<SessionRecord>(predicate: sessionPredicate)) {
            context.delete(record)
        }
        let turnPredicate = #Predicate<TurnRecord> { $0.sessionID == id }
        for record in try context.fetch(FetchDescriptor<TurnRecord>(predicate: turnPredicate)) {
            context.delete(record)
        }
        let disagreementPredicate = #Predicate<DisagreementRecord> { $0.sessionID == id }
        for record in try context.fetch(FetchDescriptor<DisagreementRecord>(predicate: disagreementPredicate)) {
            context.delete(record)
        }
        try context.save()
    }

    // MARK: - DiscussionWriting

    func createSession(question: String, host: Member, participantIDs: [UUID], config: DiscussionConfig) async throws -> UUID {
        let id = UUID()
        let title = Self.makeTitle(from: question)
        let record = SessionRecord(
            id: id,
            title: title,
            question: question,
            host: host,
            participantIDs: participantIDs,
            config: config
        )
        context.insert(record)
        try context.save()
        return id
    }

    func appendTurn(_ turn: Turn, to sessionID: UUID) async throws {
        context.insert(TurnRecord(turn: turn))
        try context.save()
    }

    /// 瞬时失败补偿：以同一 turn.id 原地替换失败记录，避免重复发言与账本污染。
    func replaceTurn(_ turn: Turn, to sessionID: UUID) async throws {
        let predicate = #Predicate<TurnRecord> { $0.id == turn.id && $0.sessionID == sessionID }
        for record in try context.fetch(FetchDescriptor<TurnRecord>(predicate: predicate)) {
            context.delete(record)
        }
        context.insert(TurnRecord(turn: turn))
        try context.save()
    }

    func replaceDisagreements(_ items: [Disagreement], for sessionID: UUID, round: Int) async throws {
        let predicate = #Predicate<DisagreementRecord> {
            $0.sessionID == sessionID && $0.roundIndex == round
        }
        for record in try context.fetch(FetchDescriptor<DisagreementRecord>(predicate: predicate)) {
            context.delete(record)
        }
        for item in items {
            context.insert(DisagreementRecord(disagreement: item))
        }
        try context.save()
    }

    func finalizeSession(_ sessionID: UUID, result: StructuredResult?, status: SessionStatus, usage: UsageTotals) async throws {
        let predicate = #Predicate<SessionRecord> { $0.id == sessionID }
        guard let record = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else { return }
        record.status = status
        record.phase = status == .completed ? .done : record.phase
        record.result = result
        record.usage = usage
        record.completedAt = (status == .completed || status == .failed || status == .terminated) ? Date() : nil
        try context.save()
    }

    func appendFollowUp(_ record: FollowUpRecord, to sessionID: UUID) async throws {
        let predicate = #Predicate<SessionRecord> { $0.id == sessionID }
        guard let session = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else { return }
        var items = session.followUps
        items.append(record)
        session.followUps = items
        try context.save()
    }

    // MARK: - 运行期状态更新

    func updatePhase(_ phase: DiscussionPhase, for sessionID: UUID) async throws {
        let predicate = #Predicate<SessionRecord> { $0.id == sessionID }
        guard let record = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else { return }
        record.phase = phase
        try context.save()
    }

    func updateStatus(_ status: SessionStatus, for sessionID: UUID) async throws {
        let predicate = #Predicate<SessionRecord> { $0.id == sessionID }
        guard let record = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else { return }
        record.status = status
        try context.save()
    }

    func updateUsage(_ usage: UsageTotals, for sessionID: UUID) async throws {
        let predicate = #Predicate<SessionRecord> { $0.id == sessionID }
        guard let record = try context.fetch(FetchDescriptor<SessionRecord>(predicate: predicate)).first else { return }
        record.usage = usage
        try context.save()
    }

    // MARK: - Helpers

    private func snapshot(for record: SessionRecord) -> SessionSnapshot {
        let sessionID = record.id
        let turnPredicate = #Predicate<TurnRecord> { $0.sessionID == sessionID }
        let turns = (try? context.fetch(FetchDescriptor<TurnRecord>(
            predicate: turnPredicate,
            sortBy: [SortDescriptor(\.startedAt, order: .forward)]
        )).map { $0.entity }) ?? []

        let disagreementPredicate = #Predicate<DisagreementRecord> { $0.sessionID == sessionID }
        let disagreements = (try? context.fetch(FetchDescriptor<DisagreementRecord>(
            predicate: disagreementPredicate,
            sortBy: [SortDescriptor(\.roundIndex, order: .forward)]
        )).map { $0.entity }) ?? []

        return SessionSnapshot(
            id: record.id,
            title: record.title,
            question: record.question,
            createdAt: record.createdAt,
            completedAt: record.completedAt,
            status: record.status,
            phase: record.phase,
            hostMemberID: record.hostMemberID,
            hostMemberName: record.hostMemberName,
            participantIDs: record.participantIDs,
            roundsConfigured: record.roundsConfigured,
            turns: turns,
            disagreements: disagreements,
            result: record.result,
            usage: record.usage,
            followUps: record.followUps
        )
    }

    private static func makeTitle(from question: String) -> String {
        let cleaned = question.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "未命名讨论" }
        return String(cleaned.prefix(36)) + (cleaned.count > 36 ? "…" : "")
    }
}
