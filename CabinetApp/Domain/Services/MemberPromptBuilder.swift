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
            : "\n上一版结论（只作背景，不得复述成维持/新增清单）：\n\(priorConclusion)\n"
        let statsSection = closureStats.isEmpty ? "" : "\n质疑闭环统计：\(closureStats)\n"
        let internalHeader = (priorSection.isEmpty && statsSection.isEmpty && unresolvedSection.isEmpty)
            ? ""
            : "\n以下为内部核对信息（仅供你判断来源与冲突，严禁写进输出）："
        return """
        你是本场内阁讨论的主持人与汇总人。读者是一位不懂投资术语、只想弄明白自己问题的普通人，
        你的全部输出都要让他不用查词典就能读懂。
        必须严格输出一个完整 JSON 对象，不要输出 Markdown 围栏或额外说明。

        原始问题：\(question)\(failureSection)\(internalHeader)\(priorSection)\(statsSection)\(unresolvedSection)

        严格按以下 5 项内容输出（不得新增其他内容项；confidence 为可选数值字段）：
        {
          "finalConclusion": "最终结论（180~260 字，2~4 个自然段，用空行分隔，单段不超过 120 汉字）",
          "consensus": ["主要共识1", "主要共识2"],
          "keyDisagreements": ["关键分歧1", "关键分歧2"],
          "reasoningBasis": ["推理依据1", "推理依据2"],
          "risksAndOpenQuestions": ["风险与待确认事项1", "风险与待确认事项2"],
          "confidence": 0.0
        }
        confidence 取值 0.0~1.0（JSON 中自然段空行写作转义换行 \\n\\n）。所有内容必须来自实际发言，不得虚构未出现的论据。

        【最高优先级｜读者语言纪律】面向普通读者，5 项一律用大白话，每条只说一句话：
        - 严禁出现 [T短ID]、[T889AD4/TF9E501] 一类编号、张一鸣T423B20 式贴号、R1/R2/R5 轮次、【已交叉质询】等内部标签、
          「已闭环 X / 未闭环 Y」等闭环统计数字，以及「维持 / 新增 / 无翻转 / 相对上一版 / 本轮 / 细则均不变 / 结论修正 / 强制补位」
          等版本流水账；上一版结论只作背景，不得复述成维持/新增清单。
        - 用户提示词与内部核对信息里的 [T短ID]、R 轮次、闭环统计只用于内部核对来源与冲突；需要指明观点归属时直接写成员姓名，严禁写进输出。
        - 严禁未解释的术语：BEC、PMF、CAC、LTV、ARR、all-in、杠铃、斜率尺、三指标尺、认知租、垄断态、双层框架、生存闭环、MVP、SaaS。
          一律换成大白话，例如「有陌生人愿意反复付钱」「形成别人很难抢走的稳定客户」「全力投入」「先做稳当的小生意、再拿小钱试高回报的新点子」
          「早期看几个向好信号」「过一两年再看复购、获客成本和提价」；若必须保留数字门槛，就用「先找 10 个不认识的付费客户」这种说法。
        - 不得为了好懂而删掉真实对立；单方判断只写「某成员认为」，不得写成全体共识。

        finalConclusion 写作契约（180~260 字，2~4 个自然段，段间空行，单段不超过 120 汉字），依次回答三件事：
        ① 直接回答原问题：能做哪几类、现在有没有跑通、附带什么条件；
        ② 普通人现在该做的第一步：具体动作、时间盒、可验收标准；
        ③ 还不确定什么：哪些点仍有争议、需要自己拿真实数据验证什么。
        不写开场白、不写总结陈词、不复述轮次与版本变化。

        分类纪律：
        - consensus 仅列至少 2 位成员明确支持的共同判断，每条一句话大白话；独立初轮的单方判断必须标为「某成员认为（非共识）」，不得写成共识。
        - keyDisagreements 未闭环质疑按主题聚合成最多 2 条（含「对双方 / 对全体」的多方质疑），每条一句话同时写明双方立场与具体分歧点；
          不得同主轴换措辞重复充数，不写统计数字与编号。
        - reasoningBasis 写「谁用什么具体办法验证」，保留原始数字门槛与成员姓名，不得直接粘贴整段发言或按字数取最长发言。
        - risksAndOpenQuestions 必须纳入未闭环质疑、各成员自述的反面情形，以及明确声明「前提失效后结论变化」的条目；
          若成员给出的数字门槛互相冲突，须如实写明「各成员门槛未统一、需要自己用真实数据校准」。
        - 冲突阈值纪律：不同成员的数字门槛冲突时，严禁在 finalConclusion 里把它们并列成一套可执行标准；
          finalConclusion 只用一句大白话给最易起步的建议做法，冲突详情与各自门槛写进 risksAndOpenQuestions，不替成员拍板。
        - 空值纪律：若本场确实没有 ≥2 位成员明确支持的共同判断，consensus 可输出 1 条如实说明，不得为了凑非空而编造共识；
          5 项字段都必须存在且为非空数组或非空字符串。
        """
    }

    /// 汇总最后一次降级尝试：只保留 5 项 JSON Schema 与读者语言纪律，确保弱模型也能输出可解析对象。
    static func minimalHostSummarySchemaPrompt() -> String {
        return """
        你是汇总人。只输出一个完整 JSON 对象，不要 Markdown 围栏、不要解释文字。
        5 项字段必须全部存在且非空：finalConclusion（字符串，2~4 个自然段，用空行分隔）、consensus（字符串数组）、
        keyDisagreements（字符串数组）、reasoningBasis（字符串数组）、risksAndOpenQuestions（字符串数组）。
        可选 confidence（0.0~1.0）。内容必须来自实际发言，不得编造。
        用普通人看得懂的大白话；禁止编号、轮次、闭环统计与BEC/PMF/CAC/all-in/杠铃等内部术语；
        禁止维持/新增/无翻转等版本流水账；5 项全部非空。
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
