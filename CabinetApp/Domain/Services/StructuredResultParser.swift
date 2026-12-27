import Foundation

/// 结构化结论六级降级解析器：严格 JSON → 围栏 → 平衡括号 → 修复 → 章节 → 纯文本。
enum StructuredResultParser {
    /// 英文推理前缀正则：推理型模型常先写「Let me analyze this task carefully...」再给正文，
    /// 若不剥离，后续 JSON / Markdown 五段式会被整包当作纯文本丢弃。
    nonisolated private static let reasoningPreamblePattern =
        #"^\s*(?:Let me|I need to|I will|I'll|First|Now|Wait|To answer|The user|The topic|This is|I must|Before|Step\s*\d|Okay|Sure)[,.:;\s\-—]"#

    /// 剥离开头的英文思考引导段，停在第一条 JSON 花括号、Markdown 标题或中文实质行。
    /// 只跳过明确的英文推理行，绝不删除中文业务内容。
    nonisolated static func stripLeadingReasoningPreamble(_ rawText: String) -> String {
        let lines = rawText.components(separatedBy: .newlines)
        var skipUntil = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { skipUntil += 1; continue }
            let cjk = countCJK(trimmed)
            let letters = countASCIILetters(trimmed)
            let isReasoningLine = isMetaLine(trimmed)
                || isMetaLinePrefix(trimmed)
                || isEnglishOnlyReasoningLine(trimmed)
                || (cjk < 8 && letters >= 12
                    && trimmed.range(of: reasoningPreamblePattern, options: [.regularExpression, .caseInsensitive]) != nil)
            if isReasoningLine && !trimmed.contains("{") && !trimmed.hasPrefix("#") {
                skipUntil += 1
                continue
            }
            break
        }
        guard skipUntil > 0, skipUntil < lines.count else { return rawText }
        let stripped = lines.dropFirst(skipUntil).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? rawText : stripped
    }

    static func parse(_ rawText: String) -> StructuredResult {
        let source = stripLeadingReasoningPreamble(rawText)
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        // 本地确定性汇总会把 5 项序列化进 rawText；带哨兵字段时必须保留「本地汇总」标识，
        // 避免用户点击「重新解析原文」后被误判为「严格 JSON」，掩盖降级事实。
        if trimmed.contains("\"__cabinetLocalSummary\""),
           let object = jsonObject(from: trimmed),
           object["__cabinetLocalSummary"] as? Bool == true,
           let local = makeResult(from: object, strategy: .localDeterministic, rawText: rawText) {
            return local
        }
        let fenced = JSONRepair.fencedJSON(from: source)
        let balanced = JSONRepair.balancedBraceJSON(from: source)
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
                  let result = makeResult(from: object, strategy: strategy, rawText: rawText),
                  isCredibleSummary(result) else {
                continue
            }
            return result
        }
        if let recovered = partialJSONRecovery(source), Self.isCredibleSummary(recovered) {
            return recovered
        }
        if let sectioned = sectionFallback(source), Self.isCredibleSummary(sectioned) {
            return sectioned
        }
        let fallbackText = trimmed.isEmpty
            ? rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmed
        return StructuredResult(
            finalConclusion: fallbackText.isEmpty
                ? "主持人汇总服务暂未返回可解析内容，请结合本场实际发言与分歧记录复核。"
                : fallbackText,
            consensus: [],
            keyDisagreements: [],
            reasoningBasis: [],
            risksAndOpenQuestions: [],
            confidence: nil,
            rawText: rawText,
            parseStrategy: .plainTextFallback
        )
    }

    /// 统一元标记库（大小写不敏感）：parse / isCredibleSummary / sectionFallback / reparseForDisplay
    /// 共用这唯一一份列表，杜绝两份标记表漂移。
    nonisolated static let metaMarkers: [String] = [
        "Wait —", "Wait,", "per user request", "The user's message contains",
        "The user's final instruction", "The system prompt says", "So my output should be",
        "One paragraph:", "One paragraph (", "Since this is the first summary",
        "Since this is first summary", "Since it's the first summary", "there's a conflict",
        "I can frame it", "I'll note that", "I'll note the baseline", "I'll note ",
        "I should state", "I should reflect", "each section must have at least",
        "Each section at least 1 item", "content must come from actual statements",
        "no fabrication", "The final conclusion should merge",
        "merge maintenance/revision/flip", "Key points to include:", "The instruction says:",
        "Let me structure:", "Let me think", "unclosed questions aggregated into",
        "The stats say", "this is a remaining disagreement", "partially converged on",
        "mostly closed but", "'s remaining:", "Remaining open:",
        "The discussion has converged on:", "请严格按系统提示中的",
        "请严格按以下五个标题输出", "不要输出其他标题、推理过程或对本指令的复述",
        "输出一个完整闭合的对象", "no other titles", "as an AI language model",
        "Original question:", "Previous version conclusion:", "Closed-loop statistics:",
        "Full statements (excerpts):", "Let me analyze this task carefully",
        "Let me analyze this discussion", "Let me analyze", "The user wants me to",
        "The topic is about", "I need to analyze", "I'll analyze",
        "解析策略", "sectionFallback", "plainTextFallback"
    ]

    /// 仅作为行尾英文自语裁剪规则的标记：它们在 metaMarkers 中登记，但由 stripEnglishScaffold
    /// 裁掉尾注后保留中文实质（L29/L32），绝不可作为「整行剔除」条件。
    nonisolated private static let englishTailScaffoldMarkers: Set<String> = [
        "partially converged on", "mostly closed but"
    ]

    /// 行首锚定的元指令前缀（如 "- Also: ..."），避免误伤正文中的普通英文词。
    nonisolated private static let metaLinePrefixPattern =
        #"^[-*•>]?\s*(?:Also|However|Therefore|In addition|Note that|Finally|Summary)\s*:"#

    nonisolated static func isMetaLine(_ line: String) -> Bool {
        metaMarkers.contains { marker in
            !englishTailScaffoldMarkers.contains(marker)
                && line.localizedCaseInsensitiveContains(marker)
        }
    }

    nonisolated static func isMetaLinePrefix(_ line: String) -> Bool {
        line.range(of: metaLinePrefixPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 与 isMetaLine 保持同一两级口径：全量 metaMarkers 由 isMetaLine 逐行判定，
    /// 尾注类标记仍由 stripEnglishScaffold 裁剪，不误拒「中文 + 英文尾注」的 JSON 字段。
    nonisolated static func isMetaReasoning(_ text: String) -> Bool {
        text.components(separatedBy: .newlines).contains { isMetaLine($0) || isMetaLinePrefix($0) }
    }

    /// 纯英文自语行：字母 ≥24 且汉字 ≤3 且 汉字*3 < 字母数；
    /// 中文实质 + 英文尾注的行（如 cjk17/eng67）不会被误判。
    nonisolated static func isEnglishOnlyReasoningLine(_ line: String) -> Bool {
        let cjk = countCJK(line)
        let letters = countASCIILetters(line)
        return letters >= 24 && cjk <= 3 && cjk * 3 < letters
    }

    /// 剥行首英文脚手架前缀（One paragraph: / 塔勒布's remaining: 等）、裁行尾英文自语尾巴
    /// （" - partially converged on..."、" - mostly closed but..."），保留中文实质；
    /// 清洗后仍命中统一元标记或行首锚定前缀的行整行丢弃（返回空串）。
    nonisolated static func stripEnglishScaffold(_ line: String) -> String {
        guard !isMetaLinePrefix(line) else { return "" }
        var cleaned = line
        cleaned = cleaned.replacingOccurrences(
            of: #"^[-*•>]?\s*(?:In\s+one|One)\s+paragraph\s*:\s*"#,
            with: "", options: [.regularExpression, .caseInsensitive]
        )
        // "塔勒布's remaining: ..." → "塔勒布：..."，保留发言人归属与中文实质
        cleaned = cleaned.replacingOccurrences(
            of: #"^([-*•>]?\s*)([一-鿿A-Za-z]{1,12})'s\s+remaining\s*:\s*"#,
            with: "$1$2：", options: [.regularExpression, .caseInsensitive]
        )
        // 裁行尾英文自语尾巴（L29 / L32），保留中文分歧名
        cleaned = cleaned.replacingOccurrences(
            of: #"\s+-\s+(?:partially converged on|mostly closed but).*$"#,
            with: "", options: [.regularExpression, .caseInsensitive]
        )
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isMetaLine(cleaned), !isMetaLinePrefix(cleaned),
              !isEnglishOnlyReasoningLine(cleaned) else { return "" }
        return cleaned
    }

    nonisolated private static func countCJK(_ text: String) -> Int {
        text.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
    }

    nonisolated private static func countASCIILetters(_ text: String) -> Int {
        text.unicodeScalars.filter {
            ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A)
        }.count
    }

    /// 主持人输出预检：逐字段 + 逐行语言闸门，严禁用五栏合并统计稀释思维链与英文自语。
    nonisolated static func isCredibleSummary(_ result: StructuredResult) -> Bool {
        let fields: [(String, [String])] = [
            ("finalConclusion", [result.finalConclusion]),
            ("consensus", result.consensus),
            ("keyDisagreements", result.keyDisagreements),
            ("reasoningBasis", result.reasoningBasis),
            ("risksAndOpenQuestions", result.risksAndOpenQuestions)
        ]
        var hasSubstantiveLine = false
        for (name, items) in fields {
            let joined = items.joined(separator: "\n")
            guard !isMetaReasoning(joined) else { return false }
            let cjk = countCJK(joined)
            let letters = countASCIILetters(joined)
            let minCJK = name == "finalConclusion" ? 40 : 20
            guard cjk >= minCJK else { return false }
            let ratio = Double(cjk) / Double(max(1, letters))
            let share = Double(cjk) / Double(max(1, cjk + letters))
            guard ratio >= 1.0, share >= 0.60 else { return false }
            for rawLine in joined.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }
                let lineCJK = countCJK(line)
                let lineLetters = countASCIILetters(line)
                // 逐行 cjk>=8 且 cjk>=eng，保留 CAC:LTV≥1:3 / CAC×2 / 微SaaS / ARR / James Clear 等术语
                guard lineCJK >= 8,
                      Double(lineCJK) / Double(max(1, lineLetters)) >= 1.0,
                      !(lineCJK <= 5 && lineLetters >= 40),
                      !isMetaLine(line),
                      !isMetaLinePrefix(line),
                      !isEnglishOnlyReasoningLine(line) else { return false }
                hasSubstantiveLine = true
            }
        }
        return hasSubstantiveLine
    }

    /// UI「本地重新解析原文」入口：先按统一元标记与英文脚手架清洗思维链行，
    /// 再做一次更激进的字段抢救；sectionFallback 不得早退，必须走清洗重试。
    static func reparseForDisplay(_ rawText: String) -> StructuredResult {
        let first = parse(rawText)
        if isCredibleSummary(first),
           first.parseStrategy != .plainTextFallback,
           first.parseStrategy != .sectionFallback {
            return first
        }
        let cleaned = rawText.components(separatedBy: .newlines)
            .compactMap { line -> String? in
                guard !isMetaLinePrefix(line), !isEnglishOnlyReasoningLine(line) else { return nil }
                let stripped = stripEnglishScaffold(line)
                guard !stripped.isEmpty, !isMetaLine(stripped), !isMetaLinePrefix(stripped),
                      !isEnglishOnlyReasoningLine(stripped) else { return nil }
                return stripped
            }
            .joined(separator: "\n")
        let retry = parse(cleaned)
        if isCredibleSummary(retry), retry.parseStrategy != .plainTextFallback {
            return retry
        }
        // 从残片中按「finalConclusion / consensus / keyDisagreements / ...」键值对抢救
        if let salvaged = keyValueRecovery(cleaned), isCredibleSummary(salvaged) {
            return salvaged
        }
        return StructuredResult(
            finalConclusion: "原文含思维链或格式异常，未能恢复出可信的结构化结论；请展开「查看原始输出」核对，或重新发起汇总。",
            consensus: [], keyDisagreements: [], reasoningBasis: [], risksAndOpenQuestions: [],
            confidence: nil, rawText: rawText, parseStrategy: .plainTextFallback
        )
    }

    private static func keyValueRecovery(_ text: String) -> StructuredResult? {
        let fields: [(String, String)] = [
            ("finalConclusion", "finalConclusion"), ("consensus", "consensus"),
            ("keyDisagreements", "keyDisagreements"), ("reasoningBasis", "reasoningBasis"),
            ("risksAndOpenQuestions", "risksAndOpenQuestions")
        ]
        var values: [String: String] = [:]
        for (key, _) in fields {
            if let value = extractJSONStringField(named: key, from: text) { values[key] = value }
            else {
                let array = extractJSONStringArrayField(named: key, from: text)
                if !array.isEmpty { values[key] = array.joined(separator: "\n") }
            }
        }
        guard let conclusion = values["finalConclusion"], !isMetaReasoning(conclusion) else { return nil }
        func lines(_ key: String) -> [String] {
            (values[key] ?? "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return StructuredResult(
            finalConclusion: conclusion,
            consensus: lines("consensus"),
            keyDisagreements: lines("keyDisagreements"),
            reasoningBasis: lines("reasoningBasis"),
            risksAndOpenQuestions: lines("risksAndOpenQuestions"),
            confidence: nil, rawText: text, parseStrategy: .repairedJSON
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

    /// 结论括号 / 引号不成对，或末尾无终止标点，视为被 maxTokens 截断的不可信残片。
    nonisolated private static func isTruncatedConclusion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let pairs: [(Character, Character)] = [("（", "）"), ("(", ")"), ("“", "”"), ("\"", "\"")]
        for (open, close) in pairs {
            let opens = trimmed.filter { $0 == open }.count
            let closes = trimmed.filter { $0 == close }.count
            if opens != closes || (open == close && opens % 2 != 0) { return true }
        }
        let terminators: Set<Character> = ["。", "！", "？", "；", ".", "!", "?", "」", "）", "】", "”", "\"", "…"]
        guard let last = trimmed.last else { return true }
        return !terminators.contains(last)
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
            let isMarkdownHeading = trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) != nil
            // 兼容「1. 最终结论：」「**最终结论**：」「一、主要共识」「## 关键分歧」等常见排版
            let cleanedHeading = trimmed
                .replacingOccurrences(
                    of: #"^\s*(?:#+|\*\*|\d+[.、)]|[一二三四五][、.])\s*"#,
                    with: "", options: .regularExpression
                )
                .replacingOccurrences(of: #"\*\*$"#, with: "")
            var matched = false
            if isMarkdownHeading || cleanedHeading != trimmed {
                for (heading, key) in mapping where cleanedHeading.hasPrefix(heading) {
                    let remainder = String(cleanedHeading.dropFirst(heading.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "：: **"))
                    // 正文中的加粗标签（如「**推理依据：** 已跑通的路径……」）不得当作标题重置分桶
                    if !isMarkdownHeading && !remainder.isEmpty { break }
                    current = key
                    buckets[key] = buckets[key] ?? []
                    if !remainder.isEmpty { buckets[key]?.append(remainder) }
                    matched = true
                    break
                }
            }
            if matched { continue }
            // 未映射的 ##/### 标题必须重置 current = nil，防止后续正文外溢到上一节
            if isMarkdownHeading { current = nil; continue }
            guard let current, !trimmed.isEmpty else { continue }
            guard !isMetaLinePrefix(trimmed), !isEnglishOnlyReasoningLine(trimmed) else { continue }
            // 先剥英文脚手架前缀 / 裁行尾英文自语，再按统一元标记复检；
            // L53/L54 一类含中文引号复述的英文指令复述整行丢弃，L29/L32/L33 保留中文实质。
            let cleaned = stripEnglishScaffold(trimmed)
            guard !cleaned.isEmpty, !isMetaLine(cleaned), !isMetaLinePrefix(cleaned),
                  !isEnglishOnlyReasoningLine(cleaned) else { continue }
            let bulletless = cleaned.replacingOccurrences(
                of: #"^\s*[-*•]\s*"#, with: "", options: .regularExpression
            )
            buckets[current]?.append(bulletless)
        }
        let conclusion = (buckets["finalConclusion"] ?? []).joined(separator: "\n")
        guard !conclusion.isEmpty || buckets.values.contains(where: { !$0.isEmpty }) else { return nil }
        guard !isTruncatedConclusion(conclusion) else { return nil }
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
