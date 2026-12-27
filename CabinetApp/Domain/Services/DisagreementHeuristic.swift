import Foundation

/// 主持人 JSON 解析失败或漏报点名时的本地确定性兜底（无网络、可复现）。
enum DisagreementHeuristic {
    static func fallbackDirection(
        sessionID: UUID,
        round: Int,
        turns: [Turn],
        eligibleMembers: [Member],
        host: Member,
        maxSummons: Int,
        allowHostSelfSummon: Bool
    ) -> HostDirection {
        // 成对点名至少需要 2 个名额；额度不足时直接收敛，避免后续 validateDirection 截断成半对点名
        guard maxSummons >= 2 else {
            return HostDirection(disagreements: [], summons: [], converged: true,
                                 hostNote: "R\(round) 点名额度不足，无法安排成对交叉质询，提前收敛。")
        }
        let successful = turns.filter { $0.status == .succeeded && !$0.content.isEmpty }
        let byMember = Dictionary(grouping: successful, by: { $0.memberID })
        // 只从「能被 validateDirection 保留」的成员中选分歧对：
        // 若主持人不可自点名，则候选对不得包含主持人，否则生成的 2 条点名会全部被校验丢弃，出现「有分歧、无辩论」。
        let candidates = eligibleMembers.filter {
            byMember[$0.id] != nil && canSummon($0, host: host, allowHostSelfSummon: allowHostSelfSummon)
        }

        guard candidates.count >= 2 else {
            return HostDirection(disagreements: [], summons: [], converged: true, hostNote: "R\(round) 可用观点不足，提前收敛。")
        }

        var bestPair: (Member, Member, Turn, Turn)?
        var lowestSimilarity = Double.infinity
        for i in 0..<candidates.count {
            for j in (i + 1)..<candidates.count {
                let left = candidates[i]
                let right = candidates[j]
                guard let leftTurn = byMember[left.id]?.last,
                      let rightTurn = byMember[right.id]?.last else { continue }
                let similarity = jaccard(leftTurn.content, rightTurn.content)
                if similarity < lowestSimilarity {
                    lowestSimilarity = similarity
                    bestPair = (left, right, leftTurn, rightTurn)
                }
            }
        }

        guard let (left, right, leftTurn, rightTurn) = bestPair else {
            return HostDirection(disagreements: [], summons: [], converged: true, hostNote: nil)
        }

        let positions = [
            DisagreementPosition(memberID: left.id, memberName: left.name, stance: excerpt(leftTurn.content, limit: 90)),
            DisagreementPosition(memberID: right.id, memberName: right.name, stance: excerpt(rightTurn.content, limit: 90))
        ]
        let draft = DisagreementDraft(
            title: "\(left.shortName) 与 \(right.shortName) 的判断分歧",
            detail: "本地启发式识别：两位成员在核心判断上差异最大（文本相似度 \(String(format: "%.2f", lowestSimilarity))）。"
                + "\(left.shortName)：\(excerpt(firstSentence(leftTurn.content), limit: 80))；"
                + "\(right.shortName)：\(excerpt(firstSentence(rightTurn.content), limit: 80))。"
                + "需就前提假设与适用边界交叉质询。",
            positions: positions,
            relatedTurnIDs: [leftTurn.id, rightTurn.id],
            severity: lowestSimilarity < 0.15 ? .high : .medium
        )

        let summons = debateSummons(
            for: draft,
            aboutDisagreementIndex: 0,
            eligibleMembers: eligibleMembers,
            host: host,
            maxSummons: maxSummons,
            allowHostSelfSummon: allowHostSelfSummon
        )
        let note = "R\(round) 主持人输出未能解析，已启用本地确定性分歧识别；"
            + "自动安排 \(left.shortName) ↔ \(right.shortName) 交叉质询（重复分歧已合并）。"
        return HostDirection(
            disagreements: [draft],
            summons: summons,
            converged: false,
            hostNote: note
        )
    }

    /// 从一项分歧的对立立场生成「质询 + 正面回应」成对点名，保证 memberID 与 targetMemberID 均可通过 validateDirection。
    static func debateSummons(
        for draft: DisagreementDraft,
        aboutDisagreementIndex: Int?,
        eligibleMembers: [Member],
        host: Member,
        maxSummons: Int,
        allowHostSelfSummon: Bool
    ) -> [Summon] {
        let pair = validOpposingPair(
            positions: draft.positions,
            eligibleMembers: eligibleMembers,
            host: host,
            allowHostSelfSummon: allowHostSelfSummon
        )
        guard let (left, right) = pair else { return [] }
        guard maxSummons >= 2 else { return [] }
        let limit = min(maxSummons, 2)
        var summons: [Summon] = [
            Summon(
                memberID: left.id,
                mode: .challenge,
                targetMemberID: right.id,
                aboutDisagreementIndex: aboutDisagreementIndex,
                instruction: "围绕「\(draft.title)」质询 \(right.name) 的前提假设与适用边界：\(excerpt(draft.detail, limit: 140))；请给出可检验依据与替代判断。"
            )
        ]
        if limit >= 2 {
            summons.append(Summon(
                memberID: right.id,
                mode: .response,
                targetMemberID: left.id,
                aboutDisagreementIndex: aboutDisagreementIndex,
                instruction: "正面回应 \(left.name) 围绕「\(draft.title)」提出的质询，逐条澄清前提、承认合理之处或修正权重，并写明结论是否变化。"
            ))
        }
        return summons
    }

