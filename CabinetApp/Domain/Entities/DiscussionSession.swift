import Foundation

enum DiscussionPhase: String, Codable, Sendable, Equatable {
    case initial
    case inquiry
    case summary
    case followUp
    case done
}

enum SessionStatus: String, Codable, Sendable, Equatable {
    case inProgress
    case paused
    case completed
    case terminated
    case failed
}

struct DiscussionConfig: Codable, Sendable, Equatable {
    var rounds: Int = 2
    var maxSummonsPerRound: Int = 3
    var maxConcurrentPerProvider: Int = 3
    var globalMaxConcurrent: Int = 6
    var requestTimeout: TimeInterval = 90
    var retryAttempts: Int = 3
    var retryBaseDelay: TimeInterval = 1.0
    var transcriptCharBudget: Int = 12_000
    var allowHostSelfSummon: Bool = false
}

struct UsageTotals: Codable, Sendable, Equatable {
    var promptTokens: Int = 0
    var completionTokens: Int = 0
    var isEstimated: Bool = false
    var totalLatency: TimeInterval = 0
}

struct SessionSnapshot: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var title: String
    var question: String
    var createdAt: Date
    var completedAt: Date?
    var status: SessionStatus
    var phase: DiscussionPhase
    var hostMemberID: UUID
    var hostMemberName: String
    var participantIDs: [UUID]
    var roundsConfigured: Int
    var turns: [Turn]
    var disagreements: [Disagreement]
    var result: StructuredResult?
    var usage: UsageTotals
    var followUps: [FollowUpRecord] = []
}
