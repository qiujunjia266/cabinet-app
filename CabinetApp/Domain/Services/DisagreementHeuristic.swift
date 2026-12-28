import Foundation

/// 主持人 JSON 解析失败或漏报点名时的本地确定性兜底（无网络、可复现）。
enum DisagreementHeuristic {
    /// 规范主轴：平台 / 连接侧
    static let platformAxisTerms: [String] = [
        "平台型资产", "平台资产", "平台层", "平台租值", "数据飞轮", "网络效应", "压舱石", "观察仓"
    ]
    /// 规范主轴：垂直 / 实现侧
    static let verticalAxisTerms: [String] = [
        "垂直", "实现类", "垂直应用", "按结果付费", "pay-per-result", "NRR>120%", "主仓", "结果交付"
    ]
    /// 规范主轴：基础设施 / 卖铲人侧
    static let infrastructureAxisTerms: [String] = [
        "基础设施", "电力", "储能", "电网", "卖铲人", "算力垄断层", "算力硬件", "物理瓶颈", "实物资产"
    ]
    /// 规范主轴：应用层 / 工作流嵌入侧
    static let applicationAxisTerms: [String] = [
        "应用层", "工作流嵌入", "身份层", "执行密集型", "增量现金流", "行业嵌入"
    ]

    /// 规范对立主轴词表：同一规范主轴 + 同一对立成员对视为重复登记
    private static let canonicalAxes: [String: [String]] = [
        "platform-vs-vertical": [
            "平台型资产", "平台资产", "平台层", "平台租值", "数据飞轮", "网络效应",
            "垂直", "实现类", "按结果付费", "pay-per-result", "压舱石", "观察仓", "主仓"
        ],
        "infrastructure-vs-application": [
            "基础设施", "电力", "储能", "电网", "卖铲人", "算力垄断层", "算力硬件", "物理瓶颈", "实物资产",
            "应用层", "工作流嵌入", "身份层", "执行密集型", "增量现金流", "行业嵌入"
        ],
        "connection-vs-implementation": [
            "连接型", "实现型", "按结果交付", "获客资产", "流量套利", "分类框架", "可证伪",
            "概念偷换", "弹性检验", "CPS", "内容注意力闭环", "内容闭环", "主赛道", "试验田"
        ],
        "cost-threshold-vs-timing": [
            "1/10", "触发线", "成本轴", "年降", "建仓时点", "临界点等待"
        ],
        "habit-vs-paid-closure": [
            "习惯固化", "过程层", "小交付物", "工具收集症", "执行习惯", "身份落地",
            "付费闭环", "付费客户", "收钱", "终局判据", "结果层", "复购", "零付费"
        ],
        "policy-industry-direction": [
            "国家政策", "国家战略", "银发经济", "硬科技", "低空经济", "具身智能", "人工智能+"
        ],
        "survival-vs-monopoly": [
            "陌生人持续付费", "生存闭环", "付费闭环", "现金流闭环", "持续付费", "跑通底线",
            "BEC", "BEC垄断态", "垄断态", "垄断复利", "可复利资产", "投资级", "判定标准", "跑通标准"
        ]
    ]
    /// R1/R2「跑通标准」两端词表：用于主轴锚定与同成员对去重，避免误并「三指标个体适用性」子轴
    private static let survivalPoleTerms: [String] = [
        "陌生人持续付费", "生存闭环", "付费闭环", "现金流闭环", "持续付费", "跑通底线"
    ]
    private static let monopolyPoleTerms: [String] = [
        "BEC", "BEC垄断态", "垄断态", "垄断复利", "可复利资产", "投资级"
    ]
    private static let runCriteriaTerms: [String] = ["跑通", "判定标准", "算跑通", "标准之争"]

    static func axisIDs(_ text: String) -> Set<String> {
        var ids: Set<String> = []
        for (axis, terms) in canonicalAxes where terms.contains(where: { text.contains($0) }) {
            ids.insert(axis)
        }
        return ids
    }