    private static func validOpposingPair(
        positions: [DisagreementPosition],
        eligibleMembers: [Member],
        host: Member,
        allowHostSelfSummon: Bool
    ) -> (Member, Member)? {
        let ids = positions.map { $0.memberID }
        guard ids.count >= 2 else { return nil }
        for i in 0..<ids.count {
            for j in (i + 1)..<ids.count {
                guard let left = eligibleMembers.first(where: { $0.id == ids[i] }),
                      let right = eligibleMembers.first(where: { $0.id == ids[j] }),
                      left.id != right.id,
                      canSummon(left, host: host, allowHostSelfSummon: allowHostSelfSummon),
                      canSummon(right, host: host, allowHostSelfSummon: allowHostSelfSummon) else { continue }
                return (left, right)
            }
        }
        return nil
    }

    private static func firstSentence(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ")
        if let range = cleaned.range(of: "。") {
            return String(cleaned[..<range.upperBound])
        }
        return cleaned
    }

    static func supplementSummons(
        direction: HostDirection,
        sessionID: UUID,
        round: Int,
        eligibleMembers: [Member],
        host: Member,
        maxSummons: Int,
        allowHostSelfSummon: Bool
    ) -> HostDirection {
        guard direction.summons.isEmpty, !direction.disagreements.isEmpty else { return direction }
        let indexed = direction.disagreements.enumerated().sorted {
            severityRank($0.element.severity) > severityRank($1.element.severity)
        }
        var summons: [Summon] = []
        for (originalIndex, draft) in indexed {
            guard summons.count < min(maxSummons, 2) else { break }
            let extra = debateSummons(
                for: draft,
                aboutDisagreementIndex: originalIndex,
                eligibleMembers: eligibleMembers,
                host: host,
                maxSummons: min(maxSummons, 2) - summons.count,
                allowHostSelfSummon: allowHostSelfSummon
            )
            if extra.isEmpty { continue }
            summons.append(contentsOf: extra)
        }
        var updated = direction
        updated.summons = summons
        updated.converged = false
        return updated
    }

    /// 文本相似度（供跨轮分歧语义去重与共识聚类复用）
    static func similarity(_ left: String, _ right: String) -> Double {
        jaccard(left, right)
    }

    /// 判断新分歧草稿是否与既有分歧语义重复，替代「标题|详情」精确字符串去重
    static func isDuplicate(_ draft: DisagreementDraft, among existing: [Disagreement]) -> Bool {
        isDuplicate(title: draft.title, detail: draft.detail, among: existing)
    }

    static func isDuplicate(_ item: Disagreement, among existing: [Disagreement]) -> Bool {
        isDuplicate(title: item.title, detail: item.detail, among: existing)
    }

    private static func isDuplicate(title: String, detail: String, among existing: [Disagreement]) -> Bool {
        let combined = title + " " + detail
        return existing.contains { item in
            let titleSimilarity = similarity(title, item.title)
            let detailSimilarity = similarity(combined, item.title + " " + item.detail)
            return titleSimilarity >= 0.72 || detailSimilarity >= 0.62
        }
    }

