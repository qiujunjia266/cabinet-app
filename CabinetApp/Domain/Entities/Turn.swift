import Foundation

enum TurnKind: String, Codable, Sendable, Equatable {
    case analysis
    case challenge
    case response
    case hostSummary
}

enum TurnStatus: String, Codable, Sendable, Equatable {
    case succeeded
    case failed
    case skipped
}

struct TurnFailure: Codable, Sendable, Equatable {
    var code: String
    var message: String
    var retryCount: Int
}

struct Turn: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let sessionID: UUID
    var phase: DiscussionPhase
    var roundIndex: Int
    var memberID: UUID
    var memberName: String
    var kind: TurnKind
    var targetMemberID: UUID?
    var content: String
    var citedTurnIDs: [UUID]
    var status: TurnStatus
    var failure: TurnFailure?
    var promptTokens: Int?
    var completionTokens: Int?
    var latency: TimeInterval
    var startedAt: Date
    var finishedAt: Date?
}