    /// 是否明确「站队对立」而非仅列举行业：需同时命中一端 ≥2 词且出现对照/排斥措辞，
    /// 或同时命中两端并明确对比；避免在 R0 只列「储能/电网」的成员被误踢出共识。
    static func isAxisAnchored(_ text: String) -> Bool {
        // 只认「明确排斥/站队」措辞；「不是最热的赛道」这类泛化否定不算主轴对立
        let strongContrast = ["避开", "不要碰", "不碰", "只重仓", "唯一值得重仓", "主仓", "拒绝", "放弃", "而非"]
        let weakContrast = ["不是", "优于", "vs", "VS", "高于", "远低于"]
        let poles: [([String], [String])] = [
            (platformAxisTerms, verticalAxisTerms),
            (infrastructureAxisTerms, applicationAxisTerms),
            (survivalPoleTerms, monopolyPoleTerms)
        ]
        for (left, right) in poles {
            let lHits = left.filter { text.contains($0) }.count
            let rHits = right.filter { text.contains($0) }.count
            guard max(lHits, rHits) >= 2 else { continue }
            if strongContrast.contains(where: { text.contains($0) }) { return true }
            if lHits >= 1 && rHits >= 1 && weakContrast.contains(where: { text.contains($0) }) { return true }
        }
        return false
    }

    static func fallbackDirection(
        sessionID: UUID,
        round: Int,
        turns: [Turn],
        eligibleMembers: [Member],
        host: Member,
        maxSummons: Int,
        allowHostSelfSummon: Bool,
        existingDisagreements: [Disagreement] = []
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
        let memberByID = Dictionary(eligibleMembers.map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })

        guard candidates.count >= 2 else {
            return HostDirection(disagreements: [], summons: [], converged: true, hostNote: "R\(round) 可用观点不足，提前收敛。")
        }

        // 只认真实发起的质询（.challenge）与相邻轮次被质疑者的立场回应；
        // 左翼若开头/前 60 字含「正面回应 / 承认 / 澄清」，属于承认或收敛，不构成新分歧。
        // 在确有立场对立的候选中，取语义差异最明显的一对，禁止拿相似度最低的任意两条发言制造伪分歧。
        let concessionMarkers = ["正面回应", "承认", "澄清"]
        var bestPair: (Member, Member, Turn, Turn, Double)?
        for turn in successful where turn.roundIndex > 0 && turn.kind == .challenge {
            let head = prefix(turn.content, 60)
            guard !concessionMarkers.contains(where: { head.contains($0) }),
                  canSummon(memberByID[turn.memberID] ?? host, host: host, allowHostSelfSummon: allowHostSelfSummon),
                  let targetID = turn.targetMemberID,
                  let right = memberByID[targetID],
                  canSummon(right, host: host, allowHostSelfSummon: allowHostSelfSummon),
                  right.id != turn.memberID,
                  let left = memberByID[turn.memberID],
                  let rightTurn = byMember[right.id]?.last(where: { $0.roundIndex <= turn.roundIndex + 1 }) else { continue }
            let leftClaim = claimOf(turn.content)
            let rightClaim = claimOf(rightTurn.content)
            guard hasStanceOpposition(leftClaim, rightClaim) else { continue }
            let difference = 1.0 - similarity(leftClaim, rightClaim)
            if bestPair == nil || difference > bestPair!.4 {
                bestPair = (left, right, turn, rightTurn, difference)
            }
        }

        guard let (left, right, leftTurn, rightTurn, _) = bestPair else {
            return HostDirection(
                disagreements: [], summons: [], converged: true,
                hostNote: "R\(round) 主持人输出未能解析；当前发言尚未形成可核验的双向交锋，暂不新增分歧，待后续轮次继续。"
            )
        }

