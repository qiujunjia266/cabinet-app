import Foundation

/// 二次讨论发起方式：用户可自由追问，也可点名任意一名或多名角色发起辩论 / 补充质询。
enum FollowUpMode: String, Codable, Sendable, Equatable {
    case question      // 围绕同一问题或已总结结论继续提问，由主持人组织点名
    case debate        // 指定角色二次辩论（互相质询 + 被质疑者回应）
    case challenge     // 指定角色补充质询 / 补充发言
}

/// 追问结果的处置意图：区分「新开一轮质疑」与「对既有未闭环质疑逐条收尾」。
enum FollowUpOutcomeIntent: String, Sendable, Equatable {
    case newRound
    case closeUnresolved
    case closeSpecific
}

struct FollowUpRequest: Sendable, Equatable {
    var mode: FollowUpMode
    var targetMemberIDs: [UUID]
    var text: String
    var priorConclusion: String?

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从用户指令中提取 [T短ID]（统一大写），用于定向收尾指定质疑。
    var referencedChallengeShortIDs: [String] {
        guard let regex = try? NSRegularExpression(pattern: "\\[T([0-9A-Fa-f]{6})\\]") else { return [] }
        let ns = trimmedText as NSString
        let matches = regex.matches(in: trimmedText, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            let id = ns.substring(with: match.range(at: 1)).uppercased()
            if !result.contains(id) { result.append(id) }
        }
        return result
    }

    /// 识别用户是否要求对既有未闭环质疑收尾，而非发起新一轮质疑。
    var outcomeIntent: FollowUpOutcomeIntent {
        let closingWords = [
            "收尾", "收口", "收束", "闭环", "闭关", "结案",
            "未闭环", "未闭关", "逐条回应", "正面回应", "回应未"
        ]
        guard closingWords.contains(where: { trimmedText.contains($0) }) else {
            return .newRound
        }
        if !referencedChallengeShortIDs.isEmpty || !targetMemberIDs.isEmpty {
            return .closeSpecific
        }
        return .closeUnresolved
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
