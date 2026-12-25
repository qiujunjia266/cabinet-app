import Foundation

/// 结构化结论六级降级解析器：严格 JSON → 围栏 → 平衡括号 → 修复 → 章节 → 纯文本。
enum StructuredResultParser {
    static func parse(_ rawText: String) -> StructuredResult {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenced = JSONRepair.fencedJSON(from: rawText)
        let balanced = JSONRepair.balancedBraceJSON(from: rawText)

        let candidates: [(ParseStrategy, String)] = [
            (.strictJSON, trimmed),
            (.fencedJSON, fenced ?? ""),
            (.balancedBraceJSON, balanced ?? ""),
            (.repairedJSON, JSONRepair.repaired(balanced ?? fenced ?? trimmed))
        ]
        for (strategy, candidate) in candidates {
            guard !candidate.isEmpty, let object = jsonObject(from: candidate),
                  let result = makeResult(from: object, strategy: strategy, rawText: rawText) else {
                continue
            }
            return result
        }
        if let sectioned = sectionFallback(rawText) {
            return sectioned
        }
        return StructuredResult(
            finalConclusion: trimmed.isEmpty ? "主持人未返回可解析结论。" : trimmed,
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

    private static func sectionFallback(_ rawText: String) -> StructuredResult? {
        let mapping: [(String, String)] = [
            ("最终结论", "finalConclusion"),
            ("主要共识", "consensus"),
            ("关键分歧", "keyDisagreements"),
            ("推理依据", "reasoningBasis"),
            ("风险与待确认事项", "risksAndOpenQuestions")
        ]
        var buckets: [String: [String]] = [:]
        var current: String?
        for line in rawText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedHeading = trimmed.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
            var matched = false
            for (heading, key) in mapping where cleanedHeading.hasPrefix(heading) {
                current = key
                buckets[key] = []
                let remainder = String(cleanedHeading.dropFirst(heading.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "：: "))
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
