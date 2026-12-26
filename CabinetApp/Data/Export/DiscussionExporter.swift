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
        }

        struct ExportDisagreement: Codable, Sendable {
            let title: String
            let detail: String
            let severity: String
            let positions: [String]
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
        let result: ExportResult?
        let followUps: [ExportFollowUp]
    }

    static func makeDocument(from snapshot: SessionSnapshot) -> ExportDocument {
        ExportDocument(
            title: snapshot.title,
            question: snapshot.question,
            createdAt: snapshot.createdAt,
            completedAt: snapshot.completedAt,
            status: snapshot.status.rawValue,
            hostMemberName: snapshot.hostMemberName,
            roundsConfigured: snapshot.roundsConfigured,
            turns: snapshot.turns.map {
                ExportDocument.ExportTurn(
                    id: $0.id,
                    phase: $0.phase.rawValue,
                    roundIndex: $0.roundIndex,
                    memberName: $0.memberName,
                    kind: $0.kind.rawValue,
                    status: $0.status.rawValue,
                    content: $0.content,
                    latency: $0.latency,
                    promptTokens: $0.promptTokens,
                    completionTokens: $0.completionTokens
                )
            },
            disagreements: snapshot.disagreements.map {
                ExportDocument.ExportDisagreement(
                    title: $0.title,
                    detail: $0.detail,
                    severity: $0.severity.rawValue,
                    positions: $0.positions.map { "\($0.memberName)：\($0.stance)" }
                )
            },
            result: snapshot.result.map {
                ExportDocument.ExportResult(
                    finalConclusion: $0.finalConclusion,
                    consensus: $0.consensus,
                    keyDisagreements: $0.keyDisagreements,
                    reasoningBasis: $0.reasoningBasis,
                    risksAndOpenQuestions: $0.risksAndOpenQuestions,
                    confidence: $0.confidence,
                    parseStrategy: $0.parseStrategy.rawValue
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

        if let result = snapshot.result {
            lines += [
                "## 最终结论",
                "",
                result.finalConclusion,
                "",
                "### 主要共识",
                ""
            ]
            lines += bulletList(result.consensus)
            lines += ["", "### 关键分歧", ""]
            lines += bulletList(result.keyDisagreements)
            lines += ["", "### 推理依据", ""]
            lines += bulletList(result.reasoningBasis)
            lines += ["", "### 风险与待确认事项", ""]
            lines += bulletList(result.risksAndOpenQuestions)
            if let confidence = result.confidence {
                lines += ["", "置信度：\(String(format: "%.2f", confidence))（解析策略：\(result.parseStrategy.rawValue)）"]
            }
            lines.append("")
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
                lines.append("### \(modeName)（R\(item.startRound)–R\(item.endRound)，\(DateFormatting.string(from: item.createdAt))）")
                lines.append("")
                if !item.targetMemberNames.isEmpty {
                    lines.append("- 点名角色：\(item.targetMemberNames.joined(separator: "、"))")
                }
                if !item.text.isEmpty {
                    lines.append("- 用户追问 / 指令：\(item.text)")
                }
                lines.append("")
            }
        }

        if !snapshot.disagreements.isEmpty {
            lines += ["## 分歧记录", ""]
            for item in snapshot.disagreements {
                lines.append("### \(item.title)（\(item.severity.rawValue)，第 \(item.roundIndex) 轮）")
                lines.append("")
                lines.append(item.detail)
                lines.append("")
                for position in item.positions {
                    lines.append("- \(position.memberName)：\(position.stance)")
                }
                lines.append("")
            }
        }

        lines += ["## 全部发言", ""]
        for turn in snapshot.turns {
            lines.append("### [T\(DateFormatting.shortID(turn.id))] \(turn.memberName) · R\(turn.roundIndex) · \(turn.kind.rawValue)")
            lines.append("")
            if turn.status == .failed {
                lines.append("> 失败：\(RedactedLogger.redacted(turn.failure?.message ?? "未知错误"))")
            } else {
                lines.append(turn.content)
            }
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

    private static func bulletList(_ items: [String]) -> [String] {
        items.isEmpty ? ["（无）"] : items.map { "- \($0)" }
    }
}
