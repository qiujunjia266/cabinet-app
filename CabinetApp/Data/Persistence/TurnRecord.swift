import Foundation
import SwiftData

@Model
final class TurnRecord {
    var id: UUID
    var sessionID: UUID
    var phaseRaw: String
    var roundIndex: Int
    var memberID: UUID
    var memberName: String
    var kindRaw: String
    var targetMemberID: UUID?
    var content: String
    var citedTurnIDsData: Data
    var statusRaw: String
    var failureData: Data?
    var promptTokens: Int?
    var completionTokens: Int?
    var latency: Double
    var startedAt: Date
    var finishedAt: Date?

    init(turn: Turn) {
        self.id = turn.id
        self.sessionID = turn.sessionID
        self.phaseRaw = turn.phase.rawValue
        self.roundIndex = turn.roundIndex
        self.memberID = turn.memberID
        self.memberName = turn.memberName
        self.kindRaw = turn.kind.rawValue
        self.targetMemberID = turn.targetMemberID
        self.content = turn.content
        self.citedTurnIDsData = (try? JSONEncoder().encode(turn.citedTurnIDs)) ?? Data()
        self.statusRaw = turn.status.rawValue
        self.failureData = try? JSONEncoder().encode(turn.failure)
        self.promptTokens = turn.promptTokens
        self.completionTokens = turn.completionTokens
        self.latency = turn.latency
        self.startedAt = turn.startedAt
        self.finishedAt = turn.finishedAt
    }

    var entity: Turn {
        Turn(
            id: id,
            sessionID: sessionID,
            phase: DiscussionPhase(rawValue: phaseRaw) ?? .initial,
            roundIndex: roundIndex,
            memberID: memberID,
            memberName: memberName,
            kind: TurnKind(rawValue: kindRaw) ?? .analysis,
            targetMemberID: targetMemberID,
            content: content,
            citedTurnIDs: (try? JSONDecoder().decode([UUID].self, from: citedTurnIDsData)) ?? [],
            status: TurnStatus(rawValue: statusRaw) ?? .succeeded,
            failure: failureData.flatMap { try? JSONDecoder().decode(TurnFailure.self, from: $0) },
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            latency: latency,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
    }
}
