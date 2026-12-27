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

/// 结论变化方向：区分「明确声明不翻转」与「实质修正 / 翻转」，避免把否定措辞混计为结论变化。
enum ConclusionChangeDirection: String, Codable, Sendable, Equatable {
    case none
    case noFlip
    case conditional
    case flip
}

struct SpeechAct: Sendable, Equatable {
    let turnID: UUID
    let intent: SpeechIntent
    let targetScope: TargetScope
    let mentionedMemberIDs: [UUID]
    let addressedChallengerIDs: [UUID]
    let addressedChallengeIDs: [UUID]
    let referencedTurnIDs: [UUID]
    let declaresConclusionUpdate: Bool
    let conclusionChangeDirection: ConclusionChangeDirection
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

    /// 实质结论变化措辞；「结论不翻转 / 不推翻」等否定措辞不在此列，另由 conclusionChangeDirection 单独判定
    private static let conclusionUpdateMarkers: [String] = [
        "结论必须修正", "结论不是修正", "结论不是微调",
        "结论不是预测翻转", "更新判断", "切换为", "自动作废", "基准作废",
        "权重翻转", "升格为", "降格为", "降级为", "作废", "修正为", "翻转", "推翻"
    ]

    private static let noFlipMarkers: [String] = [
        "结论不翻转", "不翻转", "不推翻", "不是推翻", "不会翻转", "并非翻转", "不作推翻"
    ]

    private static let flipMarkers: [String] = [
        "结论必须修正", "权重翻转", "基准作废", "自动作废", "作废"
    ]

    private static let conditionalUpdateMarkers: [String] = [
        "降级为", "降格为", "升格为", "切换为", "更新判断", "修正为",
        "结论不是修正", "结论不是微调", "结论不是预测翻转", "翻转", "推翻"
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
        let nameByID = Dictionary(members.map { ($0.id, $0.name) },
                                  uniquingKeysWith: { first, _ in first })
        return classify(turn: turn, allTurns: allTurns, nameByID: nameByID)
    }

