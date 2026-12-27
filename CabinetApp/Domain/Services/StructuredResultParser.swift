import Foundation

/// 结构化结论六级降级解析器：严格 JSON → 围栏 → 平衡括号 → 修复 → 章节 → 纯文本。
enum StructuredResultParser {
    static func parse(_ rawText: String) -> StructuredResult {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        // 本地确定性汇总会把 5 项序列化进 rawText；带哨兵字段时必须保留「本地汇总」标识，
        // 避免用户点击「重新解析原文」后被误判为「严格 JSON」，掩盖降级事实。
        if trimmed.contains("\"__cabinetLocalSummary\""),
           let object = jsonObject(from: trimmed),
           object["__cabinetLocalSummary"] as? Bool == true,
           let local = makeResult(from: object, strategy: .localDeterministic, rawText: rawText) {
            return local
        }
        let fenced = JSONRepair.fencedJSON(from: rawText)
        let balanced = JSONRepair.balancedBraceJSON(from: rawText)
        // 主持人常在说明文字后直接跟一个被截断的 JSON 对象；先按全文补齐截断，再尝试围栏与平衡片段。
        let truncatedFull = JSONRepair.closeTruncatedJSON(from: trimmed) ?? ""
        let truncatedFenced = JSONRepair.closeTruncatedJSON(from: fenced ?? "") ?? ""
        let truncated = JSONRepair.closeTruncatedJSON(from: balanced ?? "") ?? ""
        let candidates: [(ParseStrategy, String)] = [
            (.strictJSON, trimmed),
            (.fencedJSON, fenced ?? ""),
            (.balancedBraceJSON, balanced ?? ""),
            (.repairedJSON, truncatedFull),
            (.repairedJSON, truncatedFenced),
            (.repairedJSON, truncated),
            (.repairedJSON, JSONRepair.repaired(balanced ?? fenced ?? trimmed))
        ]
        for (strategy, candidate) in candidates {
            guard !candidate.isEmpty, let object = jsonObject(from: candidate),
                  let result = makeResult(from: object, strategy: strategy, rawText: rawText) else {
                continue
            }
            return result
        }
        if let recovered = partialJSONRecovery(rawText) {
            return recovered
        }
        if let sectioned = sectionFallback(rawText) {
            return sectioned
        }
        return StructuredResult(
            finalConclusion: trimmed.isEmpty
                ? "主持人汇总服务暂未返回可解析内容，请结合本场实际发言与分歧记录复核。"
                : trimmed,
            consensus: [],
            keyDisagreements: [],
            reasoningBasis: [],
            risksAndOpenQuestions: [],
            confidence: nil,
            rawText: rawText,
            parseStrategy: .plainTextFallback
        )
    }

    // MARK: - Private

