import Foundation

/// 导出白名单模型：绝不包含任何 API Key、keychainAccount 或请求头字段。
enum DiscussionExporter {
    struct ExportDocument: Codable, Sendable {
        struct ExportTurn: Codable, Sendable {
            let id: UUID
            let phase: String
            let roundIndex: Int
            let memberName: String
            let kind: String
            let status: String
            let content: String
            let latency: TimeInterval
            let promptTokens: Int?
            let completionTokens: Int?
            let detectedIntent: String
            let targetScope: String
            let targetMemberNames: [String]
            let addressedMemberNames: [String]
            let referencedTurnIDs: [String]
            let declaresConclusionUpdate: Bool
            let evidencePointCount: Int
        }

        struct ExportClosureEntry: Codable, Sendable {
            let shortID: String
            let roundIndex: Int
            let challengerName: String
            let targetScope: String
            let targetName: String
            let requiredResponderNames: [String]
            let respondedByMemberNames: [String]
            let isClosed: Bool
            let blockedReason: String?
            let forcedAttempts: Int
        }

        struct ExportDisagreement: Codable, Sendable {
            let title: String
            let detail: String
            let severity: String
            let positions: [String]
            let relatedTurnIDs: [String]
        }

        struct ExportResult: Codable, Sendable {
            let finalConclusion: String
            let consensus: [String]
            let keyDisagreements: [String]
            let reasoningBasis: [String]
            let risksAndOpenQuestions: [String]
            let confidence: Double?
            let parseStrategy: String
        }

        struct ExportFollowUp: Codable, Sendable {
            let createdAt: Date
            let mode: String
            let targetMemberNames: [String]
            let text: String
            let startRound: Int
            let endRound: Int
        }

        let title: String
        let question: String
        let createdAt: Date
        let completedAt: Date?
        let status: String
        let hostMemberName: String
        let roundsConfigured: Int
        let turns: [ExportTurn]
        let disagreements: [ExportDisagreement]
        let closureLedger: [ExportClosureEntry]
        let result: ExportResult?
        let followUps: [ExportFollowUp]
    }

    static func makeDocument(from snapshot: SessionSnapshot) -> ExportDocument {
        let nameByID = Dictionary(
            snapshot.turns.map { ($0.memberID, $0.memberName) },
            uniquingKeysWith: { first, _ in first }
        )
        let speechActs = SpeechActClassifier.classifyAll(turns: snapshot.turns, nameByID: nameByID)
        let ledger = DiscussionOrchestrator.challengeLedger(from: snapshot.turns)
        return ExportDocument(
            title: snapshot.title,
            question: snapshot.question,
            createdAt: snapshot.createdAt,
            completedAt: snapshot.completedAt,
            status: snapshot.status.rawValue,
            hostMemberName: snapshot.hostMemberName,
            roundsConfigured: snapshot.roundsConfigured,
            turns: snapshot.turns.map { turn in
                let act = speechActs[turn.id]
                return ExportDocument.ExportTurn(
                    id: turn.id,
                    phase: turn.phase.rawValue,
                    roundIndex: turn.roundIndex,
                    memberName: turn.memberName,
                    kind: turn.kind.rawValue,
                    status: turn.status.rawValue,
                    content: turn.content,
                    latency: turn.latency,
                    promptTokens: turn.promptTokens,
                    completionTokens: turn.completionTokens,
                    detectedIntent: act?.intent.rawValue ?? "unclassified",
                    targetScope: act?.targetScope.rawValue ?? "unspecified",
                    targetMemberNames: (act?.mentionedMemberIDs ?? []).compactMap { nameByID[$0] },
                    addressedMemberNames: (act?.addressedChallengerIDs ?? []).compactMap { nameByID[$0] },
                    referencedTurnIDs: (act?.referencedTurnIDs ?? []).map { "T\(DateFormatting.shortID($0))" },
                    declaresConclusionUpdate: act?.declaresConclusionUpdate ?? false,
                    evidencePointCount: act?.evidencePoints.count ?? 0
                )
            },
            disagreements: snapshot.disagreements.map {
                ExportDocument.ExportDisagreement(
                    title: $0.title,
                    detail: sanitizedDetail($0.detail, turns: snapshot.turns),
                    severity: $0.severity.rawValue,
                    positions: $0.positions.map { "\($0.memberName)：\($0.stance)" },
                    relatedTurnIDs: $0.relatedTurnIDs.map { "T\(DateFormatting.shortID($0))" }
                )
            },
            closureLedger: ledger.map { entry in
                ExportDocument.ExportClosureEntry(
                    shortID: "T\(DateFormatting.shortID(entry.turnID))",
                    roundIndex: entry.roundIndex,
                    challengerName: entry.challengerName,
                    targetScope: entry.targetScope.rawValue,
                    targetName: entry.targetName,
                    requiredResponderNames: entry.requiredResponders.compactMap { nameByID[$0] },
                    respondedByMemberNames: entry.respondedByMemberIDs.compactMap { nameByID[$0] },
                    isClosed: entry.isClosed,
                    blockedReason: entry.blockedReason,
                    forcedAttempts: entry.forcedAttempts
                )
            },
            result: snapshot.result.map { rawResult in
                // JSON 与 Markdown 五栏共用同一份口语化结果，避免双格式口径漂移
                let display = PlainLanguageNormalizer.normalize(
                    rawResult,
                    memberNames: Array(Set(snapshot.turns.map { $0.memberName }))
                )
                return ExportDocument.ExportResult(
                    finalConclusion: display.finalConclusion,
                    consensus: display.consensus,
                    keyDisagreements: display.keyDisagreements,
                    reasoningBasis: display.reasoningBasis,
                    risksAndOpenQuestions: display.risksAndOpenQuestions,
                    confidence: display.confidence,
                    parseStrategy: display.parseStrategy.rawValue
                )
            },
            followUps: snapshot.followUps.map {
                ExportDocument.ExportFollowUp(
                    createdAt: $0.createdAt,
                    mode: $0.mode.rawValue,
                    targetMemberNames: $0.targetMemberNames,
                    text: $0.text,
                    startRound: $0.startRound,
                    endRound: $0.endRound
                )
            }
        )
    }

