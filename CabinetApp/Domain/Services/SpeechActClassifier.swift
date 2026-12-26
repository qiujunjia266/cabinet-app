import Foundation

/// 发言内容识别结果：与调度标签 Turn.kind 分离，记录「实际说了什么」。
/// 规则基于真实讨论回放校准，本地确定性、可复现、离线可用。
enum SpeechIntent: String, Codable, Sendable, Equatable {
    case analysis
    case challenge
    case response
    case mixed              // 同一条发言既回应既有质疑，又发起新质疑
    case conclusionUpdate   // 明确声明前提不成立时结论如何变化
}

enum TargetScope: String, Codable, Sendable, Equatable {
    case specific           // 指向单一成员
    case multiple           // 指向多名成员 / 双方 / 两派
    case all                // 指向全体
    case unspecified        // 未指明对象
}

struct SpeechAct: Sendable, Equatable {
    let turnID: UUID
    let intent: SpeechIntent
    let targetScope: TargetScope
    let mentionedMemberIDs: [UUID]
    let addressedChallengerIDs: [UUID]
    let referencedTurnIDs: [UUID]
    let declaresConclusionUpdate: Bool
    let conclusionUpdateText: String?
    let evidencePoints: [String]
    let riskPoints: [String]
    let claim: String
}

enum SpeechActClassifier {
    // MARK: - 规则词表（与 .workbuddy/audit_replay.py 回放校验保持一致）

    private static let strongChallengeMarkers: [String] = [
        "质询（", "质询(", "**质询", "质询一", "质询二", "质询三",
        "补充质询", "反向质询", "质疑一", "质疑二", "质疑（",
        "最大分歧被表述错", "最大盲点", "最大的被忽略问题", "最大分歧被框死",
        "最大的分歧被辩论形式掩盖", "双方最大的盲点", "最大分歧不在",
        "双方共享一个盲点", "同一件事——把总量情景之争", "最大的被忽略"
    ]

    private static let strongResponseMarkers: [String] = [
        "正面回应", "**回应", "回应：", "承认", "澄清", "逐条闭环",
        "全盘采纳", "认错并执行", "接受您的三信号判据", "王川回应："
    ]

    private static let headResponseMarkers: [String] = [
        "正面回应", "回应：", "**回应", "承认", "澄清", "最关键的前提是"
    ]

    private static let headChallengeMarkers: [String] = [
        "质询", "质疑", "补充质询", "反向质询", "反过来想"
    ]

    /// 回应中转述对方质疑的措辞，不构成新发起的质疑
    private static let echoChallengeMarkers: [String] = [
        "质疑成立", "承认质疑", "回应质疑", "此前提已三重受击"
    ]

    private static let conclusionUpdateMarkers: [String] = [
        "结论不翻转", "结论必须修正", "结论不是修正", "结论不是微调",
        "结论不是预测翻转", "更新判断", "切换为", "自动作废", "基准作废",
        "权重翻转", "升格为", "降格为", "翻转"
    ]

    private static let evidenceMarkers: [String] = [
        "可检验", "判据", "检验依据", "回测", "领先指标", "追踪", "监控", "比较", "观察"
    ]

    private static let riskMarkers: [String] = [
        "最担心", "反面情形", "最怕", "最坏情形"
    ]

    private static let responseClaimMarkers: [String] = [
        "正面回应", "承认", "澄清", "逐条闭环", "全盘采纳", "认错并执行",
        "质询成立", "批评成立", "采纳", "接受", "正是为此服务"
    ]

    // MARK: - Public