    private static func jsonObject(from text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return nil
        }
        return object
    }

    private static func makeResult(
        from object: [String: Any],
        strategy: ParseStrategy,
        rawText: String
    ) -> StructuredResult? {
        let conclusion = nonEmptyString(object["finalConclusion"])
            ?? nonEmptyString(object["final_conclusion"])
        let consensus = stringArray(object["consensus"]) ?? []
        let disagreements = stringArray(object["keyDisagreements"])
            ?? stringArray(object["key_disagreements"]) ?? []
        let basis = stringArray(object["reasoningBasis"])
            ?? stringArray(object["reasoning_basis"]) ?? []
        let risks = stringArray(object["risksAndOpenQuestions"])
            ?? stringArray(object["risks_and_open_questions"]) ?? []
        guard conclusion != nil || !consensus.isEmpty || !disagreements.isEmpty
                || !basis.isEmpty || !risks.isEmpty else {
            return nil
        }
        let confidenceValue: Double?
        if let number = object["confidence"] as? NSNumber {
            let doubleValue = number.doubleValue
            confidenceValue = (0.0...1.0).contains(doubleValue) ? doubleValue : nil
        } else if let doubleValue = object["confidence"] as? Double {
            confidenceValue = (0.0...1.0).contains(doubleValue) ? doubleValue : nil
        } else {
            confidenceValue = nil
        }
        return StructuredResult(
            finalConclusion: conclusion ?? "（主持人未给出单一结论，见下列分项）",
            consensus: consensus,
            keyDisagreements: disagreements,
            reasoningBasis: basis,
            risksAndOpenQuestions: risks,
            confidence: confidenceValue,
            rawText: rawText,
            parseStrategy: strategy
        )
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringArray(_ value: Any?) -> [String]? {
        if let array = value as? [Any] {
            let items = array.compactMap { nonEmptyString($0) }
            return items.isEmpty ? nil : items
        }
        if let text = nonEmptyString(value) {
            let lines = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .map { line in
                    line.replacingOccurrences(of: "^\\s*[-*•]\\s*", with: "", options: .regularExpression)
                }
                .filter { !$0.isEmpty }
            return lines.isEmpty ? nil : lines
        }
        return nil
    }

    /// 主持人输出在中途被截断时，按字段抢救出可用的结构化内容
    private static func partialJSONRecovery(_ rawText: String) -> StructuredResult? {
        let sources = [JSONRepair.fencedJSON(from: rawText) ?? rawText, rawText]
        for source in sources {
            let repaired = JSONRepair.repaired(source)
            let conclusion = extractJSONStringField(named: "finalConclusion", from: repaired)
                ?? extractJSONStringField(named: "final_conclusion", from: repaired)
            let consensus = extractJSONStringArrayField(named: "consensus", from: repaired)
            let disagreements = extractJSONStringArrayField(named: "keyDisagreements", from: repaired)
                ?? extractJSONStringArrayField(named: "key_disagreements", from: repaired)
            let basis = extractJSONStringArrayField(named: "reasoningBasis", from: repaired)
                ?? extractJSONStringArrayField(named: "reasoning_basis", from: repaired)
            let risks = extractJSONStringArrayField(named: "risksAndOpenQuestions", from: repaired)
                ?? extractJSONStringArrayField(named: "risks_and_open_questions", from: repaired)
            guard conclusion != nil || !consensus.isEmpty || !disagreements.isEmpty
                    || !basis.isEmpty || !risks.isEmpty else {
                continue
            }
            return StructuredResult(
                finalConclusion: conclusion ?? "（主持人未给出单一结论，见下列分项）",
                consensus: consensus,
                keyDisagreements: disagreements,
                reasoningBasis: basis,
                risksAndOpenQuestions: risks,
                confidence: nil,
                rawText: rawText,
                parseStrategy: .repairedJSON
            )
        }
        return nil
    }

    private static func extractJSONStringField(named key: String, from text: String) -> String? {
        let pattern = "\"" + NSRegularExpression.escapedPattern(for: key) + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let group = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let raw = String(text[group])
        let unescaped = raw.replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\r", with: "\r")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
        return nonEmptyString(unescaped)
    }

    private static func extractJSONStringArrayField(named key: String, from text: String) -> [String] {
        let pattern = "\"" + NSRegularExpression.escapedPattern(for: key) + "\"\\s*:\\s*\\[([^\\]]*)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let group = Range(match.range(at: 1), in: text) else {
            return []
        }
        var body = String(text[group])
        if let nextField = try? NSRegularExpression(pattern: "\\n\\s*\"[A-Za-z_]+\"\\s*:"),
           let boundary = nextField.firstMatch(in: body, range: NSRange(body.startIndex..<body.endIndex, in: body)),
           let cut = Range(boundary.range, in: body) {
            body = String(body[..<cut.lowerBound])
        }
        let itemPattern = "\"((?:[^\"\\\\]|\\\\.)*)\""
        guard let itemRegex = try? NSRegularExpression(pattern: itemPattern) else { return [] }
        return itemRegex.matches(in: body, range: NSRange(body.startIndex..<body.endIndex, in: body))
            .compactMap { match in
                guard let group = Range(match.range(at: 1), in: body) else { return nil }
                return nonEmptyString(String(body[group]))
            }
    }

    private static func sectionFallback(_ rawText: String) -> StructuredResult? {
        let mapping: [(String, String)] = [
            ("最终结论", "finalConclusion"),
            ("主要共识", "consensus"),
            ("关键分歧", "keyDisagreements"),
            ("推理依据", "reasoningBasis"),
            ("风险与待确认事项", "risksAndOpenQuestions"), ("风险与待确认", "risksAndOpenQuestions")
        ]
        var buckets: [String: [String]] = [:]
        var current: String?
        for line in rawText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            // 兼容「1. 最终结论：」「**最终结论**：」「一、主要共识」「## 关键分歧」等常见排版
            let cleanedHeading = trimmed
                .replacingOccurrences(of: "^\\s*(?:#+|\\*\\*|\\d+[.、)]|[一二三四五][、.])\\s*", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\*\\*$", with: "")
            var matched = false
            for (heading, key) in mapping where cleanedHeading.hasPrefix(heading) {
                current = key
                buckets[key] = buckets[key] ?? []
                let remainder = String(cleanedHeading.dropFirst(heading.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "：: **"))
                if !remainder.isEmpty { buckets[key]?.append(remainder) }
                matched = true
                break
            }
            if matched { continue }
            guard let current, !trimmed.isEmpty else { continue }
            let cleaned = trimmed.replacingOccurrences(of: "^\\s*[-*•]\\s*", with: "", options: .regularExpression)
            buckets[current]?.append(cleaned)
        }
        let conclusion = (buckets["finalConclusion"] ?? []).joined(separator: "\n")
        guard !conclusion.isEmpty || buckets.values.contains(where: { !$0.isEmpty }) else { return nil }
        return StructuredResult(
            finalConclusion: conclusion.isEmpty ? "（请查看分项内容或原始输出）" : conclusion,
            consensus: buckets["consensus"] ?? [],
            keyDisagreements: buckets["keyDisagreements"] ?? [],
            reasoningBasis: buckets["reasoningBasis"] ?? [],
            risksAndOpenQuestions: buckets["risksAndOpenQuestions"] ?? [],
            confidence: nil,
            rawText: rawText,
            parseStrategy: .sectionFallback
        )
    }
}
