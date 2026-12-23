import Foundation
import SwiftData

@Model
final class DisagreementRecord {
    var id: UUID
    var sessionID: UUID
    var roundIndex: Int
    var title: String
    var detail: String
    var positionsData: Data
    var relatedTurnIDsData: Data
    var severityRaw: String

    init(disagreement: Disagreement) {
        self.id = disagreement.id
        self.sessionID = disagreement.sessionID
        self.roundIndex = disagreement.roundIndex
        self.title = disagreement.title
        self.detail = disagreement.detail
        self.positionsData = (try? JSONEncoder().encode(disagreement.positions)) ?? Data()
        self.relatedTurnIDsData = (try? JSONEncoder().encode(disagreement.relatedTurnIDs)) ?? Data()
        self.severityRaw = disagreement.severity.rawValue
    }

    var entity: Disagreement {
        Disagreement(
            id: id,
            sessionID: sessionID,
            roundIndex: roundIndex,
            title: title,
            detail: detail,
            positions: (try? JSONDecoder().decode([DisagreementPosition].self, from: positionsData)) ?? [],
            relatedTurnIDs: (try? JSONDecoder().decode([UUID].self, from: relatedTurnIDsData)) ?? [],
            severity: DisagreementSeverity(rawValue: severityRaw) ?? .medium
        )
    }
}