    static func jsonText(for snapshot: SessionSnapshot) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(makeDocument(from: snapshot)),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func markdownText(for snapshot: SessionSnapshot) -> String {
        var lines: [String] = [
            "# \(snapshot.title)",
            "",
            "- 提问时间：\(DateFormatting.string(from: snapshot.createdAt))",
            "- 主持人：\(snapshot.hostMemberName)",
            "- 状态：\(snapshot.status.rawValue)",
            "- 配置轮数：\(snapshot.roundsConfigured)",
            "",
            "## 原始问题",
            "",
            snapshot.question,
            ""
        ]

        // 单次分类与五栏归一化：JSON / Markdown 复用同一份 document，避免两处口径漂移
        let document = makeDocument(from: snapshot)
        var runtimeMetadata: [String] = []
        if let result = snapshot.result, let display = document.result {
            // 面向用户五栏统一展示口语化文本；解析策略、诊断与把握度移入文末运行元数据
            lines += [
                "## 最终结论",
                "",
                display.finalConclusion,
                "",
                "### 主要共识",
                ""
            ]
            lines += bulletList(display.consensus)
            lines += ["", "### 关键分歧", ""]
            lines += bulletList(display.keyDisagreements)
            lines += ["", "### 推理依据", ""]
            lines += bulletList(display.reasoningBasis)
            lines += ["", "### 风险与待确认事项", ""]
            lines += bulletList(display.risksAndOpenQuestions)
            lines.append("")

            let strategyNote: String
            switch result.parseStrategy {
            case .localDeterministic:
                strategyNote = "本地确定性汇总（主持人汇总服务未返回可解析 JSON，统计以全部发言与质疑闭环账本为准）"
            case .strictJSON, .fencedJSON, .balancedBraceJSON, .repairedJSON:
                strategyNote = "主持人 JSON 解析：\(result.parseStrategy.rawValue)"
            case .sectionFallback, .plainTextFallback:
                strategyNote = "主持人输出降级解析：\(result.parseStrategy.rawValue)"
            }
            runtimeMetadata.append("> 解析策略：\(strategyNote)")
            if let diagnostics = summaryDiagnostics(from: result.rawText), !diagnostics.isEmpty {
                runtimeMetadata.append("> 汇总诊断：\(diagnostics)")
            }
            if let confidence = result.confidence {
                runtimeMetadata.append("结论把握度：\(String(format: "%.2f", confidence))")
            }
        }

        if !snapshot.followUps.isEmpty {
            lines += ["## 追问与二次辩论记录", ""]
            for item in snapshot.followUps {
                let modeName: String
                switch item.mode {
                case .question: modeName = "继续追问"
                case .debate: modeName = "指定角色二次辩论"
                case .challenge: modeName = "指定角色补充质询"
                }
                let roundLabel = item.startRound == item.endRound
                    ? "R\(item.startRound)"
                    : "R\(item.startRound)–R\(item.endRound)"
                lines.append("### \(modeName)（\(roundLabel)，\(DateFormatting.string(from: item.createdAt))）")
                lines.append("")
                if item.targetMemberNames.count > 3 {
                    lines.append("- 点名角色：全员参与（\(item.targetMemberNames.count) 位）")
                    lines.append("")
                    lines.append("<details><summary>展开点名明细</summary>")
                    lines.append("")
                    lines.append("- \(item.targetMemberNames.joined(separator: "、"))")
                    lines.append("")
                    lines.append("</details>")
                } else if !item.targetMemberNames.isEmpty {
                    lines.append("- 点名角色：\(item.targetMemberNames.joined(separator: "、"))")
                }
                if !item.text.isEmpty {
                    lines.append("- 用户追问 / 指令：\(item.text)")
                }
                lines.append("")
            }
        }

        if !snapshot.disagreements.isEmpty {
            lines += ["## 分歧记录", "", "> 编号用于回查『全部发言』", ""]
            for item in snapshot.disagreements {
                let severityLabel: String
                switch item.severity {
                case .high: severityLabel = "重要分歧"
                case .medium: severityLabel = "一般分歧"
                case .low: severityLabel = "次要分歧"
                }
                lines.append("### \(item.title)（\(severityLabel)，第 \(item.roundIndex) 轮）")
                lines.append("")
                lines.append(sanitizedDetail(item.detail, turns: snapshot.turns))
                lines.append("")
                if !item.relatedTurnIDs.isEmpty {
                    lines.append("- 关联发言：\(item.relatedTurnIDs.map { "T\(DateFormatting.shortID($0))" }.joined(separator: "、"))")
                    lines.append("")
                }
                for position in item.positions {
                    lines.append("- \(position.memberName)：\(PlainLanguageNormalizer.stripInternalMarkers(PlainLanguageNormalizer.applyGlossary(position.stance)))")
                }
                lines.append("")
            }
        }

        let closedCount = document.closureLedger.filter { $0.isClosed }.count
        let unresolvedCount = document.closureLedger.count - closedCount
        lines += [
            "## 质疑闭环账本",
            "",
            "- 质疑总数：\(document.closureLedger.count)（已闭环 \(closedCount) 条、未闭环 \(unresolvedCount) 条）",
            ""
        ]
        if document.closureLedger.isEmpty {
            lines += ["（本场未登记质疑）", ""]
        } else {
            for entry in document.closureLedger {
                let line = "- [\(entry.shortID)] R\(entry.roundIndex) \(entry.challengerName) → \(entry.targetName)"
                    + "［范围：\(entry.targetScope)］"
                    + "；需回应：\(entry.requiredResponderNames.isEmpty ? "未指明" : entry.requiredResponderNames.joined(separator: "、"))"
                    + "；已回应：\(entry.respondedByMemberNames.isEmpty ? "无" : entry.respondedByMemberNames.joined(separator: "、"))"
                    + "；是否闭环：\(entry.isClosed ? "是" : "否")"
                    + "；强制补位：\(entry.forcedAttempts) 次"
                lines.append(line)
                if let reason = entry.blockedReason {
                    lines.append("  - 阻断原因：\(reason)（非回避）")
                }
            }
            lines.append("")
        }

        lines += ["## 全部发言（调度标签 / 内容识别 / 质疑与回应对象）", ""]
        for exportTurn in document.turns {
            lines.append("### [T\(DateFormatting.shortID(exportTurn.id))] \(exportTurn.memberName) · R\(exportTurn.roundIndex) · 调度=\(exportTurn.kind) · 识别=\(exportTurn.detectedIntent)")
            lines.append("")
            var meta = "- 识别范围：\(exportTurn.targetScope)"
            if !exportTurn.targetMemberNames.isEmpty {
                meta += "；对象：\(exportTurn.targetMemberNames.joined(separator: "、"))"
            }
            if !exportTurn.addressedMemberNames.isEmpty {
                meta += "；回应对象：\(exportTurn.addressedMemberNames.joined(separator: "、"))"
            }
            if !exportTurn.referencedTurnIDs.isEmpty {
                meta += "；引用：\(exportTurn.referencedTurnIDs.joined(separator: "、"))"
            }
            if exportTurn.declaresConclusionUpdate {
                meta += "；声明结论变化"
            }
            if exportTurn.evidencePointCount > 0 {
                meta += "；可检验依据 \(exportTurn.evidencePointCount) 条"
            }
            lines.append(meta)
            lines.append("")
            if exportTurn.status == "failed" {
                let failure = snapshot.turns.first { $0.id == exportTurn.id }?.failure?.message ?? "未知错误"
                lines.append("> 失败：\(RedactedLogger.redacted(failure))")
            } else {
                lines.append(exportTurn.content)
            }
            lines.append("")
        }
        if !runtimeMetadata.isEmpty {
            lines += ["## 运行元数据（仅供排查）", ""]
            lines += runtimeMetadata
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    static func fileName(for snapshot: SessionSnapshot, ext: String) -> String {
        let datePart = DateFormatting.string(from: snapshot.createdAt)
            .replacingOccurrences(of: "[^0-9]", with: "", options: .regularExpression)
        let titlePart = snapshot.title.prefix(20)
            .replacingOccurrences(of: "[\\/:*?\"<>|\\s]", with: "_", options: .regularExpression)
        return "Cabinet_\(datePart)_\(titlePart).\(ext)"
    }

    static func makeTemporaryFile(content: String, fileName: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CabinetExports", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 本地确定性汇总的 rawText 中带有诊断字段时，导出「汇总诊断」便于定位主持人汇总失败原因。
    private static func summaryDiagnostics(from rawText: String) -> String? {
        guard let data = rawText.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["__cabinetLocalSummary"] as? Bool == true else { return nil }
        return object["__summaryDiagnostics"] as? String
    }

    private static func bulletList(_ items: [String]) -> [String] {
        items.isEmpty ? ["（无）"] : items.map { "- \($0)" }
    }

    /// 导出时脱敏并校准分歧详情：剥离内部识别术语；若被指「尚未正面回应」的质疑实际已有
    /// 被质疑者本人的成功回应，不再输出过时指控，避免与质疑闭环账本自相矛盾。
    private static func sanitizedDetail(_ detail: String, turns: [Turn]) -> String {
        var cleaned = detail
        let jargonPatterns = [
            "本地确定性识别：[^。；]*。?",
            "核心句相似度\\s*[0-9.]+",
            "发起质询/回应"
        ]
        for pattern in jargonPatterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        cleaned = cleaned.replacingOccurrences(of: "（）", with: "")
            .replacingOccurrences(of: "。。", with: "。")
            .trimmingCharacters(in: CharacterSet(charactersIn: " 。；："))
        guard cleaned.contains("尚未正面回应") else {
            return PlainLanguageNormalizer.applyGlossary(PlainLanguageNormalizer.stripInternalMarkers(cleaned))
        }
        let pattern = "[^。；]*尚未正面回应\\s*\\[?T?([0-9A-Fa-f]{5,6})\\]?[^。；]*"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
              let group = Range(match.range(at: 1), in: cleaned),
              let range = Range(match.range, in: cleaned) else { return cleaned }
        let shortID = String(cleaned[group]).uppercased()
        guard let challenged = turns.first(where: { DateFormatting.shortID($0.id).uppercased() == shortID }) else {
            return PlainLanguageNormalizer.applyGlossary(PlainLanguageNormalizer.stripInternalMarkers(cleaned))
        }
        let hasResponse = turns.contains { turn in
            guard turn.status == .succeeded, turn.startedAt >= challenged.startedAt else { return false }
            // 被质疑者本人回应、以其为对象的回应，或回应语境下引用其发言才算闭环；
            // 第三方纯引用（.analysis / .challenge 且未指向被质疑者）不得抹除未闭环指控。
            return turn.memberID == challenged.memberID
                || turn.targetMemberID == challenged.memberID
                || (turn.citedTurnIDs.contains(challenged.id) && turn.kind == .response)
        }
        guard hasResponse else {
            return PlainLanguageNormalizer.applyGlossary(PlainLanguageNormalizer.stripInternalMarkers(cleaned))
        }
        cleaned.replaceSubrange(range, with: "（相关质疑已在本场后续发言中正面回应，详见质疑闭环账本）")
        return PlainLanguageNormalizer.applyGlossary(
            PlainLanguageNormalizer.stripInternalMarkers(cleaned.replacingOccurrences(of: "。。", with: "。"))
        )
    }
}