    static func classifyAll(turns: [Turn], members: [Member]) -> [UUID: SpeechAct] {
        let nameByID = Dictionary(members.map { ($0.id, $0.name) },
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
        let turnByShortID = Dictionary(
            allTurns.map { (DateFormatting.shortID($0.id), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let evidence = extractSentences(content, markers: evidenceMarkers, limit: 3)
        let risks = extractSentences(content, markers: riskMarkers, limit: 2)
        let referenced = referencedTurns(in: content, allTurns: allTurns)

        // 初轮独立分析不存在「相对他人前提的结论变化」：即使文本含「切换为 / 修正为」等词，
        // 也不得计入结论变化声明，否则初轮会把结论变化计数虚高（如 [T3D16D2] BUG）。
        if turn.roundIndex == 0 && turn.kind == .analysis {
            return SpeechAct(
                turnID: turn.id, intent: .analysis, targetScope: .unspecified,
                mentionedMemberIDs: [], addressedChallengerIDs: [], addressedChallengeIDs: [],
                referencedTurnIDs: referenced,
                declaresConclusionUpdate: false, conclusionChangeDirection: .none, conclusionUpdateText: nil,
                evidencePoints: evidence, riskPoints: risks, claim: firstClaim(content)
            )
        }

        let direction = conclusionChangeDirection(in: content)
        let declaresUpdate = direction == .conditional || direction == .flip
        let updateText = declaresUpdate
            ? extractSentences(content, markers: conclusionUpdateMarkers, limit: 1).first
            : nil

        let echoOnly = echoChallengeMarkers.contains { head.contains($0) }
        let strongChallenge = strongChallengeMarkers.contains { content.contains($0) }
            || (echoOnly == false && headChallengeMarkers.contains { lead.contains($0) })
        let headHasResponseMarker = headResponseMarkers.contains { head.contains($0) }
        let contentHasStrongResponseMarker = strongResponseMarkers.contains { content.contains($0) }
        let strongResponse = headHasResponseMarker || contentHasStrongResponseMarker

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
        // 显式定向括号（如「质询（汪华·时机判断）」）优先决定范围，
        // 不再被正文里「触发条件对全体竞争者同时成立」这类描述性短语误扩成全体质疑。
        let explicitTargets = memberIDs(matching: directedText, nameByID: nameByID, excluding: turn.memberID)
        let explicitAll = directedText.contains("全体") || directedText.contains("所有人")
            || isExplicitAllAddress(in: window)
        let scope: TargetScope
        var targets = mentioned
        if explicitAll {
            scope = .all
            targets = nameByID.keys.filter { $0 != turn.memberID }.sorted { $0.uuidString < $1.uuidString }
        } else if !explicitTargets.isEmpty {
            scope = explicitTargets.count >= 2 ? .multiple : .specific
            targets = explicitTargets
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

        // 回应对象：前 200 字 + 所有含回应声明的句子，兼容「正面回应 [Txxxx]」标记与姓名跨行
        let claimSentences = sentences.filter { sentence in
            responseClaimMarkers.contains { sentence.contains($0) }
        }.joined(separator: " ")
        let isResponseContext = headHasResponseMarker || contentHasStrongResponseMarker || turn.kind == .response
        let addressedWindow = prefix(content, 200) + " " + claimSentences
        var addressed = isResponseContext
            ? memberIDs(matching: addressedWindow, nameByID: nameByID, excluding: turn.memberID)
            : memberIDs(matching: claimSentences, nameByID: nameByID, excluding: turn.memberID)

        // 回应语境下把被引用的 [T短ID] 反查为原发言作者，补齐跨行漏记的回应对象
        var addressedChallengeIDs: [UUID] = []
        if isResponseContext {
            var seenIDs: Set<UUID> = []
            for refID in referenced {
                guard refID != turn.id, seenIDs.insert(refID).inserted else { continue }
                addressedChallengeIDs.append(refID)
                if let authorID = turnByShortID[DateFormatting.shortID(refID)]?.memberID,
                   authorID != turn.memberID,
                   !addressed.contains(authorID) {
                    addressed.append(authorID)
                }
            }
        }

        return SpeechAct(
            turnID: turn.id,
            intent: intent,
            targetScope: scope,
            mentionedMemberIDs: targets,
            addressedChallengerIDs: addressed,
            addressedChallengeIDs: addressedChallengeIDs,
            referencedTurnIDs: referenced,
            declaresConclusionUpdate: declaresUpdate,
            conclusionChangeDirection: direction,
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

    /// 兼容 `[Txxxxxx]`、`[xxxxxx]`、「正面回应 AEB89E」等漏 T / 5~6 位短 ID：
    /// 真实发言常漏写 T 或少一位，旧正则只认 T + 恰好 6 位，导致引用与质疑闭环漏记（如 [T070B79] / [T97EC4F]）。
    private static func referencedTurns(in text: String, allTurns: [Turn]) -> [UUID] {
        let pattern = "\\[T?([0-9A-Fa-f]{5,6})\\]|(?:正面回应|回应|引用|对应|针对)[^。\\n]{0,6}?T?([0-9A-Fa-f]{5,6})(?![0-9A-Fa-f])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var shortIDs: [String] = []
        for match in matches {
            guard match.numberOfRanges > 2 else { continue }
            let range = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
            guard range.location != NSNotFound else { continue }
            let id = ns.substring(with: range).uppercased()
            if !shortIDs.contains(id) { shortIDs.append(id) }
        }
        guard !shortIDs.isEmpty else { return [] }
        let byShort = Dictionary(allTurns.map { (DateFormatting.shortID($0.id), $0.id) }, uniquingKeysWith: { first, _ in first })
        var result: [UUID] = []
        for shortID in shortIDs {
            let id = byShort[shortID]
                ?? (shortID.count == 5 ? byShort.first { $0.key.hasPrefix(shortID) }?.value : nil)
            if let id, !result.contains(id) { result.append(id) }
        }
        return result
    }

    /// 判定结论变化方向：先剔除「不翻转 / 不推翻」否定措辞，再判断是否出现实质修正或翻转
    private static func conclusionChangeDirection(in content: String) -> ConclusionChangeDirection {
        var cleaned = content
        for marker in noFlipMarkers {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }
        let hasSubstantive = (flipMarkers + conditionalUpdateMarkers).contains { cleaned.contains($0) }
        if !hasSubstantive {
            return noFlipMarkers.contains { content.contains($0) } ? .noFlip : .none
        }
        if flipMarkers.contains(where: { cleaned.contains($0) }) { return .flip }
        if conditionalUpdateMarkers.contains(where: { cleaned.contains($0) }) { return .conditional }
        return .none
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

    /// 只认明确面向全场的号召（「质询（全体成员）」「向全体成员」「请所有人」等），
    /// 避免「对全体竞争者」「对全体应用」这类描述性短语把定向质询误判为 .all。
    private static func isExplicitAllAddress(in text: String) -> Bool {
        let pattern = "(?:质询|质疑|回应|请|向|对|面向)[（(]?\\s*(?:全体成员|全体内阁|全体|所有人|大家)(?:[）)]|[，,。：:\\s]|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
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