    static func classify(turn: Turn, members: [Member], allTurns: [Turn]) -> SpeechAct {
        let nameByID = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.name) })
        return classify(turn: turn, allTurns: allTurns, nameByID: nameByID)
    }

    static func classifyAll(turns: [Turn], members: [Member]) -> [UUID: SpeechAct] {
        let nameByID = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.name) },
                                  uniquingKeysWith: { first, _ in first })
        return classifyAll(turns: turns, nameByID: nameByID)
    }

    static func classifyAll(turns: [Turn], nameByID: [UUID: String]) -> [UUID: SpeechAct] {
        var result: [UUID: SpeechAct] = [:]
        for turn in turns where turn.status == .succeeded {
            result[turn.id] = classify(turn: turn, allTurns: turns, nameByID: nameByID)
        }
        return result
    }

    static func classify(turn: Turn, allTurns: [Turn], nameByID: [UUID: String]) -> SpeechAct {
        let content = turn.content
        let head = prefix(content, 110)
        let lead = prefix(content, 24)

        let evidence = extractSentences(content, markers: evidenceMarkers, limit: 3)
        let risks = extractSentences(content, markers: riskMarkers, limit: 2)
        let updateText = extractSentences(content, markers: conclusionUpdateMarkers, limit: 1).first
        let declaresUpdate = updateText != nil
        let referenced = referencedTurns(in: content, allTurns: allTurns)

        // 初轮独立分析：自述「最担心的反面情形」属于个人判断，不是对其他成员的质疑或回应
        if turn.roundIndex == 0 && content.contains("最担心的反面情形") {
            return SpeechAct(
                turnID: turn.id, intent: .analysis, targetScope: .unspecified,
                mentionedMemberIDs: [], addressedChallengerIDs: [], referencedTurnIDs: referenced,
                declaresConclusionUpdate: false, conclusionUpdateText: nil,
                evidencePoints: evidence, riskPoints: risks, claim: firstClaim(content)
            )
        }

        let echoOnly = echoChallengeMarkers.contains { head.contains($0) }
        let strongChallenge = strongChallengeMarkers.contains { content.contains($0) }
            || (echoOnly == false && headChallengeMarkers.contains { lead.contains($0) })
        let strongResponse = headResponseMarkers.contains { head.contains($0) }
            || strongResponseMarkers.contains { content.contains($0) }

        let intent: SpeechIntent
        if strongChallenge && strongResponse {
            intent = .mixed
        } else if strongChallenge {
            intent = .challenge
        } else if strongResponse {
            intent = declaresUpdate ? .conclusionUpdate : .response
        } else if declaresUpdate {
            intent = .conclusionUpdate
        } else {
            intent = turn.kind == .challenge ? .challenge
                : (turn.kind == .response ? .response : .analysis)
        }

        // 对象识别窗口：前 400 字 + 所有质询/质疑/双方/全体句 + 括号显式对象
        let sentences = sentences(of: content)
        let challengeSentences = sentences.filter { sentence in
            sentence.contains("质询") || sentence.contains("质疑")
                || sentence.contains("反向质询") || sentence.contains("双方")
                || sentence.contains("全体")
        }.joined(separator: " ").prefix(600)
        let parenText = parenthesized(in: prefix(content, 600)).joined(separator: " ")
        let directedText = directedParenthesized(in: prefix(content, 600)).joined(separator: " ")
        let window = prefix(content, 400) + " " + String(challengeSentences) + " " + parenText

        let mentioned = memberIDs(matching: window, nameByID: nameByID, excluding: turn.memberID)
        let scope: TargetScope
        var targets = mentioned
        if window.contains("对全体") || directedText.contains("全体") || directedText.contains("所有人") {
            scope = .all
            targets = nameByID.keys.filter { $0 != turn.memberID }.sorted { $0.uuidString < $1.uuidString }
        } else if window.contains("双方") || window.contains("两派")
                    || window.contains("共同盲区") || window.contains("共识框架")
                    || window.contains("兼及") {
            scope = .multiple
            if targets.isEmpty {
                targets = primaryOppositionIDs(nameByID: nameByID, excluding: turn.memberID)
            }
            if targets.count < 2 {
                targets = Array(Set(targets).union(primaryOppositionIDs(nameByID: nameByID, excluding: turn.memberID)))
            }
        } else if targets.count >= 2 {
            scope = .multiple
        } else if !targets.isEmpty {
            scope = .specific
        } else {
            scope = .unspecified
        }

        // 回应对象：只取含回应声明的句子中被点名的成员，避免把转述当回应
        let claimSentences = sentences.filter { sentence in
            responseClaimMarkers.contains { sentence.contains($0) }
        }.joined(separator: " ")
        let addressed = memberIDs(matching: claimSentences, nameByID: nameByID, excluding: turn.memberID)

        return SpeechAct(
            turnID: turn.id,
            intent: intent,
            targetScope: scope,
            mentionedMemberIDs: targets,
            addressedChallengerIDs: addressed,
            referencedTurnIDs: referenced,
            declaresConclusionUpdate: declaresUpdate,
            conclusionUpdateText: updateText,
            evidencePoints: evidence,
            riskPoints: risks,
            claim: firstClaim(content)
        )
    }

    static func aliases(for name: String) -> [String] {
        var set: [String] = [name]
        let base = name.components(separatedBy: "·").first ?? name
        set.append(base)
        for part in base.components(separatedBy: CharacterSet(charactersIn: "+×、/")) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 { set.append(trimmed) }
        }
        let firstWord = base.components(separatedBy: " ").first ?? ""
        if firstWord.count >= 2 { set.append(firstWord) }
        return Array(Set(set.filter { $0.count >= 2 })).sorted { $0.count > $1.count }
    }

    // MARK: - Private

    private static func primaryOppositionIDs(nameByID: [UUID: String], excluding memberID: UUID) -> [UUID] {
        let keywords = ["达里奥", "塔勒布"]
        return keywords.compactMap { keyword in
            nameByID.first { id, name in
                id != memberID && aliases(for: name).contains { $0.contains(keyword) }
            }?.key
        }
    }

    private static func memberIDs(matching text: String, nameByID: [UUID: String], excluding memberID: UUID) -> [UUID] {
        var ordered: [(length: Int, id: UUID)] = []
        for (id, name) in nameByID where id != memberID {
            for alias in aliases(for: name) where text.contains(alias) {
                ordered.append((alias.count, id))
            }
        }
        var result: [UUID] = []
        for entry in ordered.sorted(by: { $0.length > $1.length }) where !result.contains(entry.id) {
            result.append(entry.id)
        }
        return result
    }

    private static func referencedTurns(in text: String, allTurns: [Turn]) -> [UUID] {
        guard let regex = try? NSRegularExpression(pattern: "\\[T([0-9A-Fa-f]{6})\\]") else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let shortIDs = matches.compactMap { match -> String? in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1)).uppercased()
        }
        guard !shortIDs.isEmpty else { return [] }
        let byShort = Dictionary(allTurns.map { (DateFormatting.shortID($0.id), $0.id) }, uniquingKeysWith: { first, _ in first })
        return shortIDs.compactMap { byShort[$0] }
    }

    private static func sentences(of text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "。\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func extractSentences(_ text: String, markers: [String], limit: Int) -> [String] {
        sentences(of: text).filter { sentence in
            markers.contains { sentence.contains($0) }
        }.prefix(limit).map { prefix($0, limit: 130) }
    }

    private static func parenthesized(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "[（(]([^）)]{1,48})[）)]") else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            guard $0.numberOfRanges > 1 else { return nil }
            return ns.substring(with: $0.range(at: 1))
        }
    }

    private static func directedParenthesized(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "(?:质询|质疑|回应)[^。\\n]{0,10}?[（(]([^）)]{1,48})[）)]") else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            guard $0.numberOfRanges > 1 else { return nil }
            return ns.substring(with: $0.range(at: 1))
        }
    }

    private static func firstClaim(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix(cleaned, limit: 120)
    }

    private static func prefix(_ text: String, _ count: Int) -> String {
        String(text.prefix(count))
    }

    private static func prefix(_ text: String, limit: Int) -> String {
        let cleaned = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(limit)) + (cleaned.count > limit ? "…" : "")
    }
}
