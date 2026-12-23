import Foundation

enum DisagreementSeverity: String, Codable, Sendable, Equatable {
    case high
    case medium
    case low
}

struct DisagreementPosition: Codable, Sendable, Equatable {
    var memberID: UUID
    var memberName: String
    var stance: String
}

struct Disagreement: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let sessionID: UUID
    var roundIndex: Int
    var title: String
    var detail: String
    var positions: [DisagreementPosition]
    var relatedTurnIDs: [UUID]
    var severity: DisagreementSeverity
}
