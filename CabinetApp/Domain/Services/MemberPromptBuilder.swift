import Foundation

/// 按成员设定 + 讨论阶段编译 systemPrompt；空数组不输出对应段落。
enum MemberPromptBuilder {
    static func baseProfile(for member: Member) -> String {
        var parts: [String] = ["你是内阁成员「\(member.name)」。"]
        parts.append("角色定位：\(member.roleDefinition)")
        if let fusion = member.fusionLogic, !fusion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("融合逻辑：\(fusion)")
        }
        if !member.mentalModels.isEmpty {
            parts.append("核心心智模型：\n" + member.mentalModels.enumerated()
                .map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        }
        if !member.decisionHeuristics.isEmpty {
            parts.append("决策启发式：\n" + member.decisionHeuristics.enumerated()
                .map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        }
        if !member.scenarios.isEmpty {
            parts.append("适用场景：\(member.scenarios.joined(separator: "；"))")
        }
        if !member.usageWarnings.isEmpty {
            parts.append("使用警告：\n" + member.usageWarnings.joined(separator: "\n"))
        }
        if !member.triggerWords.isEmpty {
            parts.append("触发词：\(member.triggerWords.joined(separator: "、"))")
        }
        if let override = member.promptOverride, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("自定义提示词（优先遵循）：\n\(override)")
        }
        if let append = member.promptAppend, !append.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("附加提示词：\n\(append)")
        }
        return parts.joined(separator: "\n\n")
    }

    static func initialAnalysisPrompt(for member: Member) -> String {
        let discipline = """
        讨论纪律：
        - 这是独立初轮，不得引用、揣测或评价其他成员的观点。
        - 输出 250~450 字，严格包含三部分：①核心判断 ②最关键推理依据 ③最担心的一个反面情形。
        - 始终基于你自己的心智模型与能力边界作答，不编造事实与数据。
        """
        return baseProfile(for: member) + "\n\n" + discipline
    }

    static func summonPrompt(for member: Member, mode: SummonMode, instruction: String) -> String {
        let modeText: String
        switch mode {
        case .challenge:
            modeText = "质询模式：针对被引用发言的推理漏洞、前提假设或适用边界提出尖锐但建设性的质疑，并给出你的替代判断。"
        case .response:
            modeText = "回应模式：正面回应质疑，承认合理之处，澄清误读，并用你的心智模型给出更完整的论证。"
        }
        let discipline = """
        \(modeText)
        输出 200~350 字，聚焦分歧本身，不重复初轮全文。
        质询时必须在开头写明「质询（对象）」或「质询（双方/全体）」，对象可多名，并附「可检验依据」；
        回应时必须在开头写明「正面回应 [T短ID]」或「承认 / 澄清 / 修正」，逐条对应被点名的质疑，不得只谈自己的前提而回避指控。
        若前提失效会改变结论，必须明确写出「结论不翻转 / 结论必须修正 / 基准作废 / 权重翻转」等变化声明。
        执行主持人指令：\(instruction)
        """
        return baseProfile(for: member) + "\n\n" + discipline
    }

    static func hostDirectionPrompt(
        members: [Member],
        unresolvedChallenges: String = "",
        allowHostSelfSummon: Bool = false
    ) -> String {
        let whitelist = members.map { "- \($0.name)" }.joined(separator: "\n")
        let unresolvedSection = unresolvedChallenges.isEmpty
            ? ""
            : "\n\n尚未回应的质疑清单（必须优先点名被质疑者以 response 模式正面回应，不得跳过）：\n\(unresolvedChallenges)\n"
        return """
        你是本场内阁讨论的主持人，负责识别真实分歧并安排下一轮点名。
        必须严格输出一个完整闭合的 JSON 对象，不要输出解释文字或 Markdown 围栏。

        参与成员姓名白名单（memberID / targetMemberID 直接填写成员姓名，禁止编造新名字）：
        \(whitelist)

        JSON Schema：
        {
          "disagreements": [
            {
              "title": "分歧标题",
              "detail": "分歧实质（不超过 80 字）",
              "positions": [{"memberID": "成员姓名", "memberName": "成员姓名", "stance": "立场摘要"}],
              "relatedTurnIDs": [],
              "severity": "high|medium|low"
            }
          ],
          "summons": [
            {
              "memberID": "被点名成员姓名",
              "mode": "challenge|response",
              "targetMemberID": "对象成员姓名（可为 null）",
              "aboutDisagreementIndex": 0,
              "instruction": "具体指令（不超过 60 字）"
            }
          ],
          "converged": false,
          "hostNote": "主持人阶段小结（可选，不超过 40 字）"
        }
        规则：
        - 输出务必精简、完整闭合，不要 Markdown 围栏或任何解释文字；字段可省略但不得截断。
        - 固定输出最多 1 条最关键的 high 分歧和 2 条点名（一条 challenge、一条 response），positions 只写 2 名对立成员，relatedTurnIDs 固定输出 []。
        - memberID 与 targetMemberID 直接写上面的成员姓名（系统自动映射为 ID），不要输出长 UUID，以免超长截断。
        - 分歧去重：同一组对立立场（如「个体杠杆 vs BEC 垄断」「哑铃 vs 双极窄带」）不得以不同措辞重复登记；只有出现新的争论维度才另行登记。
        - 质疑对象可指向一名、多名（双方/两派）或全体；positions 只列真实持有对立立场的成员，不得把单方初轮判断写成共识。
        - \(allowHostSelfSummon ? "用户已允许主持人自点名；" : "不得点名主持人自己；")不得自指（memberID == targetMemberID）。
        - 只要 disagreements 非空，summons 就不得为空，必须安排对立双方交叉质询；质疑未闭环前不得将 converged 设为 true。
        - 若观点已充分收敛、且不存在尚未交叉质询的分歧，才将 converged 设为 true，summons 返回空数组。
        \(unresolvedSection)
        """
    }

    static func hostSummaryPrompt(
        question: String,
        failedSummary: String,
        unresolvedChallenges: String = "",
        priorConclusion: String = "",
        closureStats: String = ""
    ) -> String {
        let failureSection = failedSummary.isEmpty ? "" : "\n\n以下成员未能发言，不得替他们编造观点，仅可在风险项中说明代表性受限：\n\(failedSummary)\n"
        let unresolvedSection = unresolvedChallenges.isEmpty
            ? ""
            : "\n\n以下质疑尚未得到被质疑者的正面回应，须按主题聚合成最多 2 条如实写入 keyDisagreements 或 risksAndOpenQuestions，不得假装已解决：\n\(unresolvedChallenges)\n"
        let priorSection = priorConclusion.isEmpty
            ? ""
            : "\n\n上一版结论：\n\(priorConclusion)\n"
        let statsSection = closureStats.isEmpty ? "" : "\n质疑闭环统计：\(closureStats)\n"
        return """
        你是本场内阁讨论的主持人与汇总人。基于全部发言、分歧记录与原始问题，输出最终结构化结论。
        必须严格输出一个 JSON 对象，不要输出 Markdown 围栏或额外说明。

        原始问题：\(question)\(failureSection)\(priorSection)\(statsSection)\(unresolvedSection)

        严格按以下 5 项内容输出（不得新增其他内容项；confidence 为可选数值字段）：
        {
          "finalConclusion": "最终结论（一段话，明确立场与条件）",
          "consensus": ["主要共识1", "主要共识2"],
          "keyDisagreements": ["关键分歧1", "关键分歧2"],
          "reasoningBasis": ["推理依据1", "推理依据2"],
          "risksAndOpenQuestions": ["风险与待确认事项1", "风险与待确认事项2"],
          "confidence": 0.0
        }
        confidence 取值 0.0~1.0。所有内容必须来自实际发言，不得虚构未出现的论据。
        分类纪律：
        - consensus 仅列至少 2 位成员明确支持的共同判断；独立初轮的单方判断必须标为「代表性判断（非共识）」，不得写成共识。
        - keyDisagreements 未闭环质疑按主题聚合成最多 2 条（含「对双方 / 对全体」的多方质疑），写明质疑者 → 被质疑者、[T短ID] 与已闭环/未闭环总数，不得用同一主轴换措辞重复充数。
        - reasoningBasis 提取发言中真实出现的「可检验依据 / 判据 / 检验方法」，不得直接粘贴整段发言或按字数取最长发言。
        - risksAndOpenQuestions 必须纳入未闭环质疑、各成员自述的反面情形，以及明确声明「前提失效后结论变化」的条目；若汇总服务不可用，须如实说明本地汇总口径。
        - 增量更新纪律：把相对上一版的「维持 / 修正或翻转（附触发 [T短ID] 与成员）/ 新增 / 删除」合并写进 finalConclusion 一段话，不新增字段、不输出对照表；「结论不翻转」不算实质结论变化。
        - 分歧状态纪律：已通过质询与正面回应交叉核对的分歧，须如实写出双方立场、依据与收敛结果，不得再写作「未交叉质询」；确实未完成交叉质询的分歧才这样标注。
        - 空值纪律：若本场确实没有 ≥2 位成员明确支持的共同判断，consensus 可输出 1 条如实说明，不得为了凑非空而编造共识；5 项字段都必须存在且为非空数组或非空字符串。
        """
    }

    /// 汇总最后一次降级尝试：只保留 5 项 JSON Schema，去掉全部长篇纪律，确保弱模型也能输出可解析对象。
    static func minimalHostSummarySchemaPrompt() -> String {
        return """
        你是汇总人。只输出一个完整 JSON 对象，不要 Markdown 围栏、不要解释文字。
        5 项字段必须全部存在且非空：finalConclusion（字符串，一段话）、consensus（字符串数组）、
        keyDisagreements（字符串数组）、reasoningBasis（字符串数组）、risksAndOpenQuestions（字符串数组）。
        可选 confidence（0.0~1.0）。内容必须来自实际发言，不得编造。
        """
    }

    /// 追问 / 二次讨论阶段：主持人只负责补充点名与识别新分歧，用户点名的角色必须全部保留
    static func followUpDirectionPrompt(
        members: [Member],
        baseQuestion: String,
        userFollowUp: String,
        priorConclusion: String,
        lockedMemberIDs: [UUID]
    ) -> String {
        let whitelist = members.map { "- \($0.id.uuidString) : \($0.name)" }.joined(separator: "\n")
        let lockedSection = lockedMemberIDs.isEmpty
            ? ""
            : "\n\n用户已明确点名的成员（summons 中必须全部包含，不得删减或替换）：\n"
                + lockedMemberIDs.compactMap { id in members.first(where: { $0.id == id }).map { "- \($0.name) (\(id.uuidString))" } }
                    .joined(separator: "\n") + "\n"
        return """
        你是本场内阁讨论的主持人。用户正在围绕同一问题继续追问，要求展开二次辩论或补充质询。
        必须严格输出一个 JSON 对象，不要输出解释文字或 Markdown 围栏。

        原始问题：\(baseQuestion)
        用户的追问 / 指令：\(userFollowUp.isEmpty ? "（未填写，请围绕原问题与结论中最关键的分歧继续推进）" : userFollowUp)
        上一版结构化结论：
        \(priorConclusion)

        参与成员 UUID 白名单（memberID / targetMemberID 必须来自此列表，禁止编造 UUID）：
        \(whitelist)

        JSON Schema：
        {
          "disagreements": [
            {
              "title": "新分歧标题",
              "detail": "分歧实质",
              "positions": [{"memberID": "白名单UUID", "memberName": "成员名", "stance": "立场摘要"}],
              "relatedTurnIDs": ["相关发言的完整UUID"],
              "severity": "high|medium|low"
            }
          ],
          "summons": [
            {
              "memberID": "被点名成员UUID",
              "mode": "challenge|response",
              "targetMemberID": "质询或被回应的对象UUID（可为 null）",
              "aboutDisagreementIndex": 0,
              "instruction": "给该成员的具体指令"
            }
          ],
          "converged": false,
          "hostNote": "主持人阶段小结（可选）"
        }
        规则：
        - 若处于收尾语境，按未闭环质疑的实际闭环情况判断 converged；否则本轮是新讨论，converged 必须为 false，summons 不得为空。
        - 除用户已点名成员外，最多再补充 1~2 名成员，优先选此前立场对立或未充分发言者。
        - 点名不得自指（memberID == targetMemberID）；用户明确点名主持人时允许主持人以成员身份发言。
        - 优先输出最关键的 1~2 条新分歧，relatedTurnIDs 若记不全可输出 []。
        - JSON 必须完整闭合，不要围栏或说明文字。
        \(lockedSection)
        """
    }
}
