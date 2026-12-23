import Foundation

enum SummonMode: String, Codable, Sendable, Equatable {
    case challenge
    case response
}

struct Summon: Codable, Sendable, Equatable {
    var memberID: UUID
    var mode: SummonMode
    var targetMemberID: UUID?
    var aboutDisagreementIndex: Int?
    var instruction: String
}

struct DisagreementDraft: Codable, Sendable, Equatable {
    var title: String
    var detail: String
    var positions: [DisagreementPosition]
    var relatedTurnIDs: [UUID]
    var severity: DisagreementSeverity
}

struct HostDirection: Codable, Sendable, Equatable {
    var disagreements: [DisagreementDraft]
    var summons: [Summon]
    var converged: Bool
    var hostNote: String?
}