        let leftClaim = claimOf(leftTurn.content)
        let rightClaim = claimOf(rightTurn.content)
        let positions = [
            DisagreementPosition(memberID: left.id, memberName: left.name, stance: excerpt(leftClaim, limit: 90)),
            DisagreementPosition(memberID: right.id, memberName: right.name, stance: excerpt(rightClaim, limit: 90))
        ]
        let topic = disagreementTitle(in: leftTurn.content)
            ?? String(leftClaim.prefix(28)).trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = "\(left.shortName) 与 \(right.shortName) 的立场分歧：\(topic.isEmpty ? "前提与适用边界" : topic)"
        let draft = DisagreementDraft(
            title: summary,
            detail: "\(left.shortName) 质询 \(right.shortName)：\(excerpt(leftClaim, limit: 100))；"
                + "\(right.shortName) 立场：\(excerpt(rightClaim, limit: 100))。",
            positions: positions,
            relatedTurnIDs: [leftTurn.id, rightTurn.id],
            severity: .medium
        )
        // 与既有分歧做语义去重：重复主轴只收敛，不再换措辞登记新分歧
        if isDuplicate(draft, among: existingDisagreements) {
            return HostDirection(
                disagreements: [], summons: [], converged: true,
                hostNote: "R\(round) 主持人输出未能解析；本轮交锋与此前分歧主轴重复，已合并收敛，不新增分歧。"
            )
        }

        let summons = debateSummons(
            for: draft,
            aboutDisagreementIndex: 0,
            eligibleMembers: eligibleMembers,
            host: host,
            maxSummons: maxSummons,
            allowHostSelfSummon: allowHostSelfSummon
        )
        let note = "R\(round) 主持人输出未能解析；"
            + "基于真实质询关系安排 \(left.shortName) ↔ \(right.shortName) 交叉质询（闭环以实际发言为准）。"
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

    /// 发言中的核心断言句（去 Markdown 与编号标题，用于纯业务语言的分歧详情）
    private static func claimOf(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ")
        let core = cleaned.components(separatedBy: "②").first ?? cleaned
        let sentence = core.components(separatedBy: CharacterSet(charactersIn: "。；")).first ?? core
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? cleaned.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }

    private static func prefix(_ text: String, _ count: Int) -> String {
        String(text.prefix(count))
    }

    /// 仅当双方确有立场对立（规范主轴两端相反，或一方肯定/一方否定）时才认定分歧
    private static func hasStanceOpposition(_ left: String, _ right: String) -> Bool {
        let leftPlatform = platformAxisTerms.contains { left.contains($0) }
        let leftVertical = verticalAxisTerms.contains { left.contains($0) }
        let rightPlatform = platformAxisTerms.contains { right.contains($0) }
        let rightVertical = verticalAxisTerms.contains { right.contains($0) }
        if (leftPlatform && rightVertical) || (leftVertical && rightPlatform) { return true }
        let oppositionMarkers = [
            "不配重仓", "仅观察", "观察仓", "不要碰", "证伪", "不成立",
            "反对", "越界", "相悖", "分歧", "伪蓝海", "主仓"
        ]
        let leftNegative = oppositionMarkers.contains { left.contains($0) }
        let rightNegative = oppositionMarkers.contains { right.contains($0) }
        return leftNegative != rightNegative
    }