    /// 从实际发言的内容识别结果中按主题聚类提取新分歧（用于追问 / 二次辩论阶段）。
    /// 规则依据：真实讨论中 R4 的 16 条质询提出了多个独立分歧主题，旧实现将 disagreements 固定置空导致全部漏记。
    static func extractDisagreements(
        from turns: [Turn],
        members: [Member],
        speechActs: [UUID: SpeechAct],
        round: Int,
        minRound: Int = 0,
        sessionID: UUID,
        existing: [Disagreement]
    ) -> [Disagreement] {
        let topics: [(title: String, keywords: [String], strong: [String])] = [
            ("三信号是滞后确认器还是可行动预警器",
             ["三信号", "滞后", "验尸", "绊线", "预警", "确认器"], ["三信号", "验尸", "绊线"]),
            ("弱复苏众数如何被生产与传播",
             ["众数", "叙事", "注意力", "传播", "软着陆", "古德哈特"], ["被传播的", "古德哈特", "注意力离散度"]),
            ("金融层与实体层是否属于同一出清变量",
             ["实体层", "金融层", "账期", "中小企业", "分层"], ["金融层", "实体层", "账期"]),
            ("政策 put 的政治阻力与内生阈值",
             ["政治阻力", "救助", "政治选择", "内生", "阈值", "道德风险"], ["政治阻力", "政治选择", "政治成本"]),
            ("执行层预承诺触发器与激励约束",
             ["预承诺", "触发器", "奖金", "考核", "行为设计"], ["预承诺", "触发器", "考核"]),
            ("截面分布 vs 总量均值决定跳变",
             ["截面", "分布", "均值", "总量", "偿付墙"], ["截面", "偿付墙", "总量层面"]),
            ("范式转换时间轴是否被债务框架遗漏",
             ["范式转换", "实现层", "推理成本", "ARR", "时间轴", "干柴"], ["范式转换", "实现层", "时间轴"]),
            ("凸性成本与对冲定价是否已被充分定价",
             ["凸性成本", "对冲成本", "OTM", "保险费率", "carry", "拥挤"], ["对冲成本", "凸性成本", "OTM"]),
            ("肥尾压力测试与弱复苏的主轴分歧",
             ["肥尾", "弱复苏", "跳变", "杠铃", "硬着陆"], ["肥尾", "弱复苏", "跳变"])
        ]

        _ = members
        let challenges = turns.filter { turn in
            turn.status == .succeeded && turn.roundIndex >= minRound
                && (speechActs[turn.id]?.intent == .challenge || speechActs[turn.id]?.intent == .mixed)
        }
        guard challenges.count >= 2 else { return [] }

        var results: [Disagreement] = []
        for topic in topics {
            let matched = challenges.filter { turn in
                let text = turn.content
                let hits = topic.keywords.filter { text.contains($0) }.count
                return hits >= 2 || topic.strong.contains { text.contains($0) }
            }
            let uniqueMembers = Set(matched.map { $0.memberID })
            guard uniqueMembers.count >= 2 else { continue }
            let selected = Array(matched.prefix(4))
            let positions = selected.map { turn in
                DisagreementPosition(
                    memberID: turn.memberID,
                    memberName: turn.memberName,
                    stance: excerpt(speechActs[turn.id]?.claim ?? turn.content, limit: 90)
                )
            }
            let draft = DisagreementDraft(
                title: topic.title,
                detail: "由 R\(round) 的 \(uniqueMembers.count) 位成员质询归纳：\(excerpt(selected.first?.content ?? "", limit: 150))",
                positions: positions,
                relatedTurnIDs: selected.map { $0.id },
                severity: uniqueMembers.count >= 3 ? .high : .medium
            )
            if isDuplicate(draft, among: existing + results) { continue }
            results.append(Disagreement(
                id: UUID(),
                sessionID: sessionID,
                roundIndex: round,
                title: draft.title,
                detail: draft.detail,
                positions: positions,
                relatedTurnIDs: draft.relatedTurnIDs,
                severity: draft.severity
            ))
        }
        return Array(results.prefix(6))
    }

    // MARK: - Private

    private static func canSummon(_ member: Member, host: Member, allowHostSelfSummon: Bool) -> Bool {
        allowHostSelfSummon || member.id != host.id
    }

    private static func severityRank(_ severity: DisagreementSeverity) -> Int {
        switch severity {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        }
    }

    private static func excerpt(_ text: String, limit: Int) -> String {
        let cleaned = text.replacingOccurrences(of: "\n", with: " ")
        return String(cleaned.prefix(limit)) + (cleaned.count > limit ? "…" : "")
    }

    private static func tokens(of text: String) -> Set<String> {
        var set: Set<String> = []
        var cjkBuffer: [Character] = []
        var asciiBuffer: [Character] = []

        func flushASCII() {
            if !asciiBuffer.isEmpty {
                set.insert(String(asciiBuffer).lowercased())
                asciiBuffer.removeAll()
            }
        }

        for ch in text {
            if ("\u{4E00}"..."\u{9FFF}").contains(ch) {
                flushASCII()
                cjkBuffer.append(ch)
                if cjkBuffer.count >= 2 {
                    set.insert(String(cjkBuffer.suffix(2)))
                }
                if cjkBuffer.count > 3 { cjkBuffer.removeFirst() }
            } else if ch.isLetter || ch.isNumber {
                cjkBuffer.removeAll()
                asciiBuffer.append(ch)
            } else {
                flushASCII()
                cjkBuffer.removeAll()
            }
        }
        flushASCII()
        return set
    }

    private static func jaccard(_ left: String, _ right: String) -> Double {
        let a = tokens(of: left)
        let b = tokens(of: right)
        guard !a.isEmpty || !b.isEmpty else { return 1.0 }
        let intersection = a.intersection(b).count
        let union = a.union(b).count
        return union == 0 ? 1.0 : Double(intersection) / Double(union)
    }
}
