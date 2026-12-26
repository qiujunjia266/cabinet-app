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
        let successful = turns.filter { $0.status == .succeeded && !$0.content.isEmpty }
        let byMember = Dictionary(grouping: successful, by: { $0.memberID })
        let candidates = eligibleMembers.filter { byMember[$0.id] != nil }

        guard candidates.count >= 2 else {
            return HostDirection(disagreements: [], summons: [], converged: true, hostNote: "可用观点不足，提前收敛。")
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
            detail: "本地启发式识别：两位成员在核心判断与推理依据上差异最大（文本相似度 \(String(format: "%.2f", lowestSimilarity))），需就前提假设与适用边界进行交叉质询。",
            positions: positions,
            relatedTurnIDs: [leftTurn.id, rightTurn.id],
            severity: lowestSimilarity < 0.15 ? .high : .medium
        )

        var summons: [Summon] = []
        let limit = min(maxSummons, 2)
        if canSummon(left, host: host, allowHostSelfSummon: allowHostSelfSummon), limit >= 1 {
            summons.append(Summon(
                memberID: left.id,
                mode: .challenge,
                targetMemberID: right.id,
                aboutDisagreementIndex: 0,
                instruction: "请针对 \(right.name) 的核心判断提出质询，指出其前提假设或反面情形。"
            ))
        }
        if canSummon(right, host: host, allowHostSelfSummon: allowHostSelfSummon), summons.count < limit {
            summons.append(Summon(
                memberID: right.id,
                mode: .response,
                targetMemberID: left.id,
                aboutDisagreementIndex: 0,
                instruction: "请正面回应 \(left.name) 的质疑，澄清分歧实质并补强依据。"
            ))
        }
        return HostDirection(
            disagreements: [draft],
            summons: summons,
            converged: false,
            hostNote: "主持人本轮输出未能解析，已启用本地确定性分歧识别与点名（重复分歧已自动合并）。"
        )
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
            let candidateIDs = draft.positions.map { $0.memberID }
            guard let firstID = candidateIDs.first,
                  let first = eligibleMembers.first(where: { $0.id == firstID }),
                  canSummon(first, host: host, allowHostSelfSummon: allowHostSelfSummon) else { continue }
            let target = candidateIDs.dropFirst().compactMap { id in
                eligibleMembers.first(where: { $0.id == id && id != first.id })
            }.first
            summons.append(Summon(
                memberID: first.id,
                mode: .challenge,
                targetMemberID: target?.id,
                aboutDisagreementIndex: originalIndex,
                instruction: "请围绕「\(draft.title)」明确你的立场依据，并回应对立观点。"
            ))
        }
        var updated = direction
        updated.summons = summons
        return updated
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
