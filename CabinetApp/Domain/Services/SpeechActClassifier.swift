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
        "结论必须修正", "更新判断", "切换为", "自动作废", "基准作废",
        "权重翻转", "升格为", "降格为", "降级为", "作废", "修正为", "翻转", "推翻"
    ]

    private static let noFlipMarkers: [String] = [
        "结论不翻转", "不翻转", "不推翻", "不是推翻", "不会翻转", "并非翻转", "不作推翻",
        "而非推翻", "而非翻转", "属强化而非"
    ]

    private static let flipMarkers: [String] = [
        "结论必须修正", "权重翻转", "基准作废", "自动作废", "作废"
    ]

    private static let conditionalUpdateMarkers: [String] = [
        "降级为", "降格为", "升格为", "切换为", "更新判断", "修正为",
        "翻转", "推翻"
    ]

    /// 无条件实质翻转断言：用于「结论不翻转」声明中甄别真正推翻基准的例外
    private static let strictFlipMarkers: [String] = [
        "结论必须修正", "权重翻转", "基准作废"
    ]

    /// 条件从句与结果连接词：剔除「若……则……」类证伪线，避免条件性假设计为实质结论变化
    private static let conditionalClauseMarkers: [String] = [
        "若", "如果", "一旦", "假设", "除非", "届时", "前提失效后"
    ]
    private static let conditionalConsequentMarkers: [String] = [
        "则", "就", "即", "应", "需", "必须", "——"
    ]

    /// 只认明确的可检验判据措辞，避免「观察仓」「仅观察」被误算为可检验依据
    private static let evidenceMarkers: [String] = [
        "可检验依据", "检验依据", "可检验", "判据", "回测", "领先指标", "证伪线", "观测时点", "检验标准"
    ]

    private static let riskMarkers: [String] = [
        "最担心", "反面情形", "最怕", "最坏情形"
    ]

    /// 转述他人列出的反面情形、对他人风险的评论，不是本人自述风险
    private static let otherRiskMarkers: [String] = [
        "你自己列出", "你自列", "你列出的", "对方列出", "其自列", "所说的反面情形", "反面情形——「",
        "其最担心", "其所担心", "他最担心", "我将其升格", "而非作为反面情形", "反面情形罗列",
        "恰自证我论", "其反面情形", "上述反面情形", "该反面情形"
    ]

    private static let selfRiskMarkers: [String] = [
        "我担心", "我最怕", "我最大的担忧", "最担心的一个反面情形", "最担心的反面情形"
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
        let risks = selfRiskSentences(content)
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
        // 只看开头 60 字窗口：正文转述「承认 / 澄清 / 接受」不代表本条发言是回应，
        // 避免纯质询因提到对方「承认」而被误标 .mixed。
        let responseHead = prefix(content, 60)
        let strongResponse = headHasResponseMarker
            || strongResponseMarkers.contains { responseHead.contains($0) }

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
        let isResponseContext = strongResponse || turn.kind == .response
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

    /// 判定结论变化方向：先剔除条件从句（证伪线/触发条件），再在剩余断言句中判定实质修正或翻转。
    /// 明确声明「结论不翻转」时，除非存在不含「不翻转」且非条件的强翻转断言，否则一律不计入结论变化。
    private static func conclusionChangeDirection(in content: String) -> ConclusionChangeDirection {
        let clauses = content.components(separatedBy: CharacterSet(charactersIn: "。；\n"))
        let assertiveClauses: [String] = clauses.compactMap { raw in
            let clause = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clause.isEmpty else { return nil }
            let isConditional = conditionalClauseMarkers.contains { clause.contains($0) }
                && conditionalConsequentMarkers.contains { clause.contains($0) }
            guard !isConditional else { return nil }
            var cleaned = clause
            for marker in noFlipMarkers {
                cleaned = cleaned.replacingOccurrences(of: marker, with: "")
            }
            return cleaned
        }

        let explicitNoFlip = content.contains("结论不翻转")
            || content.contains("结论：不翻转")
            || content.contains("结论声明：结论不翻转")
        let hasStrictFlipAssertion = assertiveClauses.contains { clause in
            !clause.contains("不翻转") && strictFlipMarkers.contains { clause.contains($0) }
        }
        if explicitNoFlip && !hasStrictFlipAssertion {
            return .noFlip
        }
        if assertiveClauses.contains(where: { clause in flipMarkers.contains { clause.contains($0) } }) {
            return .flip
        }
        if assertiveClauses.contains(where: { clause in conditionalUpdateMarkers.contains { clause.contains($0) } }) {
            return .conditional
        }
        if noFlipMarkers.contains(where: { content.contains($0) }) {
            return .noFlip
        }
        return .none
    }

    private struct SentenceUnit {
        let text: String
        /// 当编号项紧跟「可检验依据：」等标题行时继承标题的证据属性
        let markerHint: String?
    }

    /// 标题与正文分离：逐行扫描，把纯标题行与其紧随的非空行用「：」合并（避免重复冒号）；
    /// 若此后紧跟 ①②③ / "- " 编号项，则编号项各自继承标题的证据属性，避免多层列举被漏抽。
    private static func sentenceUnits(of text: String) -> [SentenceUnit] {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
        let lines = cleaned.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var units: [SentenceUnit] = []
        var activeEvidenceHeading: String? = nil
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.isEmpty {
                index += 1
                continue
            }
            if isPureHeading(line) {
                let heading = line.trimmingCharacters(in: CharacterSet(charactersIn: "：: \n"))
                let carriesEvidence = evidenceMarkers.contains { line.contains($0) }
                var next = index + 1
                while next < lines.count && lines[next].isEmpty { next += 1 }
                if next < lines.count {
                    var items: [String] = []
                    var cursor = next
                    while cursor < lines.count {
                        let candidate = lines[cursor]
                        if candidate.isEmpty {
                            if cursor + 1 < lines.count && isEnumeratedItem(lines[cursor + 1]) {
                                cursor += 1
                                continue
                            }
                            break
                        }
                        guard isEnumeratedItem(candidate) else { break }
                        items.append(candidate)
                        cursor += 1
                    }
                    if !items.isEmpty {
                        let hint = carriesEvidence ? line : nil
                        for item in items {
                            let pieces = splitSentences(item)
                            if let first = pieces.first {
                                // 证据属性只赋予编号项的首句，避免项内「？」后的后半句再占一个证据名额
                                units.append(SentenceUnit(text: first.text, markerHint: hint))
                                units.append(contentsOf: pieces.dropFirst())
                            }
                        }
                        activeEvidenceHeading = hint
                        index = cursor
                    } else {
                        let body = lines[next]
                        let joined = body.hasPrefix("：") ? heading + body : heading + "：" + body
                        units.append(contentsOf: splitSentences(joined))
                        activeEvidenceHeading = carriesEvidence ? line : nil
                        index = next + 1
                    }
                } else {
                    units.append(contentsOf: splitSentences(line))
                    activeEvidenceHeading = nil
                    index += 1
                }
            } else {
                let hint = isEnumeratedItem(line) ? activeEvidenceHeading : nil
                units.append(contentsOf: splitSentences(line, hint: hint))
                if !isEnumeratedItem(line) { activeEvidenceHeading = nil }
                index += 1
            }
        }
        return units
    }

    private static func isEnumeratedItem(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: CharacterSet(charactersIn: "-·• "))
        if s.hasPrefix("①") || s.hasPrefix("②") || s.hasPrefix("③")
            || s.hasPrefix("④") || s.hasPrefix("⑤") || s.hasPrefix("⑥") { return true }
        return line.hasPrefix("- ") || line.hasPrefix("1.") || line.hasPrefix("2.") || line.hasPrefix("3.")
    }

    private static func splitSentences(_ block: String, hint: String? = nil) -> [SentenceUnit] {
        block.components(separatedBy: CharacterSet(charactersIn: "。！？；\n"))
            .map { raw in
                raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-·• "))
            }
            .filter { $0.count >= 8 && !isPureHeading($0) }
            .map { SentenceUnit(text: $0, markerHint: hint) }
    }

    /// 仅「以冒号结尾」或「整句仅编号+标题词（冒号后无 ≥4 字正文）」时判为纯标题；
    /// 「③最担心的反面情形：政策催生的伪蓝海」这类标题+短正文属于合法业务句。
    private static func isPureHeading(_ text: String) -> Bool {
        var s = text.replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "-·• "))
        guard !s.isEmpty else { return false }
        if let colon = s.firstIndex(of: "：") {
            let body = s[s.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            return body.count < 4
        }
        if s.hasSuffix(":") { return true }
        // 仅 ①②③ 编号 + 标题词（如「③最担心的反面情形」「②最关键推理依据」）
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count <= 22, !s.contains("。"), !s.contains("，"), !s.contains("、") else { return false }
        let headingWords = [
            "核心判断", "推理依据", "入局方法", "反面情形", "最担心", "可检验依据",
            "替代判断", "结论声明", "修正声明", "质询", "回应", "风险", "检验线",
            "权重翻转线", "框架维持线", "死因排序", "最可行类型", "入局方式不变"
        ]
        return headingWords.contains { s.contains($0) }
    }

    /// 合并标题后，风险句若以「③最担心的反面情形：」等章节标题起首，剥掉标题只留业务正文
    private static func stripLeadingRiskHeading(_ sentence: String) -> String {
        guard let colon = sentence.firstIndex(of: "：") else { return sentence }
        let head = String(sentence[..<colon])
        let normalized = String(head.trimmingCharacters(in: CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩"))
            .trimmingCharacters(in: .whitespacesAndNewlines))
        let riskHeadings = ["最担心的反面情形", "最担心", "反面情形", "最怕", "最坏情形"]
        guard riskHeadings.contains(where: { normalized == $0 || normalized.hasSuffix($0) }) else {
            return sentence
        }
        let body = String(sentence[sentence.index(after: colon)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? sentence : body
    }

    /// 只从本人自述风险句抽取：不切掉「③最担心」标记，先判整句是否自述风险
    /// （含「③最担心 / 最担心 / 我担心 / 反面情形」且不含转述他人措辞），
    /// 再用 stripLeadingRiskHeading 剥掉冗余标题前缀，保留冒号后业务正文。
    private static func selfRiskSentences(_ content: String) -> [String] {
        var result: [String] = []
        for raw in sentences(of: content) {
            guard !otherRiskMarkers.contains(where: { raw.contains($0) }),
                  (riskMarkers + selfRiskMarkers).contains(where: { raw.contains($0) }) else { continue }
            let sentence = stripLeadingRiskHeading(raw)
            let trimmed = prefix(sentence, limit: 130)
            if !result.contains(trimmed) { result.append(trimmed) }
            if result.count >= 2 { break }
        }
        return result
    }

    private static func sentences(of text: String) -> [String] {
        sentenceUnits(of: text).map { $0.text }
    }

    private static func extractSentences(_ text: String, markers: [String], limit: Int) -> [String] {
        let units = sentenceUnits(of: text)
        var result: [String] = []
        for (index, unit) in units.enumerated() {
            let hit = markers.contains { unit.text.contains($0) }
                || (unit.markerHint.map { hint in markers.contains { hint.contains($0) } } ?? false)
            guard hit else { continue }
            var body = unit.text
            // 句尾悬空冒号（「每道闸有可检验判据：」）时把紧随其后的 1~2 行正文补进来，
            // 避免导出「推理依据」只剩标题而无实际判据。
            if body.hasSuffix("：") || body.hasSuffix(":") {
                let tail = units[(index + 1)..<min(index + 3, units.count)]
                    .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if tail.isEmpty {
                    body = String(body.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    body = body + " " + tail.joined(separator: " ")
                }
            }
            let cleaned = prefix(body, limit: 130)
            if !result.contains(cleaned) { result.append(cleaned) }
            if result.count >= limit { break }
        }
        return result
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
