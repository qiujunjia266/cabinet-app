import Foundation

@MainActor
protocol DiscussionWriting: Sendable {
    func createSession(question: String, host: Member, participantIDs: [UUID], config: DiscussionConfig) async throws -> UUID
    func appendTurn(_ turn: Turn, to sessionID: UUID) async throws
    func replaceTurn(_ turn: Turn, to sessionID: UUID) async throws
    func replaceDisagreements(_ items: [Disagreement], for sessionID: UUID, round: Int) async throws
    func updatePhase(_ phase: DiscussionPhase, for sessionID: UUID) async throws
    func updateStatus(_ status: SessionStatus, for sessionID: UUID) async throws
    func updateUsage(_ usage: UsageTotals, for sessionID: UUID) async throws
    func finalizeSession(_ sessionID: UUID, result: StructuredResult?, status: SessionStatus, usage: UsageTotals) async throws
    func appendFollowUp(_ record: FollowUpRecord, to sessionID: UUID) async throws
}
