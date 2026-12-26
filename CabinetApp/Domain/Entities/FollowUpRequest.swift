import Foundation

/// 二次讨论发起方式：用户可自由追问，也可点名任意一名或多名角色发起辩论 / 补充质询。
enum FollowUpMode: String, Codable, Sendable, Equatable {
    case question      // 围绕同一问题或已总结结论继续提问，由主持人组织点名
    case debate        // 指定角色二次辩论（互相质询 + 被质疑者回应）
    case challenge     // 指定角色补充质询 / 补充发言
}

struct FollowUpRequest: Sendable, Equatable {
    var mode: FollowUpMode
    var targetMemberIDs: [UUID]
    var text: String
    var priorConclusion: String?

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 持久化的追问记录，供复盘与导出查看「讨论如何一步步推进」。
struct FollowUpRecord: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let createdAt: Date
    let mode: FollowUpMode
    let targetMemberNames: [String]
    let text: String
    let startRound: Int
    let endRound: Int
}