    private static func disagreementTitle(in text: String) -> String? {
        guard let start = text.range(of: "围绕「"),
              let end = text[start.upperBound...].range(of: "」") else { return nil }
        let title = String(text[start.upperBound..<end.lowerBound])
        return title.isEmpty ? nil : String(title.prefix(28))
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

    /// 核心判断之间的字面相似度（共识聚类用，先各自截取核心判断段再比较）
    static func claimSimilarity(_ left: String, _ right: String) -> Double {
        similarity(left, right)
    }

    /// 主题簇重合数：用于判断不同成员是否共同指向相同行业/入局方向
    private static let topicClusters: [[String]] = [
        ["AI应用", "AI产业链", "人工智能+", "AI+", "AI应用层", "AI应用落地", "AI垂直", "AI赋能", "AI算力", "垂直AI", "AI"],
        ["银发经济", "老龄化", "适老化", "养老", "健康寿命"],
        ["硬科技", "半导体", "工业软件", "储能", "电网", "低空经济", "具身智能"],
        ["轻资产", "不追风口", "小仓位", "单点验证"],
        ["政策确定性", "国家战略", "国家政策"],
        // AI 个人公司 / 一人公司议题的主题簇：跨成员改写也能共享同一主题
        ["AI杠杆", "杠杆", "单人产出", "边际成本", "个人核心技能", "放大单点能力", "指挥官", "万机执行", "放大"],
        ["内容生产", "内容型", "卖注意力", "内容品牌", "注意力ROI", "流量分发", "内容代运营", "内容闭环", "短视频", "写作"],
        ["轻资产服务", "微型SaaS", "专业服务", "订阅工具", "自动化小工具", "代运营", "咨询", "数字劳动", "数字化交付", "服务产品化"],
        ["一人公司", "个体户", "单兵作战", "个人公司", "AI个人公司", "AI一人公司", "治理模式", "组织成本"]
    ]

    /// 按「双方是否都命中同一主题簇」计数，支持不同措辞改写（如「AI杠杆」vs「放大单点能力」）
    static func topicOverlap(_ left: String, _ right: String) -> Int {
        var shared = 0
        for cluster in topicClusters {
            if cluster.contains(where: { left.contains($0) }) && cluster.contains(where: { right.contains($0) }) {
                shared += 1
            }
        }
        return shared
    }

    /// 判断两条结论/分歧文案是否表达同一主张（字面相似度 + 概念簇重叠）。
    /// 不含「共享任一规范主轴」：规范主轴去重发生在登记层 isDuplicate（有成员对上下文），
    /// 汇总层只按文案重合去重，避免把不同成员对的独立分歧误并导致数量口径不一致。
    static func isSameAxis(_ left: String, _ right: String) -> Bool {
        let a = similarity(left, right)
        let shared = conceptSignature(left).intersection(conceptSignature(right)).count
        if a >= 0.48 || (shared >= 2 && a >= 0.26) { return true }
        // 同一规范主轴 + 同一对立成员对 + 同属「跑通标准」争论：仅在确实含成员名的分歧行文本上执行，
        // 避免误并「三指标个体适用性」等真实独立子轴
        if let leftPair = memberPairSignature(left), let rightPair = memberPairSignature(right),
           leftPair == rightPair,
           !axisIDs(left).intersection(axisIDs(right)).isEmpty,
           runCriteriaTerms.contains(where: { left.contains($0) }),
           runCriteriaTerms.contains(where: { right.contains($0) }) {
            return true
        }
        return false
    }

    /// 从含成员名的分歧行文本中抽取对立成员对签名；无 ≥2 位可识别成员时返回 nil
    private static func memberPairSignature(_ text: String) -> Set<String>? {
        let names = PresetMemberCatalog.all.map { $0.name }
        let presetPair = Set(names.filter { text.contains($0) })
        if presetPair.count >= 2 { return presetPair }
        guard let arrow = text.range(of: "→") else { return nil }
        let leftChunk = String(text[..<arrow.lowerBound])
        let rightChunk = String(text[arrow.upperBound...])
        let leftName = leftChunk.components(separatedBy: CharacterSet(charactersIn: "；;：:，,（(")).last?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rightName = rightChunk.components(separatedBy: CharacterSet(charactersIn: "；;：:，,（(")).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard leftName.count >= 2, leftName.count <= 24,
              rightName.count >= 2, rightName.count <= 24 else { return nil }
        return Set([leftName, rightName])
    }

    /// 判断新分歧草稿是否与既有分歧语义重复，替代「标题|详情」精确字符串去重
    static func isDuplicate(_ draft: DisagreementDraft, among existing: [Disagreement]) -> Bool {
        isDuplicate(
            title: draft.title,
            detail: draft.detail,
            memberIDs: Set(draft.positions.map { $0.memberID }),
            among: existing
        )
    }

    static func isDuplicate(_ item: Disagreement, among existing: [Disagreement]) -> Bool {
        isDuplicate(
            title: item.title,
            detail: item.detail,
            memberIDs: Set(item.positions.map { $0.memberID }),
            among: existing
        )
    }

    /// 同一讨论主轴的概念簇：中文改写后字面 Jaccard 往往很低（如「哑铃型分层」vs「长尾幂律增厚带」），
    /// 仅靠字面阈值会放过同主轴分歧；结合规范主轴、概念簇与对立成员对做语义去重。
    private static let conceptClusters: [[String]] = [
        ["BEC", "垄断", "寡头", "双寡头", "集中", "窄带", "分发租", "注意力租", "租金", "收租"],
        ["个体杠杆", "长尾", "哑铃", "创作者", "个体所有者", "特殊知识", "幂律", "增厚带", "自有受众"],
        ["确定性", "安全感", "场景", "点线面体", "生存战", "确定性溢价", "情绪价值"],
        ["制度", "组织", "韧性", "淘汰赛", "熵减", "人治"],
        ["肥尾", "杠铃", "反脆弱", "黑天鹅", "尾部"],
        platformAxisTerms,
        verticalAxisTerms,
        infrastructureAxisTerms,
        applicationAxisTerms,
        ["实现", "连接", "ARR", "范式转换", "推理成本", "成本-能力"],
        ["习惯固化", "过程层", "小交付物", "执行习惯", "身份落地", "工具收集症"],
        ["付费闭环", "付费客户", "收钱", "终局判据", "结果层", "复购", "零付费"],
        ["现金流", "出清", "分化", "资本纪律", "债务周期"]
    ]

    private static func conceptSignature(_ text: String) -> Set<Int> {
        var result: Set<Int> = []
        for (index, cluster) in conceptClusters.enumerated() where cluster.contains(where: { text.contains($0) }) {
            result.insert(index)
        }
        return result
    }

    private static func isDuplicate(
        title: String,
        detail: String,
        memberIDs: Set<UUID>,
        among existing: [Disagreement]
    ) -> Bool {
        let combined = title + " " + detail
        let newConcepts = conceptSignature(combined)
        let newTitleConcepts = conceptSignature(title)
        let newAxis = axisIDs(combined)
        let newPair = memberIDs
        return existing.contains(where: { (item: Disagreement) -> Bool in
            let existingCombined = item.title + " " + item.detail
            let oldText = existingCombined
            let existingConcepts = conceptSignature(existingCombined)
            let oldPair = Set(item.positions.map { $0.memberID })
            // 同一规范主轴 + 同一对立成员对：不同轮次换措辞重复登记同一分歧；
            // 或同时命中至少 2 条规范主轴（如「平台 vs 垂直」+「基础设施 vs 应用层」）说明是同一复合主轴改写。
            let sharedAxis = newAxis.intersection(axisIDs(oldText))
            if !sharedAxis.isEmpty && !newPair.isEmpty && !oldPair.isEmpty,
               !newPair.intersection(oldPair).isEmpty {
                return true
            }
            if sharedAxis.count >= 2 { return true }
            // 同一对立成员对 + 同一概念簇 + 双方均围绕「跑通/判定标准」：
            // R1「跑通判定标准」与 R2「个体跑通标准」属同一主轴换措辞，合并为一条 high 分歧；
            // 「三指标个体适用性」不含跑通判据，仍作为独立子轴保留。
            let samePair = !newPair.isEmpty && !oldPair.isEmpty && !newPair.intersection(oldPair).isEmpty
            let sharedConceptsForRun = !newConcepts.intersection(existingConcepts).isEmpty
            let bothAboutRunCriteria = runCriteriaTerms.contains { combined.contains($0) }
                && runCriteriaTerms.contains { oldText.contains($0) }
            if samePair && sharedConceptsForRun && bothAboutRunCriteria { return true }
            let titleSimilarity = similarity(title, item.title)
            let detailSimilarity = similarity(combined, existingCombined)
            let sharedConcepts = newConcepts.intersection(existingConcepts).count
            let titleShared = newTitleConcepts.intersection(conceptSignature(item.title)).count
            if titleSimilarity >= 0.55 || detailSimilarity >= 0.48 { return true }
            // 同一组概念主轴 + 字面有一定重合，或标题命中至少 2 个共同概念簇 → 判为同主轴改写
            return (sharedConcepts >= 2 && detailSimilarity >= 0.26)
                || (titleShared >= 2 && sharedConcepts >= 1)
        })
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
        // 上一场宏观讨论的 9 个模板只在宏观议题下启用；新议题绝不注入无关宏观分歧
        let macroTemplates: [(title: String, keywords: [String], strong: [String])] = [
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
        let macroGateTerms = ["政策确定性", "国家战略", "国家政策", "债务周期", "出清", "资本纪律",
                              "弱复苏", "金融层", "实体层", "肥尾", "硬着陆", "政策 put",
                              "政治阻力", "众数", "古德哈特"]

        _ = members
        let challenges = turns.filter { turn in
            turn.status == .succeeded && turn.roundIndex >= minRound
                && (speechActs[turn.id]?.intent == .challenge || speechActs[turn.id]?.intent == .mixed)
        }
        guard challenges.count >= 2 else { return [] }

        var results: [Disagreement] = []
        func appendDraft(_ draft: DisagreementDraft) {
            if isDuplicate(draft, among: existing + results) { return }
            results.append(Disagreement(
                id: UUID(),
                sessionID: sessionID,
                roundIndex: round,
                title: draft.title,
                detail: draft.detail,
                positions: draft.positions,
                relatedTurnIDs: draft.relatedTurnIDs,
                severity: draft.severity
            ))
        }
        func positions(for selected: [Turn]) -> [DisagreementPosition] {
            selected.map { turn in
                DisagreementPosition(
                    memberID: turn.memberID,
                    memberName: turn.memberName,
                    stance: excerpt(speechActs[turn.id]?.claim ?? turn.content, limit: 90)
                )
            }
        }

        let macroHits = challenges.filter { turn in macroGateTerms.contains { turn.content.contains($0) } }
        if macroHits.count >= 2 {
            for topic in macroTemplates {
                let matched = challenges.filter { turn in
                    let text = turn.content
                    let hits = topic.keywords.filter { text.contains($0) }.count
                    return hits >= 2 || topic.strong.contains { text.contains($0) }
                }
                let uniqueMembers = Set(matched.map { $0.memberID })
                guard uniqueMembers.count >= 2 else { continue }
                let selected = Array(matched.prefix(4))
                appendDraft(DisagreementDraft(
                    title: topic.title,
                    detail: "由 R\(round) 的 \(uniqueMembers.count) 位成员质询归纳：\(excerpt(selected.first?.content ?? "", limit: 150))",
                    positions: positions(for: selected),
                    relatedTurnIDs: selected.map { $0.id },
                    severity: uniqueMembers.count >= 3 ? .high : .medium
                ))
            }
        } else {
            // 非宏观议题：按真实 challenge/mixed 发言的核心断言动态聚类生成候选标题，不套旧模板
            var clusters: [(title: String, claim: String, turns: [Turn])] = []
            for turn in challenges {
                let claim = claimOf(turn.content)
                guard claim.count >= 10 else { continue }
                if let index = clusters.firstIndex(where: {
                    similarity($0.claim, claim) >= 0.30 || topicOverlap($0.claim, claim) >= 2
                }) {
                    clusters[index].turns.append(turn)
                } else {
                    clusters.append((title: String(claim.prefix(28)).trimmingCharacters(in: .whitespacesAndNewlines),
                                     claim: claim, turns: [turn]))
                }
            }
            for cluster in clusters {
                let uniqueMembers = Set(cluster.turns.map { $0.memberID })
                guard uniqueMembers.count >= 2 else { continue }
                let selected = Array(cluster.turns.prefix(4))
                appendDraft(DisagreementDraft(
                    title: cluster.title,
                    detail: "由 R\(round) 的 \(uniqueMembers.count) 位成员质询归纳：\(excerpt(cluster.claim, limit: 150))",
                    positions: positions(for: selected),
                    relatedTurnIDs: selected.map { $0.id },
                    severity: uniqueMembers.count >= 3 ? .high : .medium
                ))
            }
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
