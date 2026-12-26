import Foundation
import SwiftData

@Model
final class SessionRecord {
    var id: UUID
    var title: String
    var question: String
    var createdAt: Date
    var completedAt: Date?
    var statusRaw: String
    var phaseRaw: String
    var hostMemberID: UUID
    var hostMemberName: String
    var participantIDsData: Data
    var roundsConfigured: Int
    var resultData: Data?
    var usageData: Data
    var configData: Data
    var followUpsData: Data = Data()

    init(
        id: UUID,
        title: String,
        question: String,
        createdAt: Date = Date(),
        host: Member,
        participantIDs: [UUID],
        config: DiscussionConfig
    ) {
        self.id = id
        self.title = title
        self.question = question
        self.createdAt = createdAt
        self.completedAt = nil
        self.statusRaw = SessionStatus.inProgress.rawValue
        self.phaseRaw = DiscussionPhase.initial.rawValue
        self.hostMemberID = host.id
        self.hostMemberName = host.name
        self.participantIDsData = (try? JSONEncoder().encode(participantIDs)) ?? Data()
        self.roundsConfigured = config.rounds
        self.resultData = nil
        self.usageData = (try? JSONEncoder().encode(UsageTotals())) ?? Data()
        self.configData = (try? JSONEncoder().encode(config)) ?? Data()
        self.followUpsData = (try? JSONEncoder().encode([FollowUpRecord]())) ?? Data()
    }

    var status: SessionStatus {
        get { SessionStatus(rawValue: statusRaw) ?? .inProgress }
        set { statusRaw = newValue.rawValue }
    }

    var phase: DiscussionPhase {
        get { DiscussionPhase(rawValue: phaseRaw) ?? .initial }
        set { phaseRaw = newValue.rawValue }
    }

    var result: StructuredResult? {
        get {
            guard let data = resultData else { return nil }
            return try? JSONDecoder().decode(StructuredResult.self, from: data)
        }
        set {
            resultData = try? JSONEncoder().encode(newValue)
        }
    }

    var usage: UsageTotals {
        get { (try? JSONDecoder().decode(UsageTotals.self, from: usageData)) ?? UsageTotals() }
        set { usageData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var participantIDs: [UUID] {
        get { (try? JSONDecoder().decode([UUID].self, from: participantIDsData)) ?? [] }
        set { participantIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var config: DiscussionConfig {
        get { (try? JSONDecoder().decode(DiscussionConfig.self, from: configData)) ?? DiscussionConfig() }
        set { configData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var followUps: [FollowUpRecord] {
        get { (try? JSONDecoder().decode([FollowUpRecord].self, from: followUpsData)) ?? [] }
        set { followUpsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}
