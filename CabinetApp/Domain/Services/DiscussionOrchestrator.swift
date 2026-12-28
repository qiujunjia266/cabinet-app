import Foundation

/// 面向用户五栏的确定性口语化清洗：只处理展示文本，绝不改 rawText / parseStrategy / confidence，
/// 保证 __cabinetLocalSummary 哨兵、__summaryDiagnostics 与 StructuredResultParser.parse 保持可用。
/// 分层纪律：仅用于五栏与分歧详情，追溯区（质疑闭环账本、全部发言、关联发言）永不调用。
enum PlainLanguageNormalizer {
    /// 顺序敏感：先剥复合短ID与姓名直连，再剥标签/统计/轮次
    private static let internalMarkerPatterns: [String] = [
        "\\[(?:T[0-9A-Fa-f]{6}\\s*/\\s*)*T?[0-9A-Fa-f]{6}\\]",
        "(?<=\\p{Han})T[0-9A-Fa-f]{5,6}\\b",
        "\\[多成员R\\d+收敛\\]",
        "（已闭环\\s*\\d+\\s*条?\\s*/\\s*未闭环\\s*\\d+\\s*条?\\s*）",
        "（已闭环）",
        "（未闭环）",
        "已闭环\\s*\\d+\\s*条\\s*、\\s*未闭环\\s*\\d+\\s*条",
        "已交叉质询\\s*\\d+\\s*/\\s*\\d+\\s*项分歧",
        "【已交叉质询】",
        "【未闭环质疑[^】]*】",
        "结论修正\\[",
        "强制补位",
        "R\\d+(?:\\s*[–\\-~至]\\s*R?\\d+)?"
    ]

    /// 等价白话词典（长词优先），全部替换保留原数字 token
    private static let glossary: [(String, String)] = [
        ("陌生人持续付费的有陌生人愿意持续付钱", "有陌生人愿意持续付钱"),
        ("BEC认知租垄断态", "形成别人很难抢走的稳定客户与长期优势"),
        ("BEC垄断态", "形成别人很难抢走的稳定客户与长期优势"),
        ("BEC/垄断态", "形成别人很难抢走的稳定客户与长期优势"),
        ("双层框架", "先做到陌生人愿意持续付钱，再追求长期优势"),
        ("代表性判断，非共识", "只有一位成员这么判断，尚未形成共识"),
        ("代表性判断（非共识）", "只有一位成员这么判断，尚未形成共识"),
        ("24月三指标尺", "24 个月后再看复购、获客成本、提价三项指标"),
        ("24 月三指标尺", "24 个月后再看复购、获客成本、提价三项指标"),
        ("斜率尺三信号", "早期看三个向好信号"),
        ("杠铃配置", "一半做稳当的小生意、一半做低成本高回报的尝试"),
        ("判定公式/三问检验/10个目标陌生人检验", "几条自检方法"),
        ("10个目标陌生人对号入座检验", "找 10 个目标陌生人试"),
        ("10个目标陌生人检验", "找 10 个目标陌生人试"),
        ("CAC下降", "获客成本随时间下降"),
        ("PMF", "有陌生人愿意持续付钱"),
        ("生存闭环", "有陌生人愿意持续付钱"),
        ("垄断态", "形成别人很难抢走的稳定客户与长期优势"),
        ("BEC", "形成别人很难抢走的稳定客户与长期优势"),
        ("认知租", "靠长期积累的判断力与信任形成的优势"),
        ("三指标尺", "过一两年后再看复购、获客成本和提价"),
        ("斜率尺", "早期向好信号"),
        ("杠铃", "一半稳当、一半低成本高回报的尝试"),
        ("all-in", "全力投入"),
        ("All-in", "全力投入"),
        ("ALL-IN", "全力投入"),
        ("多成员", "多位成员"),
        ("判定公式", "自检写法"),
        ("三问检验", "三问自检"),
        ("结论修正", "据此调整判断"),
        ("CAC", "获客成本")
    ]

    private static let ledgerPrefixes = [
        "维持：", "维持:", "新增：", "新增:", "无翻转：", "无翻转:",
        "相对上一版：", "相对上一版:", "本轮新增"
    ]

    nonisolated static func normalize(_ result: StructuredResult, memberNames: [String]) -> StructuredResult {
        // 1) 保守层：逐条剥内部标记，绝不丢语义
        let conservative = StructuredResult(
            finalConclusion: stripInternalMarkers(result.finalConclusion),
            consensus: result.consensus.map { stripInternalMarkers($0) },
            keyDisagreements: result.keyDisagreements.map { stripInternalMarkers($0) },
            reasoningBasis: result.reasoningBasis.map { stripInternalMarkers($0) },
            risksAndOpenQuestions: result.risksAndOpenQuestions.map { stripInternalMarkers($0) },
            confidence: result.confidence,
            rawText: result.rawText,
            parseStrategy: result.parseStrategy
        )

        // 2) 积极层：剥版本流水账 + 白话词典 + 三段式重组；超长判据子句迁入推理依据，不静默丢弃
        var cleaned = conservative
        cleaned.finalConclusion = applyGlossary(stripVersionLedger(conservative.finalConclusion))
        cleaned.consensus = conservative.consensus.map { applyGlossary(stripVersionLedger($0)) }
        cleaned.keyDisagreements = conservative.keyDisagreements.map { applyGlossary(stripVersionLedger($0)) }
        cleaned.reasoningBasis = conservative.reasoningBasis.map { applyGlossary(stripVersionLedger($0)) }
        cleaned.risksAndOpenQuestions = conservative.risksAndOpenQuestions.map { applyGlossary(stripVersionLedger($0)) }
        for clause in criterionClauses(from: cleaned.finalConclusion) {
            guard !cleaned.reasoningBasis.contains(where: { $0.contains(clause) }) else { continue }
            cleaned.reasoningBasis.append(clause.hasSuffix("。") ? clause : clause + "。")
        }
        cleaned.finalConclusion = recomposeIfNeeded(
            cleaned.finalConclusion,
            consensus: cleaned.consensus,
            basis: cleaned.reasoningBasis,
            risks: cleaned.risksAndOpenQuestions
        )
        cleaned.finalConclusion = annotateVerticalContentIfNeeded(cleaned.finalConclusion)

        // 3) 语义不变量：任一不满足则宁可保留少量术语，也不丢真实分歧/证据
        guard preservesSemantics(conservative, cleaned, memberNames: memberNames),
              StructuredResultParser.isCredibleSummary(cleaned) else {
            return conservative
        }
        return cleaned
    }

    /// 仅剥内部标记（分歧详情 UI 复用，不改写术语与判据）
    nonisolated static func stripInternalMarkers(_ text: String) -> String {
        var output = text
        for pattern in internalMarkerPatterns {
            output = replace(pattern, in: output, with: "")
        }
        return output.replacingOccurrences(of: "（已闭环/未闭环）", with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .replacingOccurrences(of: "。。", with: "。")
            .replacingOccurrences(of: "（）", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 等价白话替换：保留全部数字 token，保留「垂直内容」「微型SaaS」等语义白名单原词
    nonisolated static func applyGlossary(_ text: String) -> String {
        var output = text
        for (term, plain) in glossary {
            output = output.replacingOccurrences(of: term, with: plain)
        }
        return output
    }

    /// 只剥版本日志连接词与纯流水账分句，保留实质判断与数字门槛
    nonisolated static func stripVersionLedger(_ text: String) -> String {
        var output = text
        // 逐分句剥开头日志连接词（数组逐条文本同样受用）
        for delimiter in ["\n", "。", "；", ";"] {
            output = output.components(separatedBy: delimiter).map { segment in
                var part = segment
                for prefix in ledgerPrefixes where part.hasPrefix(prefix) {
                    part = String(part.dropFirst(prefix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return part
            }.joined(separator: delimiter)
        }
        // 纯版本账子句（无数字与判据）整句删除，避免「无翻转」「细则均不变」进入用户区
        output = output.components(separatedBy: CharacterSet(charactersIn: "。；;"))
            .filter { segment in
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return false }
                let pureLedger = ["无翻转", "细则均不变", "结论不翻转", "结论均不变",
                                  "判据与方向判断均未改动", "无新增未闭环分歧"]
                guard pureLedger.contains(where: { trimmed.contains($0) }) else { return true }
                // 含数字、实质门槛或检验方法时保留
                return trimmed.range(of: "[0-9]|¥|≥|检验|公式|画像|门槛|复购|留存",
                                     options: .regularExpression) != nil
            }
            .joined(separator: "。")
        output = replace("[；;]\\s*(?:无翻转|细则均不变|结论不翻转)[^。；;]*", in: output, with: "")
        output = replace("本轮[^。；;]*全部收敛[^。；;]*", in: output, with: "")
        output = replace("[、，,]\\s*[^、，,。；;]*细则均不变", in: output, with: "")
        output = output.replacingOccurrences(of: "（全体成员明示结论不翻转）", with: "")
            .replacingOccurrences(of: "维持单方判断", with: "单方判断")
            .replacingOccurrences(of: "维持——", with: "——")
            .replacingOccurrences(of: "维持—", with: "—")
        output = output.replacingOccurrences(of: "。。", with: "。")
            .replacingOccurrences(of: "；。", with: "。")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ；;:："))
        return output
    }

    /// 把超长/判据型子句去重迁入推理依据后，按三要素重组为 2~4 个空行分隔的自然段
    nonisolated static func recomposeIfNeeded(
        _ text: String,
        consensus: [String],
        basis: [String],
        risks: [String]
    ) -> String {
        let clauses = text.components(separatedBy: CharacterSet(charactersIn: "。；;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let paragraphs = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if cjkCount(text) <= 350,
           (2...6).contains(paragraphs.count),
           paragraphs.allSatisfy({ cjkCount($0) <= 120 }),
           !startsWithVersionLedger(text) {
            return text
        }
        guard !clauses.isEmpty else { return text }

        let answer = "直接回答：" + stripLeadingLedger(clauses[0])
        let strongActionTokens = ["第一步", "先做", "0-3月", "0-3 月", "3-6月", "3-6 月", "30天", "30 天",
                                  "单平台打透", "最容易验证"]
        let weakActionTokens = ["10 个", "10个", "收钱", "付费"]
        let framingMarkers = ["维持", "顶线", "底线", "=跑通", "独立收敛", "人群垂直而非话题垂直",
                              "先做到陌生人愿意持续付钱，再追求长期优势"]
        func findAction(in pool: [String], tokens: [String]) -> String? {
            for raw in pool {
                for piece in raw.components(separatedBy: CharacterSet(charactersIn: "。；;")) {
                    let candidate = stripLeadingLedger(piece.trimmingCharacters(in: .whitespacesAndNewlines))
                    guard candidate.count >= 8,
                          !containsThresholdEnumeration(candidate),
                          !framingMarkers.contains(where: { candidate.contains($0) }),
                          tokens.contains(where: { candidate.contains($0) }) else { continue }
                    return fitParagraph(candidate)
                }
            }
            return nil
        }
        let actionPool = consensus + Array(clauses.dropFirst()) + basis
        let action = findAction(in: actionPool, tokens: strongActionTokens)
            ?? findAction(in: actionPool, tokens: weakActionTokens)
        var parts: [String] = [fitParagraph(answer)]
        if let action { parts.append("现在可以先这样做：" + action) }
        if let open = qualitativeOpenQuestion(from: risks) { parts.append(open) }
        return parts.joined(separator: "\n\n")
    }

    /// 只抽「无数字、无阈值枚举」的定性句；数值枚举留在 risksAndOpenQuestions
    nonisolated static func qualitativeOpenQuestion(from risks: [String]) -> String? {
        let keywords = ["未统一", "冲突", "不确定", "尚未", "未实证", "风险", "缺实证", "待验证"]
        for raw in risks {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
            let head = line.components(separatedBy: "：").first ?? line
            let lastClause = line.components(separatedBy: "；").last ?? line
            let tail = lastClause.components(separatedBy: "，").last ?? ""
            var parts = [head]
            if !tail.isEmpty, tail.range(of: #"\d"#, options: .regularExpression) == nil {
                parts.append(tail.trimmingCharacters(in: CharacterSet(charactersIn: "。；")))
            }
            let sentence = (parts.joined(separator: "，") + "。")
                .replacingOccurrences(of: "。。", with: "。")
            guard sentence.range(of: #"\d|≥|¥|＜|<|>"#, options: .regularExpression) == nil,
                  sentence.range(of: #"BEC|PMF|CAC|all-in|杠铃|斜率尺|三指标尺|认知租|垄断态|生存闭环|双层框架"#, options: [.regularExpression, .caseInsensitive]) == nil,
                  keywords.contains(where: { sentence.contains($0) }),
                  cjkCount(sentence) <= 100 else { continue }
            return "还不确定的是：" + sentence
        }
        return nil
    }

    /// 语义不变量：成员归属、语义数字集合不缩小、分歧条数与风险栏不丢失
    nonisolated private static func preservesSemantics(
        _ before: StructuredResult,
        _ after: StructuredResult,
        memberNames: [String]
    ) -> Bool {
        let beforeText = joinedFields(before)
        let afterText = joinedFields(after)
        for name in memberNames where beforeText.contains(name) {
            guard afterText.contains(name) else { return false }
        }
        guard numberTokens(afterText).isSuperset(of: numberTokens(beforeText)) else { return false }
        guard after.keyDisagreements.count >= before.keyDisagreements.count - 1 else { return false }
        return !after.risksAndOpenQuestions.isEmpty
    }

    nonisolated private static func joinedFields(_ result: StructuredResult) -> String {
        ([result.finalConclusion] + result.consensus + result.keyDisagreements
            + result.reasoningBasis + result.risksAndOpenQuestions).joined(separator: "\n")
    }

    nonisolated private static func numberTokens(_ text: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: "[0-9]+(?:\\.[0-9]+)?") else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return Set(regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        })
    }

    nonisolated private static func criterionClauses(from text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "。；;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { clause in
                guard clause.count >= 8 else { return false }
                return clause.range(of: #"[0-9]|¥|≥|检验|判据|公式|画像|门槛|复购|留存"#,
                                    options: .regularExpression) != nil
            }
    }

    nonisolated private static func containsThresholdEnumeration(_ text: String) -> Bool {
        let patterns = ["≥1000", "≥3个", "¥299-999", "≥99元/月", "≥80%", "10个目标陌生人"]
        return patterns.filter { text.contains($0) }.count >= 2
    }

    nonisolated private static func startsWithVersionLedger(_ text: String) -> Bool {
        ledgerPrefixes.contains { text.hasPrefix($0) }
            || text.contains("无翻转：") || text.contains("细则均不变")
    }

    nonisolated private static func stripLeadingLedger(_ text: String) -> String {
        var output = text
        for prefix in ledgerPrefixes where output.hasPrefix(prefix) {
            output = String(output.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return output
    }

    nonisolated private static func fitParagraph(_ text: String) -> String {
        guard cjkCount(text) > 120 else { return text }
        var result = ""
        for piece in text.components(separatedBy: "，") {
            let candidate = result.isEmpty ? piece : result + "，" + piece
            if cjkCount(candidate) > 120 { break }
            result = candidate
        }
        return result.isEmpty ? String(text.prefix(100)) : result
    }

    nonisolated private static func annotateVerticalContentIfNeeded(_ text: String) -> String {
        guard text.contains("垂直内容"), !text.contains("垂直内容（") else { return text }
        guard let range = text.range(of: "垂直内容") else { return text }
        return text.replacingCharacters(in: range, with: "垂直内容（只讲给某一类具体人群听的内容）")
    }

    nonisolated private static func cjkCount(_ text: String) -> Int {
        text.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
    }

    nonisolated private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

actor DiscussionOrchestrator {
    private let factory: LLMClientFactory
    private let vault: SecretVaultProviding
    private var announcedVaultLock = false
    private let writer: any DiscussionWriting
    private let scheduler: RequestScheduler
    private let providerRepository: any ProviderRepository
    private let sessionRepository: any SessionRepository
    private var control: [UUID: ControlState] = [:]

    init(
        factory: LLMClientFactory,
        vault: SecretVaultProviding,
        writer: any DiscussionWriting,
        scheduler: RequestScheduler,
        providerRepository: any ProviderRepository,
        sessionRepository: any SessionRepository
    ) {
        self.factory = factory
        self.vault = vault
        self.writer = writer
        self.scheduler = scheduler
        self.providerRepository = providerRepository
        self.sessionRepository = sessionRepository
    }

    // MARK: - Public Control

    func run(
        sessionID: UUID,
        question: String,
        members: [Member],
        host: Member,
        config: DiscussionConfig
    ) -> AsyncThrowingStream<DiscussionEvent, Error> {
        // 重入保护：已有在途讨论时绝不覆盖 control，避免事件流与驱动任务互相踩踏
        if control[sessionID] != nil {
            let busyBox = StreamBox()
            let busyStream = AsyncThrowingStream<DiscussionEvent, Error> { continuation in
                busyBox.attach(continuation)
            }
            busyBox.yield(.terminated(reason: "当前讨论仍在进行，请等待本轮结束后再发起新讨论"))
            busyBox.finish()
            return busyStream
        }
        let box = StreamBox()
        control[sessionID] = ControlState(box: box)
        let stream = AsyncThrowingStream<DiscussionEvent, Error> { continuation in
            box.attach(continuation)
        }
        let driver = Task { [self] in
            defer {
                if control[sessionID]?.box === box {
                    control.removeValue(forKey: sessionID)
                }
            }
            do {
                try await execute(
                    sessionID: sessionID,
                    question: question,
                    members: members,
                    host: host,
                    config: config,
                    box: box
                )
                box.finish()
            } catch is CancellationError {
                await finalizeTerminated(sessionID: sessionID)
                box.yield(.terminated(reason: "讨论已终止，已完成发言已保存"))
                box.finish()
            } catch {
                await finalizeFailed(sessionID: sessionID)
                box.yield(.terminated(reason: error.localizedDescription))
                box.finish(throwing: error)
            }
        }
        if control[sessionID]?.box === box {
            control[sessionID]?.driverTask = driver
        }
        return stream
    }

    /// 围绕同一会话继续讨论：可自由追问，也可点名任意一名或多名角色发起二次辩论 / 补充质询。
    /// 复用全部历史发言、分歧与用量，追加新一轮发言并重新生成严格 5 项结论。
    func continueSession(
        sessionID: UUID,
        baseQuestion: String,
        members: [Member],
        host: Member,
        config: DiscussionConfig,
        request: FollowUpRequest,
        snapshot: SessionSnapshot
    ) -> AsyncThrowingStream<DiscussionEvent, Error> {
        // 已有在途讨论时拒绝并发覆盖，避免控制状态与事件流错乱
        if control[sessionID] != nil {
            let busyBox = StreamBox()
            let busyStream = AsyncThrowingStream<DiscussionEvent, Error> { continuation in
                busyBox.attach(continuation)
            }
            busyBox.yield(.terminated(reason: "当前讨论仍在进行，请等待本轮结束后再发起追问"))
            busyBox.finish()
            return busyStream
        }
        let box = StreamBox()
        control[sessionID] = ControlState(box: box)
        let stream = AsyncThrowingStream<DiscussionEvent, Error> { continuation in
            box.attach(continuation)
        }
        let driver = Task { [self] in
            defer {
                if control[sessionID]?.box === box {
                    control.removeValue(forKey: sessionID)
                }
            }
            do {
                try await executeContinuation(
                    sessionID: sessionID,
                    baseQuestion: baseQuestion,
                    members: members,
                    host: host,
                    config: config,
                    request: request,
                    snapshot: snapshot,
                    box: box
                )
                box.finish()
            } catch is CancellationError {
                await finalizeTerminated(sessionID: sessionID)
                box.yield(.terminated(reason: "追问讨论已终止，历史发言与结论保留"))
                box.finish()
            } catch {
                await finalizeFailed(sessionID: sessionID)
                box.yield(.terminated(reason: error.localizedDescription))
                box.finish(throwing: error)
            }
        }
        if control[sessionID]?.box === box {
            control[sessionID]?.driverTask = driver
        }
        return stream
    }

    func pause(sessionID: UUID) {
        guard var state = control[sessionID] else { return }
        state.isPaused = true
        control[sessionID] = state
        state.box.yield(.paused)
    }

    func resume(sessionID: UUID) {
        guard var state = control[sessionID] else { return }
        state.isPaused = false
        let waiters = state.pausedWaiters
        state.pausedWaiters.removeAll()
        control[sessionID] = state
        for waiter in waiters { waiter.resume() }
        state.box.yield(.resumed)
    }

    func terminate(sessionID: UUID) {
        guard var state = control[sessionID] else { return }
        state.isTerminated = true
        let waiters = state.pausedWaiters
        state.pausedWaiters.removeAll()
        control[sessionID] = state
        for waiter in waiters { waiter.resume() }
        state.driverTask?.cancel()
    }

    // MARK: - Orchestration

    private func execute(
        sessionID: UUID,
        question: String,
        members: [Member],
        host: Member,
        config: DiscussionConfig,
        box: StreamBox
    ) async throws {
        let providers = (try? await providerRepository.fetchAll()) ?? []
        guard let defaultProvider = providers.first else {
            throw NetworkError.allMembersFailed(count: 0)
        }
        let enabled = members.filter { $0.isEnabled || $0.id == host.id }
        // 预检 API Key：仅真正「未配置」的成员排除；锁屏暂不可读的成员保留，待解锁后正常发言
        let excluded = enabled.filter { member in
            guard let provider = Self.resolveProvider(for: member, providers: providers) else { return true }
            return vault.availability(for: provider.keychainAccount) == .missing
        }
        if !excluded.isEmpty {
            box.yield(.hostDirective("以下成员因绑定服务未配置 API Key 已自动排除，避免无效发言与质疑阻断：\(excluded.map { $0.name }.joined(separator: "、"))。"))
        }
        let participants = enabled.filter { !excluded.contains($0) }
        guard participants.count >= 2 else {
            throw NetworkError.allMembersFailed(count: participants.count)
        }
        _ = defaultProvider

        // 崩溃/中断后重开同一会话时，严禁从 OrchestrationState() 重跑初轮：
        // 重跑会把第二轮 16 条 R0 追加进同一会话，导致 4 组重复初轮、结论统计与实际发言脱节、
        // 质疑账本与结论不一致。改为从持久化快照恢复状态并接续未完成轮次。
        if let existing = try? await sessionRepository.fetch(id: sessionID), !existing.turns.isEmpty {
            try await resumeInterruptedSession(
                sessionID: sessionID,
                question: question,
                participants: participants,
                providers: providers,
                host: host,
                config: config,
                snapshot: existing,
                box: box
            )
            return
        }

        var state = OrchestrationState()

        // MARK: 阶段 A：初轮独立分析
        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.initial))
        try? await writer.updatePhase(.initial, for: sessionID)

        let initialOutcomes = await withTaskGroup(of: TurnOutcome.self) { group in
            for member in participants {
                group.addTask { [self] in
                    let provider = Self.resolveProvider(for: member, providers: providers)
                    return await self.performTurn(
                        sessionID: sessionID,
                        member: member,
                        provider: provider,
                        question: question,
                        systemPrompt: MemberPromptBuilder.initialAnalysisPrompt(for: member),
                        userPrompt: question,
                        phase: .initial,
                        roundIndex: 0,
                        kind: .analysis,
                        targetMemberID: nil,
                        citedTurnIDs: [],
                        config: config,
                        box: box
                    )
                }
            }
            var results: [TurnOutcome] = []
            for await outcome in group { results.append(outcome) }
            return results
        }
        for outcome in initialOutcomes where outcome.turn.status != .skipped {
            state.turns.append(outcome.turn)
            accumulate(usage: &state.usage, turn: outcome.turn)
            if outcome.turn.status == .failed { state.failedMemberIDs.insert(outcome.turn.memberID) }
        }
        try? await writer.updateUsage(state.usage, for: sessionID)

        let initialSuccess = state.turns.filter { $0.status == .succeeded }.count
        guard initialSuccess > 0 else {
            try? await writer.finalizeSession(sessionID, result: nil, status: .failed, usage: state.usage)
            throw NetworkError.allMembersFailed(count: participants.count)
        }

        try await runInquiryAndSummary(
            sessionID: sessionID,
            question: question,
            participants: participants,
            providers: providers,
            host: host,
            config: config,
            state: state,
            startRound: 1,
            box: box
        )
    }

    /// 从持久化快照恢复被中断的讨论：补齐缺失的初轮发言，接续尚未完成的质询轮，再统一汇总。
    private func resumeInterruptedSession(
        sessionID: UUID,
        question: String,
        participants: [Member],
        providers: [ProviderConfig],
        host: Member,
        config: DiscussionConfig,
        snapshot: SessionSnapshot,
        box: StreamBox
    ) async throws {
        var state = Self.rebuildState(from: snapshot, participants: participants)
        box.yield(.hostDirective("检测到上次讨论中断，已从已保存的 \(state.turns.count) 条发言恢复，不重复发起初轮。"))

        let succeededInitialIDs = Set(snapshot.turns.filter {
            $0.roundIndex == 0 && $0.status == .succeeded
        }.map { $0.memberID })
        let missingInitial = participants.filter {
            !succeededInitialIDs.contains($0.id) && !state.failedMemberIDs.contains($0.id)
        }
        if !missingInitial.isEmpty {
            try await waitIfPaused(sessionID: sessionID)
            box.yield(.phaseChanged(.initial))
            try? await writer.updatePhase(.initial, for: sessionID)
            let outcomes = await withTaskGroup(of: TurnOutcome.self) { group in
                for member in missingInitial {
                    group.addTask { [self] in
                        let provider = Self.resolveProvider(for: member, providers: providers)
                        return await self.performTurn(
                            sessionID: sessionID,
                            member: member,
                            provider: provider,
                            question: question,
                            systemPrompt: MemberPromptBuilder.initialAnalysisPrompt(for: member),
                            userPrompt: question,
                            phase: .initial,
                            roundIndex: 0,
                            kind: .analysis,
                            targetMemberID: nil,
                            citedTurnIDs: [],
                            config: config,
                            box: box
                        )
                    }
                }
                var results: [TurnOutcome] = []
                for await outcome in group { results.append(outcome) }
                return results
            }
            for outcome in outcomes where outcome.turn.status != .skipped {
                state.turns.append(outcome.turn)
                accumulate(usage: &state.usage, turn: outcome.turn)
                if outcome.turn.status == .failed { state.failedMemberIDs.insert(outcome.turn.memberID) }
            }
            try? await writer.updateUsage(state.usage, for: sessionID)
        }

        guard state.turns.contains(where: { $0.status == .succeeded }) else {
            try? await writer.finalizeSession(sessionID, result: nil, status: .failed, usage: state.usage)
            throw NetworkError.allMembersFailed(count: participants.count)
        }
        let maxRound = state.turns.map { $0.roundIndex }.max() ?? 0
        let startRound = max(1, maxRound + 1)
        try await runInquiryAndSummary(
            sessionID: sessionID,
            question: question,
            participants: participants,
            providers: providers,
            host: host,
            config: config,
            state: state,
            startRound: startRound,
            box: box
        )
    }

    /// 阶段 B / B2 / B3 / C：新发起与中断恢复共用，保证汇总口径与持久化发言始终一致。
    private func runInquiryAndSummary(
        sessionID: UUID,
        question: String,
        participants: [Member],
        providers: [ProviderConfig],
        host: Member,
        config: DiscussionConfig,
        state initialState: OrchestrationState,
        startRound: Int,
        box: StreamBox
    ) async throws {
        var state = initialState
        let memberNames = Self.memberNameMap(for: participants)

        // MARK: 阶段 B：多轮质询（含未闭环质疑强制补位）
        if config.rounds > 0 && startRound <= config.rounds {
            for round in startRound...config.rounds {
                let result = try await runInquiryRound(
                    sessionID: sessionID,
                    round: round,
                    isClosingRound: false,
                    question: question,
                    participants: participants,
                    providers: providers,
                    host: host,
                    config: config,
                    forcedCandidates: state.pendingChallenges.filter {
                        Self.challengePriority($0, disagreements: state.disagreements) >= 2
                    },
                    state: state,
                    box: box
                )
                state = result.state
                if !result.shouldContinue { break }
            }
        }

        // MARK: 阶段 B2：未闭环高/中优先级质疑的收尾回应轮（最多 1 轮）
        let closingCandidates = state.pendingChallenges.filter { challenge in
            Self.challengePriority(challenge, disagreements: state.disagreements) >= 2
                && challenge.forcedAttempts < 2
                && challenge.blockedReason == nil
                && !challenge.requiredResponders.isSubset(of: state.failedMemberIDs)
                && !challenge.requiredResponders.isEmpty
                && memberNames[challenge.challengerID] != nil
        }
        if !closingCandidates.isEmpty {
            box.yield(.hostDirective("仍有 \(closingCandidates.count) 条质疑未闭环，追加收尾回应轮要求被质疑者正面作答。"))
            let result = try await runInquiryRound(
                sessionID: sessionID,
                round: (state.turns.map { $0.roundIndex }.max() ?? max(startRound, config.rounds)) + 1,
                isClosingRound: true,
                question: question,
                participants: participants,
                providers: providers,
                host: host,
                config: config,
                forcedCandidates: closingCandidates,
                state: state,
                box: box
            )
            state = result.state
        }

        // MARK: 阶段 B3：分歧交叉质询硬保证
        // 只要存在「已记录但尚未被真实质询/回应交叉核对」的分歧，就补位一轮，杜绝「有分歧、无辩论」。
        for _ in 0..<2 {
            let undebated = state.disagreements.filter { !state.debatedDisagreementIDs.contains($0.id) }
            if undebated.isEmpty { break }
            box.yield(.hostDirective("仍有 \(undebated.count) 项分歧未完成交叉质询，追加一轮质询与正面回应。"))
            let result = try await runInquiryRound(
                sessionID: sessionID,
                round: (state.turns.map { $0.roundIndex }.max() ?? config.rounds) + 1,
                isClosingRound: false,
                question: question,
                participants: participants,
                providers: providers,
                host: host,
                config: config,
                forcedCandidates: state.pendingChallenges.filter {
                    Self.challengePriority($0, disagreements: state.disagreements) >= 2
                        && $0.forcedAttempts < 2
                },
                state: state,
                box: box
            )
            state = result.state
        }

        // MARK: 阶段 B4：瞬时失败补偿（超时/网络/限流/5xx 原地重试，最多 3 条）
        state = await retryTransientFailures(
            sessionID: sessionID,
            question: question,
            participants: participants,
            providers: providers,
            config: config,
            state: state,
            memberNames: memberNames,
            box: box
        )

        // MARK: 阶段 B5：末轮质疑收尾——最后几轮新发起的质疑也必须获得正面回应轮
        state = await runClosureRounds(
            sessionID: sessionID,
            baseQuestion: question,
            host: host,
            participants: participants,
            providers: providers,
            config: config,
            state: state,
            startRound: (state.turns.map { $0.roundIndex }.max() ?? max(startRound, config.rounds)) + 1,
            memberNames: memberNames,
            maxRounds: 2,
            forcedAttemptsLimit: 3,
            capOverride: min(participants.count, 8),
            scopeShortIDs: nil,
            scopeTargetIDs: nil,
            announcePrefix: "末轮质疑收尾",
            phase: .inquiry,
            box: box
        )

        // MARK: 阶段 C：结构化汇总（多轮降级 + 本地确定性兜底）
        _ = try await generateAndPersistSummary(
            sessionID: sessionID,
            question: question,
            state: state,
            participants: participants,
            host: host,
            providers: providers,
            config: config,
            priorResult: nil,
            updateSinceRound: 0,
            box: box
        )
        if let snapshot = try? await sessionRepository.fetch(id: sessionID) {
            box.yield(.finished(snapshot))
        } else {
            box.yield(.phaseChanged(.done))
        }
    }

    /// 从持久化快照重建完整编排状态（与 executeContinuation 保持一致）
    nonisolated private static func rebuildState(
        from snapshot: SessionSnapshot,
        participants: [Member]
    ) -> OrchestrationState {
        var state = OrchestrationState()
        state.turns = snapshot.turns
        state.disagreements = snapshot.disagreements
        state.seenDisagreementKeys = Set(snapshot.disagreements.map { "\($0.title)|\($0.detail)" })
        state.debatedDisagreementIDs = debatedDisagreementIDs(
            disagreements: state.disagreements,
            turns: snapshot.turns
        )
        state.usage = snapshot.usage
        let memberNames = memberNameMap(for: participants)
        let rebuilt = rebuildPendingChallenges(from: snapshot.turns, nameByID: memberNames)
        state.pendingChallenges = rebuilt.pending
        state.resolvedChallenges = rebuilt.resolved
        state.speechActs = rebuilt.speechActs
        for turn in snapshot.turns where turn.status == .succeeded {
            state.summonCount[turn.memberID, default: 0] += 1
            state.lastRole[turn.memberID] = turn.kind == .challenge ? .challenge : .response
        }
        // 只按「该成员最新一条发言」判断是否仍处于失败状态：
        // 曾超时但后续轮次已成功发言的成员，不应继续被当作阻断者。
        state.failedMemberIDs = Set(Self.latestFailedTurnByMember(in: snapshot.turns).keys)
        updateBlockedReasons(&state, turns: snapshot.turns, memberNames: memberNames)
        return state
    }

    // MARK: - Shared Summary Stage

    private func generateAndPersistSummary(
        sessionID: UUID,
        question: String,
        followUpText: String = "",
        state: OrchestrationState,
        participants: [Member],
        host: Member,
        providers: [ProviderConfig],
        config: DiscussionConfig,
        priorResult: StructuredResult?,
        updateSinceRound: Int,
        box: StreamBox
    ) async throws -> StructuredResult {
        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.summary))
        try? await writer.updatePhase(.summary, for: sessionID)

        // 追问时优先保留最近轮与上一版结论，避免 R0 长文与历史轮次挤占上下文、
        // 导致推理型模型把输出预算耗尽在思考上而返回空 content。
        let summaryBudget = min(config.transcriptCharBudget, priorResult == nil ? 8_000 : 6_000)
        let priorConclusion = Self.formatPriorConclusion(priorResult)
        let substantiveUpdates = state.turns.filter { turn in
            turn.status == .succeeded && turn.roundIndex >= updateSinceRound
                && (state.speechActs[turn.id]?.conclusionChangeDirection == .flip
                    || state.speechActs[turn.id]?.conclusionChangeDirection == .conditional)
        }.count
        let closureStats = "已闭环 \(state.resolvedChallenges.count) 条、未闭环 \(state.pendingChallenges.count) 条；"
            + "已识别分歧 \(state.disagreements.count) 项、完成交叉质询 \(state.debatedDisagreementIDs.count) 项；"
            + "自 R\(updateSinceRound) 起实质结论变化 \(substantiveUpdates) 条（仅计无条件翻转与条件性修正，不含「结论不翻转」与条件性证伪线）"
        let disagreementsText = state.disagreements.isEmpty
            ? "（本场未识别到明确分歧）"
            : state.disagreements.map { "- 【\($0.severity.rawValue)】\($0.title)：\($0.detail)" }.joined(separator: "\n")
        let unresolvedText = Self.formatUnresolvedChallenges(state.pendingChallenges)
        let unresolvedForPrompt = unresolvedText.isEmpty ? "（无未回应的质疑）" : unresolvedText
        let failedSummary = state.failedMemberIDs.isEmpty
            ? ""
            : participants.filter { state.failedMemberIDs.contains($0.id) }
                .map { "- \($0.name)" }.joined(separator: "\n")

        let hostProvider = Self.resolveProvider(for: host, providers: providers)
        // 系统提示只放 Schema 与纪律，全部业务数据只在 userPrompt 出现一次，避免追问时重复堆叠上下文。
        let baseSystemPrompt = MemberPromptBuilder.hostSummaryPrompt(
            question: "",
            failedSummary: "",
            unresolvedChallenges: "",
            priorConclusion: "",
            closureStats: ""
        )
        let compactExtra = "\n\n重要：上一次输出未能解析或不完整。请直接输出简短、完整、可解析的 JSON 对象，5 项全部给出；用大白话，不写 [T短ID]、R轮次、BEC/PMF/CAC/all-in 等内部术语，不写维持/新增/无翻转/闭环统计。"
        let sectionPrompt = """
        你是汇总人。按下面五个标题，依次写出本场讨论的结论，直接从「## 最终结论」开始：
        ## 最终结论
        ## 主要共识
        ## 关键分歧
        ## 推理依据
        ## 风险与待确认事项
        每节 1–2 条，每条一句话，只写讨论中出现的判断与依据。用普通人看得懂的大白话，不写编号、轮次、闭环统计、维持/新增/无翻转或内部术语。
        """
        let attempts: [(budget: Int, systemPrompt: String, temperature: Double, maxTokens: Int, expectsJSON: Bool)] = [
            (summaryBudget, baseSystemPrompt, 0.2, 4096, true),
            (min(summaryBudget, 3_000), baseSystemPrompt + compactExtra, 0.1, 4096, true),
            (1_200, MemberPromptBuilder.minimalHostSummarySchemaPrompt(), 0.0, 4096, true),
            (1_200, sectionPrompt, 0.0, 4096, false)
        ]

        var summaryResult: StructuredResult?
        var lastRawText = ""
        var diagnostics: [String] = []
        for (index, attempt) in attempts.enumerated() {
            let compact = attempt.temperature < 0.2
            let summaryTranscript = formatTranscript(
                turns: state.turns,
                budget: attempt.budget,
                speechActs: state.speechActs,
                followUpFocus: priorResult != nil
            )
            // 降级尝试按条目边界截断，并按优先级 + 最新轮次排序，避免把 [T短ID] 截断一半
            let unresolvedBlock = compact
                ? Self.compactUnresolvedChallenges(
                    state.pendingChallenges,
                    disagreements: state.disagreements,
                    maxChars: 1000
                )
                : unresolvedForPrompt
            let summaryUserPrompt = Self.buildSummaryUserPrompt(
                question: question,
                followUpText: followUpText,
                failedSummary: failedSummary,
                transcript: summaryTranscript,
                disagreementsText: disagreementsText,
                unresolvedText: unresolvedBlock,
                priorConclusion: priorConclusion,
                closureStats: closureStats,
                compact: compact,
                markdownSections: index == attempts.count - 1
            )
            do {
                let text = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: attempt.systemPrompt,
                    userPrompt: summaryUserPrompt,
                    temperature: attempt.temperature,
                    maxTokens: attempt.maxTokens,
                    expectsJSON: attempt.expectsJSON,
                    allowReasoningRescue: true
                )
                lastRawText = text
                var parsed = StructuredResultParser.parse(text)
                var rescueText: String?
                if !Self.isUsableSummary(parsed), Self.isReasoningDominant(text) {
                    // content 直接带英文思考前缀时，客户端看不到 reasoningFallback；
                    // 这里同样用加宽预算 + 关闭 response_format 抢救一次。
                    let boosted = min(max(attempt.maxTokens * 2, 6144), 12288)
                    if let retry = try? await callHost(
                        provider: hostProvider,
                        host: host,
                        config: config,
                        systemPrompt: attempt.systemPrompt,
                        userPrompt: summaryUserPrompt,
                        temperature: attempt.temperature,
                        maxTokens: attempt.maxTokens,
                        expectsJSON: false,
                        tokenLimit: boosted
                    ) {
                        rescueText = retry
                        let rescueParsed = StructuredResultParser.parse(retry)
                        if Self.isUsableSummary(rescueParsed) {
                            summaryResult = Self.normalizeUsableSummary(
                                rescueParsed,
                                memberNames: participants.map { $0.name }
                            )
                            break
                        }
                    }
                }
                if Self.isUsableSummary(parsed) {
                    summaryResult = Self.normalizeUsableSummary(
                        parsed,
                        memberNames: participants.map { $0.name }
                    )
                    break
                }
                let previewText = rescueText ?? text
                let preview = previewText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)
                    .replacingOccurrences(of: "\n", with: " ")
                let reasoningNote = Self.isReasoningDominant(text) ? "（仅返回推理内容，已尝试加宽预算重试）" : ""
                diagnostics.append("第\(index + 1)次：输出未满足结构化口径（\(parsed.parseStrategy.rawValue)）\(reasoningNote)"
                    + (preview.isEmpty ? "" : "，开头「\(preview)…」"))
            } catch {
                // 单次尝试的超时/限流/网络错误绝不覆盖已取得的结果，直接进入下一级降级尝试
                diagnostics.append("第\(index + 1)次：\(Self.diagnosticMessage(error))")
            }
        }

        // 降级诊断始终可见：即使第 4 次 .sectionFallback 被采信，前 3 次失败原因也不被静默丢弃
        if !diagnostics.isEmpty {
            box.yield(.hostDirective("主持人汇总诊断：\(diagnostics.joined(separator: "；"))"))
        }
        let finalResult = summaryResult ?? {
            if !diagnostics.isEmpty {
                box.yield(.hostDirective("主持人汇总未能返回可用 JSON（\(diagnostics.joined(separator: "；"))），已启用本地确定性汇总。"))
            }
            return Self.buildLocalSummary(
                question: question,
                turns: state.turns,
                disagreements: state.disagreements,
                unresolvedChallenges: state.pendingChallenges,
                resolvedChallenges: state.resolvedChallenges,
                speechActs: state.speechActs,
                failedMemberIDs: state.failedMemberIDs,
                debatedDisagreementIDs: state.debatedDisagreementIDs,
                participants: participants,
                priorResult: priorResult,
                updateSinceRound: updateSinceRound,
                diagnostics: diagnostics,
                rawText: lastRawText
            )
        }()
        box.yield(.summaryParsed(finalResult))
        try? await writer.finalizeSession(sessionID, result: finalResult, status: .completed, usage: state.usage)
        return finalResult
    }

    nonisolated private static func diagnosticMessage(_ error: Error) -> String {
        guard let networkError = error as? NetworkError else { return "请求异常" }
        switch networkError {
        case .timeout: return "请求超时"
        case .rateLimited: return "服务限流"
        case .networkUnavailable: return "网络连接不可用"
        case .serverError(let status, let message): return "HTTP \(status) \(message)"
        case .unauthorized: return "鉴权失败"
        case .decodingFailed(let detail): return "响应解析失败：\(detail)"
        default: return networkError.localizedDescription
        }
    }

    // MARK: - Inquiry Round

    private func runInquiryRound(
        sessionID: UUID,
        round: Int,
        isClosingRound: Bool,
        question: String,
        participants: [Member],
        providers: [ProviderConfig],
        host: Member,
        config: DiscussionConfig,
        forcedCandidates: [PendingChallenge],
        state: OrchestrationState,
        box: StreamBox
    ) async throws -> RoundExecutionResult {
        var state = state
        let memberNames = Self.memberNameMap(for: participants)

        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.inquiry))
        try? await writer.updatePhase(.inquiry, for: sessionID)

        let transcript = formatTranscript(turns: state.turns, budget: config.transcriptCharBudget, speechActs: state.speechActs)
        let unresolvedForHost = isClosingRound
            ? Self.formatUnresolvedChallenges(forcedCandidates)
            : Self.formatUnresolvedChallenges(state.pendingChallenges.filter {
                Self.challengePriority($0, disagreements: state.disagreements) >= 2 && $0.forcedAttempts < 2
            })
        let unresolvedSection = unresolvedForHost.isEmpty
            ? ""
            : "\n尚未回应的质疑清单（必须优先点名被质疑者正面回应，不得跳过）：\n\(unresolvedForHost)\n"
        let hostSystemPrompt = MemberPromptBuilder.hostDirectionPrompt(
            members: participants,
            unresolvedChallenges: unresolvedForHost,
            allowHostSelfSummon: config.allowHostSelfSummon
        )
        let hostUserPrompt = """
        原始问题：\(question)
        \(unresolvedSection)
        当前讨论记录（[T短ID] 成员(轮次/类型)：内容）：
        \(transcript)
        """

        let hostProvider = Self.resolveProvider(for: host, providers: providers)
        let retryPrompt = hostSystemPrompt
            + "\n\n重要：上一次输出未能解析。只输出 1 条分歧 + 2 条点名（challenge 与 response 各 1），relatedTurnIDs 写 []，positions 只写 2 名成员；"
            + "memberID / targetMemberID 一律写成员姓名；JSON 必须完整闭合，不写围栏与解释。"
        let minimalPrompt = hostSystemPrompt
            + "\n\n最后一次尝试：只输出最小 JSON：{\"disagreements\":[{\"title\":\"...\",\"detail\":\"...\",\"positions\":[{\"memberID\":\"成员姓名\",\"memberName\":\"成员姓名\",\"stance\":\"...\"},{\"memberID\":\"成员姓名\",\"memberName\":\"成员姓名\",\"stance\":\"...\"}],\"relatedTurnIDs\":[],\"severity\":\"high\"}],"
            + "\"summons\":[{\"memberID\":\"成员姓名\",\"mode\":\"challenge\",\"targetMemberID\":\"成员姓名\",\"aboutDisagreementIndex\":0,\"instruction\":\"质询前提\"},"
            + "{\"memberID\":\"成员姓名\",\"mode\":\"response\",\"targetMemberID\":\"成员姓名\",\"aboutDisagreementIndex\":0,\"instruction\":\"正面回应\"}],\"converged\":false,\"hostNote\":\"\"}"
        let attempts: [(prompt: String, temperature: Double, maxTokens: Int)] = [
            (hostSystemPrompt, 0.3, 3072),
            (retryPrompt, 0.1, 2048),
            (minimalPrompt, 0.0, 1536)
        ]
        var rawDirection: HostDirection?
        for attempt in attempts {
            do {
                let text = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: attempt.prompt,
                    userPrompt: hostUserPrompt,
                    temperature: attempt.temperature,
                    maxTokens: attempt.maxTokens,
                    expectsJSON: true
                )
                if let parsed = parseDirection(
                    text,
                    members: participants,
                    turns: state.turns,
                    host: host,
                    allowHostSelfSummon: config.allowHostSelfSummon
                ) {
                    rawDirection = parsed
                    break
                }
            } catch let error as NetworkError {
                if case .unauthorized = error, let hostProvider {
                    vault.invalidate(account: hostProvider.keychainAccount)
                }
            } catch {
                // 继续下一级重试，最终交给本地确定性兜底
            }
        }
        let fallback = rawDirection == nil
        let baseDirection = rawDirection ?? DisagreementHeuristic.fallbackDirection(
            sessionID: sessionID,
            round: round,
            turns: state.turns,
            eligibleMembers: participants,
            host: host,
            maxSummons: config.maxSummonsPerRound,
            allowHostSelfSummon: config.allowHostSelfSummon,
            existingDisagreements: state.disagreements
        )
        let validated = validateDirection(
            baseDirection,
            eligibleMembers: participants,
            host: host,
            turns: state.turns,
            round: round,
            sessionID: sessionID,
            config: config,
            summonCount: state.summonCount,
            lastRole: state.lastRole,
            failedMemberIDs: state.failedMemberIDs
        )
        let hostDirection = fallback
            ? validated
            : DisagreementHeuristic.supplementSummons(
                direction: validated,
                sessionID: sessionID,
                round: round,
                eligibleMembers: participants,
                host: host,
                maxSummons: config.maxSummonsPerRound,
                allowHostSelfSummon: config.allowHostSelfSummon
            )
        // 强制补位：按 (被质疑者, 质疑者) 配对闭环，必要时挤掉低优先级 summon
        let plan = enforceChallengeClosure(
            direction: hostDirection,
            candidates: forcedCandidates,
            disagreements: state.disagreements,
            participants: participants,
            host: host,
            config: config,
            summonCount: state.summonCount,
            lastRole: state.lastRole,
            failedMemberIDs: state.failedMemberIDs
        )
        var direction = plan.direction
        let roundDisagreements = Self.makeDisagreements(
            from: direction.disagreements,
            round: round,
            sessionID: sessionID,
            turns: state.turns,
            eligibleMembers: participants
        )

        let uniqueRoundDisagreements = roundDisagreements.filter { item in
            guard state.seenDisagreementKeys.insert("\(item.title)|\(item.detail)").inserted else { return false }
            return !DisagreementHeuristic.isDuplicate(item, among: state.disagreements)
        }
        state.disagreements.append(contentsOf: uniqueRoundDisagreements)
        // 分歧交叉质询硬保证：本轮新登记 + 历史未辩论的分歧，都必须补上成对点名
        let debatePlan = ensureDisagreementDebate(
            plan: plan,
            state: state,
            participants: participants,
            host: host,
            config: config,
            round: round,
            isClosingRound: isClosingRound
        )
        direction = debatePlan.direction
        try? await writer.replaceDisagreements(uniqueRoundDisagreements, for: sessionID, round: round)
        box.yield(.disagreementsIdentified(uniqueRoundDisagreements))
        box.yield(.hostDirective(direction.hostNote))

        if direction.converged || direction.summons.isEmpty {
            if uniqueRoundDisagreements.isEmpty {
                state.consecutiveEmptyRounds += 1
                if state.consecutiveEmptyRounds >= 2 && !isClosingRound {
                    return RoundExecutionResult(state: state, shouldContinue: false)
                }
            } else {
                state.consecutiveEmptyRounds = 0
            }
            if direction.converged && !isClosingRound {
                return RoundExecutionResult(state: state, shouldContinue: false)
            }
            return RoundExecutionResult(state: state, shouldContinue: true)
        }

        let resolvedBefore = state.resolvedChallenges.count
        let batch = await runSummonBatch(
            sessionID: sessionID,
            round: round,
            phase: .inquiry,
            question: question,
            participants: participants,
            providers: providers,
            config: config,
            state: state,
            summons: direction.summons,
            roundDisagreements: uniqueRoundDisagreements,
            closesBySummonIndex: debatePlan.closesBySummonIndex,
            box: box
        )
        state = batch.state
        let summonOutcomes = batch.outcomes
        Self.markDebatedDisagreements(&state)
        let newlyClosed = state.resolvedChallenges.count - resolvedBefore
        if newlyClosed > 0 || !state.pendingChallenges.isEmpty {
            let closedText = newlyClosed > 0 ? "本轮实际闭环 \(newlyClosed) 条质疑；" : "本轮未新增质疑闭环；"
            box.yield(.hostDirective(closedText + "累计仍有 \(state.pendingChallenges.count) 条未闭环质疑。"))
        }

        if uniqueRoundDisagreements.isEmpty {
            state.consecutiveEmptyRounds += 1
        } else {
            state.consecutiveEmptyRounds = 0
        }

        if !isClosingRound {
            let roundFailures = summonOutcomes.filter { $0.turn.status == .failed }.count
            if roundFailures > summonOutcomes.count / 2 && roundFailures >= 2 {
                box.yield(.hostDirective("本轮失败率过高，结论代表性受限，即将进入汇总。"))
                return RoundExecutionResult(state: state, shouldContinue: false)
            }
            if state.consecutiveEmptyRounds >= 2 {
                return RoundExecutionResult(state: state, shouldContinue: false)
            }
        }
        return RoundExecutionResult(state: state, shouldContinue: true)
    }

    /// 批量执行一轮点名发言，并统一维护 usage / 质疑闭环 / 失败成员状态。
    private func runSummonBatch(
        sessionID: UUID,
        round: Int,
        phase: DiscussionPhase,
        question: String,
        participants: [Member],
        providers: [ProviderConfig],
        config: DiscussionConfig,
        state: OrchestrationState,
        summons: [Summon],
        roundDisagreements: [Disagreement],
        closesBySummonIndex: [[UUID]],
        box: StreamBox
    ) async -> BatchResult {
        var state = state
        let memberNames = Self.memberNameMap(for: participants)
        let resolvedBefore = Set(state.resolvedChallenges.map { $0.turnID })
        let turnsSnapshot = state.turns
        // 子任务为 @Sendable 逃逸闭包，只能捕获不可变常量；直接捕获 var state 会在
        // cooperative 线程池上触发 Swift 运行时独占性冲突（_swift_reportExclusivityConflict）。
        let knownDisagreements = state.disagreements
        let summonOutcomes = await withTaskGroup(of: TurnOutcome.self) { group in
            for (summonIndex, summon) in summons.enumerated() {
                let closes = closesBySummonIndex.indices.contains(summonIndex)
                    ? closesBySummonIndex[summonIndex] : []
                group.addTask { [self] in
                    guard let member = participants.first(where: { $0.id == summon.memberID }) else {
                        let skipped = Turn(
                            id: UUID(),
                            sessionID: sessionID,
                            phase: phase,
                            roundIndex: round,
                            memberID: summon.memberID,
                            memberName: "未知成员",
                            kind: summon.mode == .challenge ? .challenge : .response,
                            targetMemberID: summon.targetMemberID,
                            content: "",
                            citedTurnIDs: [],
                            status: .skipped,
                            failure: nil,
                            promptTokens: nil,
                            completionTokens: nil,
                            latency: 0,
                            startedAt: Date(),
                            finishedAt: Date()
                        )
                        return TurnOutcome(turn: skipped)
                    }
                    let relatedDisagreement: Disagreement?
                    if let explicitIndex = summon.aboutDisagreementIndex,
                       roundDisagreements.indices.contains(explicitIndex) {
                        relatedDisagreement = roundDisagreements[explicitIndex]
                    } else if let title = Self.disagreementTitle(in: summon.instruction) {
                        // 强制质询补位不带 aboutDisagreementIndex，按指令中的「分歧标题」关联历史分歧，
                        // 保证 citedTurnIDs 与分歧主题释义真实进入质询/回应提示词。
                        relatedDisagreement = roundDisagreements.first { $0.title == title }
                            ?? knownDisagreements.first { $0.title == title }
                    } else {
                        relatedDisagreement = nil
                    }
                    let targetQuote = Self.targetExcerpt(for: summon.targetMemberID, in: turnsSnapshot)
                    let userPrompt = Self.buildFollowUpAwareSummonPrompt(
                        question: question,
                        disagreement: relatedDisagreement,
                        targetQuote: targetQuote,
                        instruction: summon.instruction,
                        mode: summon.mode,
                        recentTurns: turnsSnapshot
                    )
                    let provider = Self.resolveProvider(for: member, providers: providers)
                    let outcome = await self.performTurn(
                        sessionID: sessionID,
                        member: member,
                        provider: provider,
                        question: question,
                        systemPrompt: MemberPromptBuilder.summonPrompt(
                            for: member,
                            mode: summon.mode,
                            instruction: summon.instruction
                        ),
                        userPrompt: userPrompt,
                        phase: phase,
                        roundIndex: round,
                        kind: summon.mode == .challenge ? .challenge : .response,
                        targetMemberID: summon.targetMemberID,
                        citedTurnIDs: relatedDisagreement?.relatedTurnIDs ?? [],
                        config: config,
                        box: box
                    )
                    try? await self.waitIfPaused(sessionID: sessionID)
                    return TurnOutcome(
                        turn: outcome.turn,
                        closesChallengeIDs: outcome.turn.status == .succeeded ? Set(closes) : []
                    )
                }
            }
            var results: [TurnOutcome] = []
            for await outcome in group { results.append(outcome) }
            return results
        }

        for outcome in summonOutcomes where outcome.turn.status != .skipped {
            let act = SpeechActClassifier.classify(turn: outcome.turn, members: participants, allTurns: state.turns)
            state.speechActs[outcome.turn.id] = act
            state.turns.append(outcome.turn)
            accumulate(usage: &state.usage, turn: outcome.turn)
            if outcome.turn.status == .failed { state.failedMemberIDs.insert(outcome.turn.memberID) }
            if outcome.turn.status == .succeeded {
                state.summonCount[outcome.turn.memberID, default: 0] += 1
                state.lastRole[outcome.turn.memberID] = outcome.turn.kind == .challenge ? .challenge : .response
                state.failedMemberIDs.remove(outcome.turn.memberID)
                Self.reconcilePendingChallenges(
                    &state.pendingChallenges,
                    resolved: &state.resolvedChallenges,
                    with: outcome,
                    speechAct: act,
                    memberNames: memberNames,
                    memberIDs: participants.map { $0.id }
                )
            }
        }
        // 仅对「确实进入 resolvedChallenges」的强制补位质疑记录 forcedAttempts（供审计与额度控制）。
        // 发言成功但回避、未引用时不扣减额度，避免质疑被永久踢出收尾队列却仍计未闭环。
        let newlyResolvedIDs = Set(state.resolvedChallenges.map { $0.turnID }).subtracting(resolvedBefore)
        let dispatchedForcedIDs = Set(closesBySummonIndex.flatMap { $0 })
        for challengeID in dispatchedForcedIDs where newlyResolvedIDs.contains(challengeID) {
            if let index = state.resolvedChallenges.firstIndex(where: { $0.turnID == challengeID }) {
                state.resolvedChallenges[index].forcedAttempts += 1
            }
        }
        Self.markDebatedDisagreements(&state)
        try? await writer.updateUsage(state.usage, for: sessionID)
        return BatchResult(state: state, outcomes: summonOutcomes)
    }

    /// 仅超时/网络/限流/5xx 属于可补偿的瞬时失败；鉴权失败、缺 Key 等不重试。
    nonisolated private static func isTransientFailure(_ turn: Turn) -> Bool {
        guard turn.status == .failed, let code = turn.failure?.code else { return false }
        return ["timeout", "networkUnavailable", "rateLimited", "serverError"].contains(code)
    }

    /// 瞬时失败补偿：对仍处于失败状态（后续未再成功发言）且错误可重试的发言，
    /// 以更长超时与精简上下文原地重试（最多 3 条），避免一次超时让被质询者永久缺位。
    private func retryTransientFailures(
        sessionID: UUID,
        question: String,
        participants: [Member],
        providers: [ProviderConfig],
        config: DiscussionConfig,
        state initialState: OrchestrationState,
        memberNames: [UUID: String],
        box: StreamBox
    ) async -> OrchestrationState {
        var state = initialState
        let failedByMember = Self.latestFailedTurnByMember(in: state.turns)
        let candidates = state.turns
            .filter { turn in
                failedByMember[turn.memberID]?.id == turn.id && Self.isTransientFailure(turn)
            }
            .sorted { $0.startedAt > $1.startedAt }
            .prefix(3)
        guard !candidates.isEmpty else { return state }
        box.yield(.hostDirective("检测到 \(candidates.count) 条因超时/网络波动导致的发言失败，正在以放宽超时与精简上下文原地补偿重试。"))

        for failed in candidates {
            guard let member = participants.first(where: { $0.id == failed.memberID }) else { continue }
            let challengeLines = state.pendingChallenges
                .filter { $0.requiredResponders.contains(member.id) && $0.challengerID != member.id }
                .sorted { $0.roundIndex > $1.roundIndex }
                .prefix(2)
                .map { "- 正面回应 \($0.challengerName) 在 R\($0.roundIndex) 的质疑 [T\(DateFormatting.shortID($0.turnID))]：「\(Self.cleanExcerpt($0.excerpt, limit: 100))」" }
                .joined(separator: "\n")
            let instruction = challengeLines.isEmpty
                ? "补偿重试：针对原始问题与最近讨论，正面给出你的更新判断与可检验依据；本轮只回应，不提出新质疑。"
                : "补偿重试：请逐条正面回应以下质疑，不得回避或转移话题；本轮只回应，不提出新质疑：\n\(challengeLines)"
            let recent = state.turns
                .filter { $0.status == .succeeded && $0.startedAt <= failed.startedAt }
                .suffix(3)
                .map { "[\(DateFormatting.shortID($0.id))] \($0.memberName)(R\($0.roundIndex))：\(Self.excerpt($0.content, limit: 160))" }
                .joined(separator: "\n")
            let targetQuote = Self.targetExcerpt(for: failed.targetMemberID, in: state.turns)
            let userPrompt = """
            原始问题：\(question)

            目标成员原话引用：
            \(targetQuote)

            最近讨论要点（供承接上下文，不要逐条复述）：
            \(recent.isEmpty ? "（无）" : recent)

            主持人指令：\(instruction)
            请正面回应，并给出可检验的推理依据；开头写明「正面回应 [T短ID]」或「承认 / 澄清 / 修正」。
            """
            let provider = Self.resolveProvider(for: member, providers: providers)
            let outcome = await performTurn(
                sessionID: sessionID,
                member: member,
                provider: provider,
                question: question,
                systemPrompt: MemberPromptBuilder.summonPrompt(
                    for: member,
                    mode: failed.kind == .challenge ? .challenge : .response,
                    instruction: instruction
                ),
                userPrompt: userPrompt,
                phase: failed.phase,
                roundIndex: failed.roundIndex,
                kind: failed.kind,
                targetMemberID: failed.targetMemberID,
                citedTurnIDs: failed.citedTurnIDs,
                config: config,
                retryOf: failed,
                timeoutMultiplier: 2.0,
                box: box
            )
            guard outcome.turn.status == .succeeded,
                  let index = state.turns.firstIndex(where: { $0.id == failed.id }) else { continue }
            state.turns[index] = outcome.turn
            state.failedMemberIDs.remove(member.id)
            let act = SpeechActClassifier.classify(turn: outcome.turn, members: participants, allTurns: state.turns)
            state.speechActs[outcome.turn.id] = act
            state.summonCount[member.id, default: 0] += 1
            state.lastRole[member.id] = outcome.turn.kind == .challenge ? .challenge : .response
            Self.reconcilePendingChallenges(
                &state.pendingChallenges,
                resolved: &state.resolvedChallenges,
                with: TurnOutcome(turn: outcome.turn),
                speechAct: act,
                memberNames: memberNames,
                memberIDs: participants.map { $0.id }
            )
            Self.updateBlockedReasons(&state, turns: state.turns, memberNames: memberNames)
        }
        var usage = UsageTotals()
        for turn in state.turns { accumulate(usage: &usage, turn: turn) }
        state.usage = usage
        try? await writer.updateUsage(state.usage, for: sessionID)
        return state
    }

    // MARK: - Continuation Orchestration

    private func executeContinuation(
        sessionID: UUID,
        baseQuestion: String,
        members: [Member],
        host: Member,
        config: DiscussionConfig,
        request: FollowUpRequest,
        snapshot: SessionSnapshot,
        box: StreamBox
    ) async throws {
        let providers = (try? await providerRepository.fetchAll()) ?? []
        guard !providers.isEmpty else { throw NetworkError.allMembersFailed(count: 0) }
        let requestedIDs = Set(request.targetMemberIDs)
        let enabled = members.filter { $0.isEnabled || $0.id == host.id || requestedIDs.contains($0.id) }
        let excluded = enabled.filter { member in
            guard let provider = Self.resolveProvider(for: member, providers: providers) else { return true }
            return vault.availability(for: provider.keychainAccount) == .missing
        }
        if !excluded.isEmpty {
            box.yield(.hostDirective("以下成员因绑定服务未配置 API Key 本轮已排除：\(excluded.map { $0.name }.joined(separator: "、"))。"))
        }
        var participants = enabled.filter { !excluded.contains($0) }
        participants.sort { $0.sortOrder < $1.sortOrder }
        guard participants.count >= 2 else { throw NetworkError.allMembersFailed(count: participants.count) }
        let memberNames = Self.memberNameMap(for: participants)
        let lockedIDs = request.targetMemberIDs.filter { memberNames[$0] != nil }

        var state = Self.rebuildState(from: snapshot, participants: participants)
        let startRound = (snapshot.turns.map { $0.roundIndex }.max() ?? 0) + 1
        let priorConclusion = Self.formatPriorConclusion(snapshot.result)
        let isClosureRequest = request.outcomeIntent == .closeUnresolved || request.outcomeIntent == .closeSpecific

        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.followUp))
        try? await writer.updatePhase(.followUp, for: sessionID)
        try? await writer.updateStatus(.inProgress, for: sessionID)

        let modeTitle: String
        switch request.mode {
        case .question: modeTitle = "继续追问"
        case .debate: modeTitle = "指定角色二次辩论"
        case .challenge: modeTitle = "指定角色补充质询"
        }
        if isClosureRequest {
            box.yield(.hostDirective(
                "未闭环质疑收尾：\(request.trimmedText.isEmpty ? "对既有未闭环质疑逐条正面回应，本轮不新增质疑" : request.trimmedText)"
            ))
        } else {
            box.yield(.hostDirective(
                "\(modeTitle)开始：\(request.trimmedText.isEmpty ? "围绕原问题与上一版结论展开新一轮讨论" : request.trimmedText)"
            ))
        }

        let direction: HostDirection
        if isClosureRequest {
            // 收尾意图：跳过 buildDirectSummons 与 requestHostFollowUpDirection，绝不生成新 challenge
            direction = HostDirection(
                disagreements: [],
                summons: [],
                converged: false,
                hostNote: "按用户要求对未闭环质疑逐条收尾，本轮不新增质疑。"
            )
        } else if request.mode == .question && lockedIDs.isEmpty {
            direction = await requestHostFollowUpDirection(
                sessionID: sessionID,
                baseQuestion: baseQuestion,
                request: request,
                priorConclusion: priorConclusion,
                participants: participants,
                host: host,
                providers: providers,
                config: config,
                state: state,
                round: startRound,
                box: box
            )
        } else {
            let directSummons = Self.buildDirectSummons(
                request: request,
                participants: participants,
                lockedIDs: lockedIDs,
                priorConclusion: priorConclusion,
                round: startRound
            )
            var summons = directSummons
            // 仅点名 1 位角色时自动配一名对立者，保证形成真实互动而非独白
            if summons.count == 1, let sole = summons.first,
               let opponent = Self.pickOpponent(for: sole.memberID, participants: participants, state: state) {
                let instruction = "二次辩论：针对 \(memberNames[sole.memberID] ?? "该成员") 的立场提出尖锐但建设性的质询，指出其前提假设或证据缺口。"
                    + (request.trimmedText.isEmpty ? "" : "\n用户补充要求：\(request.trimmedText)")
                summons.append(Summon(
                    memberID: opponent.id,
                    mode: .challenge,
                    targetMemberID: sole.memberID,
                    aboutDisagreementIndex: nil,
                    instruction: instruction
                ))
            }
            direction = HostDirection(
                disagreements: [],
                summons: summons,
                converged: false,
                hostNote: "已按用户指定的 \(summons.count) 位角色发起\(modeTitle)。"
            )
        }

        let roundDisagreements = Self.makeDisagreements(
            from: direction.disagreements,
            round: startRound,
            sessionID: sessionID,
            turns: state.turns,
            eligibleMembers: participants
        )
        let uniqueDisagreements = roundDisagreements.filter {
            guard state.seenDisagreementKeys.insert("\($0.title)|\($0.detail)").inserted else { return false }
            return !DisagreementHeuristic.isDuplicate($0, among: state.disagreements)
        }
        state.disagreements.append(contentsOf: uniqueDisagreements)
        try? await writer.replaceDisagreements(uniqueDisagreements, for: sessionID, round: startRound)
        box.yield(.disagreementsIdentified(uniqueDisagreements))
        box.yield(.hostDirective(direction.hostNote))

        if isClosureRequest {
            // 最多 3 轮收敛循环：每轮重新筛选 pending，只发 .response 点名，不发新质疑、不追加新分歧
            state = await runClosureRounds(
                sessionID: sessionID,
                baseQuestion: baseQuestion,
                host: host,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                startRound: startRound,
                memberNames: memberNames,
                maxRounds: 3,
                forcedAttemptsLimit: 3,
                capOverride: min(participants.count, 8),
                scopeShortIDs: request.outcomeIntent == .closeSpecific
                    ? Set(request.referencedChallengeShortIDs) : nil,
                scopeTargetIDs: request.outcomeIntent == .closeSpecific
                    ? Set(request.targetMemberIDs) : nil,
                announcePrefix: "收尾",
                box: box
            )
            state = await retryTransientFailures(
                sessionID: sessionID,
                question: baseQuestion,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                memberNames: memberNames,
                box: box
            )
        } else {
            let firstBatch = await runSummonBatch(
                sessionID: sessionID,
                round: startRound,
                phase: .followUp,
                question: baseQuestion,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                summons: direction.summons,
                roundDisagreements: uniqueDisagreements,
                closesBySummonIndex: Array(repeating: [], count: direction.summons.count),
                box: box
            )
            state = firstBatch.state
            Self.updateBlockedReasons(&state, turns: state.turns, memberNames: memberNames)
            state = await retryTransientFailures(
                sessionID: sessionID,
                question: baseQuestion,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                memberNames: memberNames,
                box: box
            )
        }

        // 二次辩论：每位被质询者必须在下一轮正面回应，形成「质询 → 回应」闭环
        if !isClosureRequest && request.mode == .debate && lockedIDs.count >= 2 {
            let responseSummons: [Summon] = direction.summons.compactMap { summon in
                guard let challengedID = summon.targetMemberID,
                      let challengerName = memberNames[summon.memberID],
                      memberNames[challengedID] != nil else { return nil }
                let instruction = "正面回应 \(challengerName) 在 R\(startRound) 的质询，针对其前提假设与证据缺口给出可检验依据，不得回避；如对方论证仍有漏洞，请进一步追问。"
                return Summon(
                    memberID: challengedID,
                    mode: .response,
                    targetMemberID: summon.memberID,
                    aboutDisagreementIndex: nil,
                    instruction: instruction
                )
            }
            let challengeIDsByResponse = responseSummons.map { responseSummon in
                state.pendingChallenges.filter {
                    $0.challengerID == responseSummon.targetMemberID
                        && $0.primaryTargetID == responseSummon.memberID
                        && $0.roundIndex == startRound
                }.map { $0.turnID }
            }
            if !responseSummons.isEmpty {
                box.yield(.hostDirective("进入正面回应轮：被质询成员逐一回应上一轮质疑，不得跳过。"))
                let secondBatch = await runSummonBatch(
                    sessionID: sessionID,
                    round: startRound + 1,
                    phase: .followUp,
                    question: baseQuestion,
                    participants: participants,
                    providers: providers,
                    config: config,
                    state: state,
                    summons: responseSummons,
                    roundDisagreements: [],
                    closesBySummonIndex: challengeIDsByResponse,
                    box: box
                )
                state = secondBatch.state
            }
        }

        // 追问阶段不得把新分歧固定置空：从本轮实际发言中按主题聚类提取新分歧并按语义去重
        // 收尾轮不追加新分歧
        if !isClosureRequest {
            let extracted = DisagreementHeuristic.extractDisagreements(
                from: state.turns,
                members: participants,
                speechActs: state.speechActs,
                round: startRound,
                minRound: startRound,
                sessionID: sessionID,
                existing: state.disagreements
            )
            let uniqueNewDisagreements = extracted.filter { item in
                guard state.seenDisagreementKeys.insert("\(item.title)|\(item.detail)").inserted else { return false }
                return !DisagreementHeuristic.isDuplicate(item, among: state.disagreements)
            }
            if !uniqueNewDisagreements.isEmpty {
                state.disagreements.append(contentsOf: uniqueNewDisagreements)
                state.debatedDisagreementIDs = Self.debatedDisagreementIDs(
                    disagreements: state.disagreements,
                    turns: state.turns
                )
                try? await writer.replaceDisagreements(uniqueNewDisagreements, for: sessionID, round: startRound)
                box.yield(.disagreementsIdentified(uniqueNewDisagreements))
            }

            // 新讨论轮末尾最多 2 轮收敛循环，forcedAttempts < 2，cap 提升以保证充分闭环
            state = await runClosureRounds(
                sessionID: sessionID,
                baseQuestion: baseQuestion,
                host: host,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                startRound: (state.turns.map { $0.roundIndex }.max() ?? startRound) + 1,
                memberNames: memberNames,
                maxRounds: 2,
                forcedAttemptsLimit: 2,
                capOverride: min(participants.count, 8),
                scopeShortIDs: nil,
                scopeTargetIDs: nil,
                announcePrefix: "追问收尾",
                box: box
            )
        }

        // 追问 / 二次辩论阶段同样保证：已识别分歧必须完成交叉质询（收尾意图除外）
        if !isClosureRequest {
            for _ in 0..<2 {
                let undebated = state.disagreements.filter { !state.debatedDisagreementIDs.contains($0.id) }
                if undebated.isEmpty { break }
                box.yield(.hostDirective("仍有 \(undebated.count) 项分歧未完成交叉质询，追加一轮质询与正面回应。"))
                let result = try await runInquiryRound(
                    sessionID: sessionID,
                    round: (state.turns.map { $0.roundIndex }.max() ?? startRound) + 1,
                    isClosingRound: false,
                    question: baseQuestion,
                    participants: participants,
                    providers: providers,
                    host: host,
                    config: config,
                    forcedCandidates: state.pendingChallenges.filter {
                        Self.challengePriority($0, disagreements: state.disagreements) >= 2
                            && $0.forcedAttempts < 2
                    },
                    state: state,
                    box: box
                )
                state = result.state
            }
        }

        // 追问 / 二次辩论的末轮同样可能出现新质疑：汇总前追加只回应、不新增质疑的收尾轮，
        // 保证最后一条质疑也有机会获得正面回应。
        state = await runClosureRounds(
            sessionID: sessionID,
            baseQuestion: baseQuestion,
            host: host,
            participants: participants,
            providers: providers,
            config: config,
            state: state,
            startRound: (state.turns.map { $0.roundIndex }.max() ?? startRound) + 1,
            memberNames: memberNames,
            maxRounds: 2,
            forcedAttemptsLimit: 3,
            capOverride: min(participants.count, 8),
            scopeShortIDs: nil,
            scopeTargetIDs: nil,
            announcePrefix: "末轮质疑收尾",
            box: box
        )
        state = await retryTransientFailures(
            sessionID: sessionID,
            question: baseQuestion,
            participants: participants,
            providers: providers,
            config: config,
            state: state,
            memberNames: memberNames,
            box: box
        )

        _ = try await generateAndPersistSummary(
            sessionID: sessionID,
            question: baseQuestion,
            followUpText: request.trimmedText,
            state: state,
            participants: participants,
            host: host,
            providers: providers,
            config: config,
            priorResult: snapshot.result,
            updateSinceRound: startRound,
            box: box
        )

        let endRound = state.turns.map { $0.roundIndex }.max() ?? startRound
        let record = FollowUpRecord(
            id: UUID(),
            createdAt: Date(),
            mode: request.mode,
            targetMemberNames: lockedIDs.compactMap { memberNames[$0] },
            text: request.trimmedText,
            startRound: startRound,
            endRound: endRound
        )
        try? await writer.appendFollowUp(record, to: sessionID)
        if let snapshot = try? await sessionRepository.fetch(id: sessionID) {
            box.yield(.finished(snapshot))
        } else {
            box.yield(.phaseChanged(.done))
        }
    }

    /// 未闭环质疑的收敛循环：每轮重新筛选 pending，只派发 .response 点名，不发新质疑、不追加新分歧。
    private func runClosureRounds(
        sessionID: UUID,
        baseQuestion: String,
        host: Member,
        participants: [Member],
        providers: [ProviderConfig],
        config: DiscussionConfig,
        state: OrchestrationState,
        startRound: Int,
        memberNames: [UUID: String],
        maxRounds: Int,
        forcedAttemptsLimit: Int,
        capOverride: Int,
        scopeShortIDs: Set<String>?,
        scopeTargetIDs: Set<UUID>?,
        announcePrefix: String,
        phase: DiscussionPhase = .followUp,
        box: StreamBox
    ) async -> OrchestrationState {
        var state = state
        for roundOffset in 0..<maxRounds {
            let candidates = state.pendingChallenges.filter { challenge in
                guard challenge.forcedAttempts < forcedAttemptsLimit,
                      challenge.blockedReason == nil,
                      !challenge.requiredResponders.isEmpty,
                      memberNames[challenge.challengerID] != nil else { return false }
                if let scopeShortIDs, let scopeTargetIDs {
                    let matchesShortID = scopeShortIDs.contains(DateFormatting.shortID(challenge.turnID))
                    let matchesTarget = !scopeTargetIDs.isEmpty
                        && (!challenge.requiredResponders.isDisjoint(with: scopeTargetIDs)
                            || (challenge.targetMemberID.map { scopeTargetIDs.contains($0) } ?? false))
                    if !matchesShortID && !matchesTarget { return false }
                }
                return true
            }
            if candidates.isEmpty { break }
            let plan = enforceChallengeClosure(
                direction: HostDirection(disagreements: [], summons: [], converged: false, hostNote: nil),
                candidates: candidates,
                disagreements: state.disagreements,
                participants: participants,
                host: host,
                config: config,
                summonCount: state.summonCount,
                lastRole: state.lastRole,
                failedMemberIDs: state.failedMemberIDs,
                capOverride: capOverride,
                forcedAttemptsLimit: forcedAttemptsLimit
            )
            if plan.direction.summons.isEmpty { break }
            box.yield(.hostDirective("\(announcePrefix)第 \(roundOffset + 1) 轮：仍有 \(candidates.count) 条质疑待正面回应，本轮不新增质疑。"))
            let batch = await runSummonBatch(
                sessionID: sessionID,
                round: startRound + roundOffset,
                phase: phase,
                question: baseQuestion,
                participants: participants,
                providers: providers,
                config: config,
                state: state,
                summons: plan.direction.summons,
                roundDisagreements: [],
                closesBySummonIndex: plan.closesBySummonIndex,
                box: box
            )
            state = batch.state
            Self.updateBlockedReasons(&state, turns: state.turns, memberNames: memberNames)
        }
        return state
    }

    private func requestHostFollowUpDirection(
        sessionID: UUID,
        baseQuestion: String,
        request: FollowUpRequest,
        priorConclusion: String,
        participants: [Member],
        host: Member,
        providers: [ProviderConfig],
        config: DiscussionConfig,
        state: OrchestrationState,
        round: Int,
        box: StreamBox
    ) async -> HostDirection {
        _ = box
        let transcript = formatTranscript(turns: state.turns, budget: config.transcriptCharBudget, speechActs: state.speechActs)
        let systemPrompt = MemberPromptBuilder.followUpDirectionPrompt(
            members: participants,
            baseQuestion: baseQuestion,
            userFollowUp: request.trimmedText,
            priorConclusion: priorConclusion,
            lockedMemberIDs: []
        )
        let userPrompt = """
        原始问题：\(baseQuestion)
        用户追问：\(request.trimmedText.isEmpty ? "（请围绕上一版结论中最关键的分歧继续推进）" : request.trimmedText)
        上一版结论：
        \(priorConclusion)

        全部历史发言（节选）：
        \(transcript)
        """
        let hostProvider = Self.resolveProvider(for: host, providers: providers)
        var raw: HostDirection?
        do {
            let text = try await callHost(
                provider: hostProvider,
                host: host,
                config: config,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: 0.3,
                maxTokens: 3072,
                expectsJSON: true
            )
            raw = parseDirection(
                text,
                members: participants,
                turns: state.turns,
                host: host,
                allowHostSelfSummon: true
            )
            if raw == nil {
                let retryPrompt = systemPrompt
                    + "\n\n重要：上一次输出未能解析。请重新输出简短、完整、可解析的 JSON：disagreements 最多 1 条、summons 最多 2 条，relatedTurnIDs 可为 []，memberID / targetMemberID 原样复制白名单 UUID 或写成员姓名。"
                let retryText = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: retryPrompt,
                    userPrompt: userPrompt,
                    temperature: 0.1,
                    maxTokens: 2048,
                    expectsJSON: true
                )
                raw = parseDirection(
                    retryText,
                    members: participants,
                    turns: state.turns,
                    host: host,
                    allowHostSelfSummon: true
                )
            }
        } catch let error as NetworkError {
            if case .unauthorized = error, let hostProvider {
                vault.invalidate(account: hostProvider.keychainAccount)
            }
        } catch {
            // 交给本地确定性兜底
        }

        var followUpConfig = config
        followUpConfig.allowHostSelfSummon = true
        followUpConfig.maxSummonsPerRound = max(2, config.maxSummonsPerRound)
        let base = raw ?? DisagreementHeuristic.fallbackDirection(
            sessionID: sessionID,
            round: round,
            turns: state.turns,
            eligibleMembers: participants,
            host: host,
            maxSummons: 3,
            allowHostSelfSummon: true,
            existingDisagreements: state.disagreements
        )
        var validated = validateDirection(
            base,
            eligibleMembers: participants,
            host: host,
            turns: state.turns,
            round: round,
            sessionID: sessionID,
            config: followUpConfig,
            summonCount: state.summonCount,
            lastRole: state.lastRole,
            failedMemberIDs: state.failedMemberIDs
        )
        validated.converged = false
        if validated.summons.isEmpty {
            let leastUsed = participants
                .filter { !state.failedMemberIDs.contains($0.id) }
                .sorted { (state.summonCount[$0.id] ?? 0) < (state.summonCount[$1.id] ?? 0) }
                .prefix(2)
            validated.summons = leastUsed.map { member in
                Summon(
                    memberID: member.id,
                    mode: .response,
                    targetMemberID: nil,
                    aboutDisagreementIndex: nil,
                    instruction: "针对用户的追问与上一版结论，给出更新后的判断与可检验依据。"
                )
            }
        }
        if validated.hostNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            validated.hostNote = "主持人已围绕追问重新点名，继续展开讨论。"
        }
        return validated
    }

    nonisolated private static func buildDirectSummons(
        request: FollowUpRequest,
        participants: [Member],
        lockedIDs: [UUID],
        priorConclusion: String,
        round: Int
    ) -> [Summon] {
        _ = round
        let byID = Dictionary(participants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = lockedIDs.compactMap { byID[$0] }
        guard !ordered.isEmpty else { return [] }
        let userText = request.trimmedText
        let conclusionLine = priorConclusion.isEmpty ? "" : "\n上一版结论要点：\(String(priorConclusion.prefix(700)))"

        switch request.mode {
        case .debate:
            if ordered.count >= 2 {
                return ordered.enumerated().map { index, member in
                    let opponent = ordered[(index + 1) % ordered.count]
                    let instruction = "二次辩论：围绕原始问题与上一版结论展开交叉质询。\(conclusionLine)\n"
                        + "请针对 \(opponent.name) 的立场提出尖锐但建设性的质疑，指出其前提假设、证据缺口或反面情形。"
                        + (userText.isEmpty ? "" : "\n用户补充要求：\(userText)")
                    return Summon(
                        memberID: member.id,
                        mode: .challenge,
                        targetMemberID: opponent.id,
                        aboutDisagreementIndex: nil,
                        instruction: instruction
                    )
                }
            }
            let member = ordered[0]
            return [Summon(
                memberID: member.id,
                mode: .response,
                targetMemberID: nil,
                aboutDisagreementIndex: nil,
                instruction: "二次辩论（单角色深化）：\(userText.isEmpty ? "针对上一版结论中最关键的分歧给出更完整的论证与可检验依据" : userText)\(conclusionLine)"
            )]
        case .challenge:
            return ordered.map { member in
                let instruction = "补充质询：请基于原始问题与上一版结论，提出此前被忽略的关键质疑、反面情形或补充判断，并给出可检验依据。"
                    + (userText.isEmpty ? "" : "\n用户具体要求：\(userText)")
                    + conclusionLine
                return Summon(
                    memberID: member.id,
                    mode: .challenge,
                    targetMemberID: nil,
                    aboutDisagreementIndex: nil,
                    instruction: instruction
                )
            }
        case .question:
            return ordered.map { member in
                let instruction = "针对用户的追问正面作答，结合此前立场给出更新后的判断与依据。"
                    + (userText.isEmpty ? "" : "\n用户追问：\(userText)")
                    + conclusionLine
                return Summon(
                    memberID: member.id,
                    mode: .response,
                    targetMemberID: nil,
                    aboutDisagreementIndex: nil,
                    instruction: instruction
                )
            }
        }
    }

    nonisolated private static func pickOpponent(
        for memberID: UUID,
        participants: [Member],
        state: OrchestrationState
    ) -> Member? {
        if let disagreement = state.disagreements.last(where: { $0.positions.contains(where: { $0.memberID == memberID }) }),
           let opponentPosition = disagreement.positions.first(where: { $0.memberID != memberID }),
           let opponent = participants.first(where: { $0.id == opponentPosition.memberID }) {
            return opponent
        }
        return participants.first { $0.id != memberID && !state.failedMemberIDs.contains($0.id) }
            ?? participants.first { $0.id != memberID }
    }

    nonisolated private static func rebuildPendingChallenges(
        from turns: [Turn],
        nameByID: [UUID: String]
    ) -> (pending: [PendingChallenge], resolved: [PendingChallenge], speechActs: [UUID: SpeechAct]) {
        var pending: [PendingChallenge] = []
        var resolved: [PendingChallenge] = []
        var acts: [UUID: SpeechAct] = [:]
        let memberIDs = nameByID.keys.sorted { $0.uuidString < $1.uuidString }
        for turn in turns where turn.status == .succeeded {
            let act = SpeechActClassifier.classify(turn: turn, allTurns: turns, nameByID: nameByID)
            acts[turn.id] = act
            reconcilePendingChallenges(
                &pending,
                resolved: &resolved,
                with: TurnOutcome(turn: turn),
                speechAct: act,
                memberNames: nameByID,
                memberIDs: memberIDs
            )
        }
        return (pending, resolved, acts)
    }

    /// 每个成员最新一条发言：仅当最新发言失败时才视为当前失败，历史失败已被后续成功覆盖。
    nonisolated private static func latestFailedTurnByMember(in turns: [Turn]) -> [UUID: Turn] {
        var latest: [UUID: Turn] = [:]
        for turn in turns { latest[turn.memberID] = turn }
        var failed: [UUID: Turn] = [:]
        for (id, turn) in latest where turn.status == .failed { failed[id] = turn }
        return failed
    }

    /// 根据当前失败成员集合，为受影响质疑写入阻断原因（成功发言后自动解除）
    nonisolated private static func updateBlockedReasons(
        _ state: inout OrchestrationState,
        turns: [Turn],
        memberNames: [UUID: String]
    ) {
        let failedByMember = latestFailedTurnByMember(in: turns)
        for index in state.pendingChallenges.indices {
            let blockedIDs = state.pendingChallenges[index].requiredResponders.filter { failedByMember[$0] != nil }
            if blockedIDs.isEmpty {
                state.pendingChallenges[index].blockedReason = nil
            } else {
                let details = blockedIDs.compactMap { id -> String? in
                    guard let name = memberNames[id] else { return nil }
                    let message = failedByMember[id]?.failure?.message ?? "未知错误"
                    return "\(name) 因「\(message)」发言失败"
                }
                state.pendingChallenges[index].blockedReason = details.isEmpty ? nil : details.joined(separator: "；")
            }
        }
    }

    /// 供 UI 预检与导出复用：与编排器完全一致的质疑闭环账本重建。
    nonisolated static func challengeLedger(from turns: [Turn]) -> [ChallengeLedgerEntry] {
        let nameByID = Dictionary(
            turns.map { ($0.memberID, $0.memberName) },
            uniquingKeysWith: { first, _ in first }
        )
        let rebuilt = rebuildPendingChallenges(from: turns, nameByID: nameByID)
        var state = OrchestrationState(
            pendingChallenges: rebuilt.pending,
            resolvedChallenges: rebuilt.resolved
        )
        state.failedMemberIDs = Set(latestFailedTurnByMember(in: turns).keys)
        updateBlockedReasons(&state, turns: turns, memberNames: nameByID)
        let entries = (state.pendingChallenges + state.resolvedChallenges).map { challenge in
            ChallengeLedgerEntry(
                turnID: challenge.turnID,
                roundIndex: challenge.roundIndex,
                challengerID: challenge.challengerID,
                challengerName: challenge.challengerName,
                targetScope: challenge.targetScope,
                targetName: challenge.targetName,
                requiredResponders: Array(challenge.requiredResponders).sorted { $0.uuidString < $1.uuidString },
                respondedByMemberIDs: Array(challenge.respondedByMemberIDs).sorted { $0.uuidString < $1.uuidString },
                blockedReason: challenge.blockedReason,
                isClosed: challenge.isClosed,
                forcedAttempts: challenge.forcedAttempts
            )
        }
        return entries.sorted {
            if $0.roundIndex != $1.roundIndex { return $0.roundIndex < $1.roundIndex }
            return $0.turnID.uuidString < $1.turnID.uuidString
        }
    }

    nonisolated private static func formatPriorConclusion(_ result: StructuredResult?) -> String {
        guard let result else { return "" }
        return """
        最终结论：\(result.finalConclusion)
        主要共识：\(result.consensus.joined(separator: "；"))
        关键分歧：\(result.keyDisagreements.joined(separator: "；"))
        推理依据：\(result.reasoningBasis.joined(separator: "；"))
        风险与待确认：\(result.risksAndOpenQuestions.joined(separator: "；"))
        """
    }

    // MARK: - Turn Execution

    /// 锁屏清零内存密钥时暂停在途讨论，等待前台重新解锁；绝不把「锁定」误记为「未配置 API Key」失败发言。
    private func ensureVaultUnlocked(
        provider: ProviderConfig?,
        providerName: String,
        box: StreamBox
    ) async throws {
        guard let provider else {
            throw NetworkError.missingAPIKey(providerName: providerName)
        }
        switch vault.availability(for: provider.keychainAccount) {
        case .missing:
            throw NetworkError.missingAPIKey(providerName: provider.name)
        case .available, .locked:
            break
        }
        if vault.isUnlocked { return }
        if !announcedVaultLock {
            announcedVaultLock = true
            box.yield(.hostDirective("设备锁屏后密钥库已清零，讨论已暂停等待重新解锁；\(provider.name) 的 API Key 仍保存在本机，未丢失。"))
        }
        await vault.waitUntilUnlocked()
        announcedVaultLock = false
    }

    private func performTurn(
        sessionID: UUID,
        member: Member,
        provider: ProviderConfig?,
        question: String,
        systemPrompt: String,
        userPrompt: String,
        phase: DiscussionPhase,
        roundIndex: Int,
        kind: TurnKind,
        targetMemberID: UUID?,
        citedTurnIDs: [UUID],
        config: DiscussionConfig,
        retryOf: Turn? = nil,
        timeoutMultiplier: Double = 1.0,
        box: StreamBox
    ) async -> TurnOutcome {
        _ = question
        let startedAt = Date()
        var turn = Turn(
            id: retryOf?.id ?? UUID(),
            sessionID: sessionID,
            phase: phase,
            roundIndex: roundIndex,
            memberID: member.id,
            memberName: member.name,
            kind: kind,
            targetMemberID: targetMemberID,
            content: "",
            citedTurnIDs: citedTurnIDs,
            status: .succeeded,
            failure: nil,
            promptTokens: nil,
            completionTokens: nil,
            latency: 0,
            startedAt: retryOf?.startedAt ?? startedAt,
            finishedAt: nil
        )
        if retryOf == nil { box.yield(.turnStarted(turn)) }
        let counter = RetryCounter()
        let baseTimeout = (member.binding.timeoutSeconds ?? config.requestTimeout) * timeoutMultiplier

        do {
            try await ensureVaultUnlocked(provider: provider, providerName: "未配置服务", box: box)
            guard let provider else {
                throw NetworkError.missingAPIKey(providerName: "未配置服务")
            }
            let request = LLMRequest(
                systemPrompt: systemPrompt,
                messages: [ChatMessage(role: .user, content: userPrompt)],
                model: member.binding.model ?? provider.defaultModel,
                temperature: member.binding.temperature ?? 0.7,
                topP: member.binding.topP,
                maxTokens: member.binding.maxTokens,
                timeout: baseTimeout,
                expectsJSON: false,
                providerID: provider.id
            )
            let clientFactory = factory
            let response = try await scheduler.run(
                providerID: provider.id,
                maxConcurrentPerProvider: config.maxConcurrentPerProvider,
                globalMaxConcurrent: config.globalMaxConcurrent,
                retryAttempts: config.retryAttempts,
                retryBaseDelay: config.retryBaseDelay,
                operation: { [clientFactory, provider, request, counter, vault, baseTimeout] attemptIndex in
                    counter.increment()
                    let timeoutFactors: [Double] = [1.0, 1.5, 2.2]
                    let attemptRequest = LLMRequest(
                        systemPrompt: request.systemPrompt,
                        messages: request.messages,
                        model: request.model,
                        temperature: request.temperature,
                        topP: request.topP,
                        maxTokens: request.maxTokens,
                        timeout: baseTimeout * timeoutFactors[min(attemptIndex, timeoutFactors.count - 1)],
                        expectsJSON: request.expectsJSON,
                        providerID: request.providerID
                    )
                    let client: any LLMClient
                    do {
                        client = try clientFactory.makeClient(for: provider)
                    } catch NetworkError.vaultLocked {
                        // 锁屏恰好发生在调度瞬间：等待前台重新解锁后重试，不生成失败发言
                        await vault.waitUntilUnlocked()
                        client = try clientFactory.makeClient(for: provider)
                    }
                    return try await client.complete(attemptRequest)
                }
            )
            turn.content = response.text
            turn.promptTokens = response.promptTokens ?? TokenCounter.estimate(systemPrompt + userPrompt)
            turn.completionTokens = response.completionTokens ?? TokenCounter.estimate(response.text)
            turn.latency = Date().timeIntervalSince(startedAt)
            turn.finishedAt = Date()
            if retryOf != nil {
                try? await writer.replaceTurn(turn, to: sessionID)
            } else {
                try? await writer.appendTurn(turn, to: sessionID)
            }
            box.yield(.turnCompleted(turn))
        } catch let error as NetworkError {
            if Task.isCancelled {
                turn.status = .skipped
                return TurnOutcome(turn: turn)
            }
            if case .unauthorized = error, let provider {
                vault.invalidate(account: provider.keychainAccount)
            }
            turn.status = .failed
            turn.failure = TurnFailure(
                code: Self.errorCode(error),
                message: error.localizedDescription,
                retryCount: max(0, counter.value - 1)
            )
            turn.latency = Date().timeIntervalSince(startedAt)
            turn.finishedAt = Date()
            if retryOf != nil {
                try? await writer.replaceTurn(turn, to: sessionID)
            } else {
                try? await writer.appendTurn(turn, to: sessionID)
            }
            box.yield(.turnFailed(turn, error))
        } catch {
            if Task.isCancelled {
                turn.status = .skipped
                return TurnOutcome(turn: turn)
            }
            let mapped = NetworkError.serverError(status: 0, message: error.localizedDescription)
            turn.status = .failed
            turn.failure = TurnFailure(
                code: Self.errorCode(mapped),
                message: mapped.localizedDescription,
                retryCount: max(0, counter.value - 1)
            )
            turn.latency = Date().timeIntervalSince(startedAt)
            turn.finishedAt = Date()
            if retryOf != nil {
                try? await writer.replaceTurn(turn, to: sessionID)
            } else {
                try? await writer.appendTurn(turn, to: sessionID)
            }
            box.yield(.turnFailed(turn, mapped))
        }
        return TurnOutcome(turn: turn)
    }

    /// 判断主持人输出是否为英文推理自语（推理型模型把预算耗在思考、正文未产出或只有思考前缀）
    nonisolated private static func isReasoningDominant(_ text: String) -> Bool {
        let head = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        guard !head.isEmpty else { return false }
        let cjk = head.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
        let letters = head.unicodeScalars.filter {
            ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A)
        }.count
        if cjk >= 20 { return false }
        if letters >= 40 && letters > cjk * 3 { return true }
        let markers = ["Let me analyze", "Let me think", "The user wants me to",
                       "The topic is about", "I need to analyze", "Let me structure"]
        return markers.contains { head.localizedCaseInsensitiveContains($0) }
    }

    private func callHost(
        provider: ProviderConfig?,
        host: Member,
        config: DiscussionConfig,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        maxTokens: Int?,
        expectsJSON: Bool,
        tokenLimit: Int? = nil,
        allowReasoningRescue: Bool = false
    ) async throws -> String {
        guard let provider else { throw NetworkError.missingAPIKey(providerName: "主持人未配置服务") }
        switch vault.availability(for: provider.keychainAccount) {
        case .missing:
            throw NetworkError.missingAPIKey(providerName: provider.name)
        case .available, .locked:
            break
        }
        if !vault.isUnlocked { await vault.waitUntilUnlocked() }
        let clientFactory = factory
        let baseTimeout = config.requestTimeout
        func perform(_ jsonMode: Bool, tokenLimit: Int? = nil) async throws -> LLMResponse {
            let request = LLMRequest(
                systemPrompt: systemPrompt,
                messages: [ChatMessage(role: .user, content: userPrompt)],
                model: host.binding.model ?? provider.defaultModel,
                temperature: temperature,
                topP: nil,
                maxTokens: tokenLimit ?? maxTokens,
                timeout: baseTimeout,
                expectsJSON: jsonMode,
                providerID: provider.id
            )
            let response = try await scheduler.run(
                providerID: provider.id,
                maxConcurrentPerProvider: config.maxConcurrentPerProvider,
                globalMaxConcurrent: config.globalMaxConcurrent,
                retryAttempts: config.retryAttempts,
                retryBaseDelay: config.retryBaseDelay,
                operation: { [clientFactory, provider, request, vault, baseTimeout] attemptIndex in
                    let timeoutFactors: [Double] = [1.0, 1.5, 2.2]
                    let attemptRequest = LLMRequest(
                        systemPrompt: request.systemPrompt,
                        messages: request.messages,
                        model: request.model,
                        temperature: request.temperature,
                        topP: request.topP,
                        maxTokens: request.maxTokens,
                        timeout: baseTimeout * timeoutFactors[min(attemptIndex, timeoutFactors.count - 1)],
                        expectsJSON: request.expectsJSON,
                        providerID: request.providerID
                    )
                    let client: any LLMClient
                    do {
                        client = try clientFactory.makeClient(for: provider)
                    } catch NetworkError.vaultLocked {
                        await vault.waitUntilUnlocked()
                        client = try clientFactory.makeClient(for: provider)
                    }
                    return try await client.complete(attemptRequest)
                }
            )
            return response
        }
        do {
            let response = try await perform(expectsJSON, tokenLimit: tokenLimit)
            // 推理型模型把 max_tokens 耗尽在思考时，正式 content 为空，只能回退 reasoning_content；
            // 此时立即用更大输出预算 + 关闭 response_format 再试一次，避免四次汇总全都只拿到思考前缀。
            if allowReasoningRescue, response.reasoningFallback,
               Self.isReasoningDominant(response.text), tokenLimit == nil {
                let boosted = min(max((maxTokens ?? 2048) * 3, 6144), 12288)
                let rescued = try await perform(false, tokenLimit: boosted)
                if !rescued.reasoningFallback || !Self.isReasoningDominant(rescued.text) {
                    return rescued.text
                }
                return StructuredResultParser.stripLeadingReasoningPreamble(rescued.text)
            }
            return response.text
        } catch let error as NetworkError {
            // 部分 OpenAI 兼容服务不支持 response_format=json_object，去掉该字段再试一次
            if expectsJSON, case .serverError(let status, let message) = error,
               status == 400,
               message.localizedCaseInsensitiveContains("response_format")
                   || message.localizedCaseInsensitiveContains("json_object") {
                return try await perform(false).text
            }
            // 推理模型或网关在 json_object 模式下可能返回空 content（finish_reason=length）：
            // 去掉 response_format 并加宽输出预算再试，避免三次汇总尝试全部卡在同一模式下。
            if case .decodingFailed(let detail) = error,
               detail.contains("响应内容为空") || detail.contains("缺少 choices") {
                let boosted = min(max((maxTokens ?? 2048) * 2, 4096), 8192)
                let rescued = try await perform(false, tokenLimit: boosted)
                return rescued.reasoningFallback
                    ? StructuredResultParser.stripLeadingReasoningPreamble(rescued.text)
                    : rescued.text
            }
            if case .unauthorized = error {
                vault.invalidate(account: provider.keychainAccount)
            }
            throw error
        }
    }

    // MARK: - Challenge Closure

    /// 按 requiredResponders 为每个尚未闭环且未被阻断的成员生成/合并 .response 槽位，
    /// 不按 primaryTargetID 分组；同一成员只占一个槽位，instruction 合并其需回应的全部质疑行。
    private func enforceChallengeClosure(
        direction: HostDirection,
        candidates: [PendingChallenge],
        disagreements: [Disagreement],
        participants: [Member],
        host: Member,
        config: DiscussionConfig,
        summonCount: [UUID: Int],
        lastRole: [UUID: SummonMode],
        failedMemberIDs: Set<UUID>,
        capOverride: Int? = nil,
        forcedAttemptsLimit: Int = 2
    ) -> ChallengeClosurePlan {
        let membersByID = Dictionary(
            participants.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let cap = min(
            capOverride ?? config.maxSummonsPerRound,
            max(1, participants.count - (config.allowHostSelfSummon ? 0 : 1))
        )

        var seenMembers: Set<UUID> = []
        var slots: [(summon: Summon, closes: [UUID], forced: Bool)] = []
        for summon in direction.summons where seenMembers.insert(summon.memberID).inserted {
            slots.append((summon, [], false))
        }

        let actionable = candidates.filter { challenge in
            challenge.forcedAttempts < forcedAttemptsLimit
                && challenge.blockedReason == nil
                && !challenge.requiredResponders.isEmpty
                && membersByID[challenge.challengerID] != nil
        }
        let sorted = actionable.sorted { lhs, rhs in
            let lp = Self.challengePriority(lhs, disagreements: disagreements)
            let rp = Self.challengePriority(rhs, disagreements: disagreements)
            if lp != rp { return lp > rp }
            if lhs.forcedAttempts != rhs.forcedAttempts { return lhs.forcedAttempts < rhs.forcedAttempts }
            if lhs.roundIndex != rhs.roundIndex { return lhs.roundIndex > rhs.roundIndex }
            return lhs.turnID.uuidString < rhs.turnID.uuidString
        }

        // 按「每个需回应成员」分组，汇总其需要正面回应的所有质疑
        var groups: [(responder: UUID, challenges: [PendingChallenge])] = []
        for challenge in sorted {
            let responders = challenge.requiredResponders
                .filter { id in
                    membersByID[id] != nil
                        && !failedMemberIDs.contains(id)
                        && id != challenge.challengerID
                        && (config.allowHostSelfSummon || id != host.id)
                }
                .sorted { ($0.uuidString < $1.uuidString) }
            for responder in responders {
                if let index = groups.firstIndex(where: { $0.responder == responder }) {
                    if !groups[index].challenges.contains(where: { $0.turnID == challenge.turnID }) {
                        groups[index].challenges.append(challenge)
                    }
                } else {
                    groups.append((responder, [challenge]))
                }
            }
        }

        for group in groups {
            let ids = group.challenges.map { $0.turnID }
            let lines = group.challenges.map { challenge in
                "- 正面回应 \(challenge.challengerName) 在 R\(challenge.roundIndex) 的质疑 [T\(DateFormatting.shortID(challenge.turnID))]：「\(challenge.excerpt)」"
            }.joined(separator: "\n")
            let instruction = "主持人强制补位：请逐条正面回应以下尚未闭环的具体质疑，针对其前提假设给出可检验依据，不得回避或转移话题；本轮只回应，不提出新质疑：\n\(lines)"
            let forced = Summon(
                memberID: group.responder,
                mode: .response,
                targetMemberID: group.challenges.first?.challengerID,
                aboutDisagreementIndex: nil,
                instruction: instruction
            )

            if let existingIndex = slots.firstIndex(where: { $0.summon.memberID == group.responder }) {
                var merged = slots[existingIndex].closes
                for id in ids where !merged.contains(id) { merged.append(id) }
                var updated = slots[existingIndex].summon
                if slots[existingIndex].forced {
                    updated.instruction += "\n" + lines
                } else {
                    updated.mode = .response
                    updated.instruction = instruction
                }
                slots[existingIndex] = (updated, merged, true)
                continue
            }

            if slots.count < cap {
                slots.append((forced, ids, true))
            } else if let evict = weakestSlotIndex(
                in: slots,
                direction: direction,
                summonCount: summonCount,
                lastRole: lastRole,
                failedMemberIDs: failedMemberIDs,
                membersByID: membersByID
            ) {
                slots[evict] = (forced, ids, true)
            }
        }

        if slots.count > cap { slots = Array(slots.prefix(cap)) }
        let dispatchedForcedIDs = Set(slots.filter { $0.forced }.flatMap { $0.closes })
        let hasForced = !dispatchedForcedIDs.isEmpty
        var updatedDirection = direction
        updatedDirection.summons = slots.map { $0.summon }
        if hasForced {
            updatedDirection.converged = false
            let note = direction.hostNote ?? "主持人阶段小结"
            updatedDirection.hostNote = note + "（已派发未闭环质疑的正面回应指令，闭环以实际发言为准）"
        }
        return ChallengeClosurePlan(
            direction: updatedDirection,
            closesBySummonIndex: slots.map { $0.closes },
            forcedChallengeIDs: dispatchedForcedIDs
        )
    }

    private func weakestSlotIndex(
        in slots: [(summon: Summon, closes: [UUID], forced: Bool)],
        direction: HostDirection,
        summonCount: [UUID: Int],
        lastRole: [UUID: SummonMode],
        failedMemberIDs: Set<UUID>,
        membersByID: [UUID: Member]
    ) -> Int? {
        var bestIndex: Int?
        var bestScore: (severity: Int, invocations: Int, notFailed: Int, roleFresh: Int, priority: Int)?
        for index in slots.indices where !slots[index].forced {
            let summon = slots[index].summon
            let score = summonScore(
                summon,
                direction: direction,
                summonCount: summonCount,
                lastRole: lastRole,
                failedMemberIDs: failedMemberIDs,
                members: membersByID
            )
            if let current = bestScore {
                let lower = score.severity < current.severity
                    || (score.severity == current.severity && score.invocations < current.invocations)
                    || (score.severity == current.severity && score.invocations == current.invocations
                        && score.notFailed < current.notFailed)
                    || (score.severity == current.severity && score.invocations == current.invocations
                        && score.notFailed == current.notFailed && score.roleFresh < current.roleFresh)
                    || (score.severity == current.severity && score.invocations == current.invocations
                        && score.notFailed == current.notFailed && score.roleFresh == current.roleFresh
                        && score.priority < current.priority)
                if lower {
                    bestIndex = index
                    bestScore = score
                }
            } else {
                bestIndex = index
                bestScore = score
            }
        }
        return bestIndex
    }

    /// 已识别分歧必须触发真实交叉质询：若当前点名未覆盖未辩论分歧，强制补上「质询 + 正面回应」。
    private func ensureDisagreementDebate(
        plan: ChallengeClosurePlan,
        state: OrchestrationState,
        participants: [Member],
        host: Member,
        config: DiscussionConfig,
        round: Int,
        isClosingRound: Bool
    ) -> ChallengeClosurePlan {
        var direction = plan.direction
        var closes = plan.closesBySummonIndex
        guard !isClosingRound else { return plan }
        let undebated = state.disagreements
            .filter { !state.debatedDisagreementIDs.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.severity != rhs.severity {
                    return Self.severityRank(lhs.severity) > Self.severityRank(rhs.severity)
                }
                return lhs.roundIndex > rhs.roundIndex
            }
        guard !undebated.isEmpty else { return plan }
        let summonable = participants.filter { config.allowHostSelfSummon || $0.id != host.id }
        guard summonable.count >= 2 else { return plan }
        let cap = min(max(config.maxSummonsPerRound, 2), summonable.count)
        let membersByID = Dictionary(
            participants.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seen = Set(direction.summons.map { $0.memberID })
        var addedTitles: [String] = []
        for target in undebated {
            let positionIDs = Set(target.positions.map { $0.memberID })
            let titled = direction.summons.filter { $0.instruction.contains(target.title) }
            let coversChallenge = titled.contains { summon in
                summon.mode == .challenge && positionIDs.contains(summon.memberID)
                    && (summon.targetMemberID.map { positionIDs.contains($0) } ?? false)
            }
            let coversResponse = titled.contains { summon in
                summon.mode == .response && positionIDs.contains(summon.memberID)
                    && (summon.targetMemberID.map { positionIDs.contains($0) } ?? false)
            }
            if coversChallenge && coversResponse { continue }
            let draft = DisagreementDraft(
                title: target.title,
                detail: target.detail,
                positions: target.positions,
                relatedTurnIDs: target.relatedTurnIDs,
                severity: target.severity
            )
            let debate = DisagreementHeuristic.debateSummons(
                for: draft,
                aboutDisagreementIndex: nil,
                eligibleMembers: participants,
                host: host,
                maxSummons: cap,
                allowHostSelfSummon: config.allowHostSelfSummon
            )
            // 质询 + 正面回应成对原子加入，绝不留半对导致「单向发言却算已辩论」
            let additions = debate.filter { !seen.contains($0.memberID) }
            guard debate.count == 2, additions.count == debate.count, !additions.isEmpty else { continue }
            var deficit = direction.summons.count + additions.count - cap
            while deficit > 0 {
                let slots = zip(direction.summons, closes).map {
                    (summon: $0, closes: $1, forced: !$1.isEmpty)
                }
                guard let evict = weakestSlotIndex(
                    in: slots,
                    direction: direction,
                    summonCount: state.summonCount,
                    lastRole: state.lastRole,
                    failedMemberIDs: state.failedMemberIDs,
                    membersByID: membersByID
                ) else { break }
                let evictedID = direction.summons[evict].memberID
                direction.summons.remove(at: evict)
                closes.remove(at: evict)
                seen.remove(evictedID)
                deficit -= 1
            }
            guard direction.summons.count + additions.count <= cap else { continue }
            for summon in additions {
                direction.summons.append(summon)
                closes.append([])
                seen.insert(summon.memberID)
            }
            addedTitles.append(target.title)
            if direction.summons.count >= cap { break }
        }
        direction.converged = false
        if !addedTitles.isEmpty {
            let note = "R\(round) 检测到「\(addedTitles.joined(separator: "；"))」尚未完成交叉质询，已安排双方质询与正面回应（实际闭环以发言结果为准）。"
            direction.hostNote = direction.hostNote.map { "\($0) \(note)" } ?? note
        }
        return ChallengeClosurePlan(
            direction: direction,
            closesBySummonIndex: closes,
            forcedChallengeIDs: plan.forcedChallengeIDs
        )
    }

    /// 只认质询轮（R1+ 或追问阶段）里针对该分歧、双方「实际成功」的「质询 + 正面回应」发言。
    /// 初轮独立分析、调度标签、指令文本以及无关轮次的发言都不算交叉质询证据。
    nonisolated private static func debatedDisagreementIDs(
        disagreements: [Disagreement],
        turns: [Turn]
    ) -> Set<UUID> {
        let interactiveTurns = turns.filter {
            $0.status == .succeeded
                && ($0.roundIndex > 0 || $0.phase == .followUp)
                && ($0.kind == .challenge || $0.kind == .response)
        }
        guard interactiveTurns.count >= 2 else { return [] }
        var result: Set<UUID> = []
        for item in disagreements {
            let ids = Set(item.positions.map { $0.memberID })
            let related = Set(item.relatedTurnIDs)
            let relevant = interactiveTurns.filter { turn in
                let touchesPosition = ids.contains(turn.memberID)
                    || (turn.targetMemberID.map { ids.contains($0) } ?? false)
                guard touchesPosition else { return false }
                if related.isEmpty { return true }
                return turn.citedTurnIDs.contains { related.contains($0) }
            }
            let challenges = relevant.filter { $0.kind == .challenge }
            let responses = relevant.filter { $0.kind == .response }
            let paired = challenges.contains { challenge in
                responses.contains { response in
                    let reciprocal = response.targetMemberID == challenge.memberID
                        && challenge.targetMemberID == response.memberID
                    return reciprocal || response.citedTurnIDs.contains(challenge.id)
                }
            }
            if paired { result.insert(item.id) }
        }
        return result
    }

    nonisolated private static func markDebatedDisagreements(_ state: inout OrchestrationState) {
        state.debatedDisagreementIDs = Self.debatedDisagreementIDs(
            disagreements: state.disagreements,
            turns: state.turns
        )
    }

    /// 基于「真实发言内容」维护未闭环质疑。
    /// 调度标签不再单独制造质疑；闭环只认显式 [T短ID] 引用、回应对象姓名或引用发言，不认调度直通车。
    /// 「充分闭环」策略：.specific 需指定被质疑者正面回应；.multiple 需累计覆盖 requiredResponders 中至少
    /// max(2, (count+1)/2) 人；.all 需累计至少 3 名不同成员显式回应，避免一条泛泛表态关闭 16 条全体质疑。
    nonisolated private static func reconcilePendingChallenges(
        _ pending: inout [PendingChallenge],
        resolved: inout [PendingChallenge],
        with outcome: TurnOutcome,
        speechAct: SpeechAct,
        memberNames: [UUID: String],
        memberIDs: [UUID]
    ) {
        let turn = outcome.turn
        guard turn.status == .succeeded else { return }
        let head = String(turn.content.prefix(110))
        let headHasChallenge = ["质询", "质疑", "反向质询", "补充质询"].contains { head.contains($0) }
        let headHasResponse = ["正面回应", "承认", "澄清"].contains { head.contains($0) }
        let isChallenge = speechAct.intent == .challenge
            || (speechAct.intent == .mixed && headHasChallenge && !headHasResponse)
        let isResponse = speechAct.intent == .response || speechAct.intent == .mixed
            || speechAct.intent == .conclusionUpdate
            || (turn.kind == .response && speechAct.intent != .challenge)

        if isChallenge, !pending.contains(where: { $0.turnID == turn.id }) {
            var targets = Set(speechAct.mentionedMemberIDs)
            if let scheduled = turn.targetMemberID { targets.insert(scheduled) }
            if speechAct.targetScope == .all {
                targets = Set(memberIDs)
            }
            targets.remove(turn.memberID)
            let orderedTargets = memberIDs.filter { targets.contains($0) }
            var requiredTargets = orderedTargets
            if speechAct.targetScope != .all, requiredTargets.isEmpty,
               let scheduled = turn.targetMemberID, scheduled != turn.memberID {
                requiredTargets = [scheduled]
            }
            let requiredResponders: Set<UUID> = speechAct.targetScope == .all
                ? Set(memberIDs).subtracting([turn.memberID])
                : Set(requiredTargets)
            let targetName: String
            if speechAct.targetScope == .all {
                targetName = "全体成员"
            } else if orderedTargets.count >= 2 {
                targetName = orderedTargets.compactMap { memberNames[$0] }.joined(separator: "、")
            } else {
                targetName = orderedTargets.first.flatMap { memberNames[$0] } ?? "全场共识"
            }
            pending.append(PendingChallenge(
                turnID: turn.id,
                roundIndex: turn.roundIndex,
                challengerID: turn.memberID,
                challengerName: turn.memberName,
                targetMemberID: turn.targetMemberID,
                targetMemberIDs: orderedTargets,
                requiredResponders: requiredResponders,
                targetScope: speechAct.targetScope,
                targetName: targetName,
                excerpt: cleanExcerpt(turn.content, limit: 140)
            ))
        }

        guard isResponse else { return }
        var index = 0
        while index < pending.count {
            let challenge = pending[index]
            // 不能把质疑者自己的「承认/澄清」算作对他人质疑的闭环
            guard turn.memberID != challenge.challengerID else { index += 1; continue }
            let targetedByScope = challenge.requiredResponders.contains(turn.memberID)
                || challenge.targetMemberID == turn.memberID
            // 只保留真实内容证据，删除 outcome.closesChallengeIDs 与 turn.targetMemberID == challengerID 两个调度直通车
            let explicitlyAddressed = speechAct.addressedChallengeIDs.contains(challenge.turnID)
                || speechAct.referencedTurnIDs.contains(challenge.turnID)
                || speechAct.addressedChallengerIDs.contains(challenge.challengerID)
                || turn.citedTurnIDs.contains(challenge.turnID)

            if explicitlyAddressed && targetedByScope {
                var updated = challenge
                updated.respondedByMemberIDs.insert(turn.memberID)
                let isFullyClosed: Bool
                switch challenge.targetScope {
                case .specific:
                    isFullyClosed = challenge.requiredResponders.contains(turn.memberID)
                case .multiple:
                    let threshold = max(2, (challenge.requiredResponders.count + 1) / 2)
                    let covered = challenge.requiredResponders.intersection(updated.respondedByMemberIDs).count
                    isFullyClosed = covered >= threshold
                case .all:
                    isFullyClosed = updated.respondedByMemberIDs.count >= 3
                case .unspecified:
                    isFullyClosed = true
                }
                if isFullyClosed {
                    resolved.append(updated)
                    pending.remove(at: index)
                } else {
                    pending[index] = updated
                    index += 1
                }
            } else {
                index += 1
            }
        }
    }

    nonisolated private static func challengePriority(
        _ challenge: PendingChallenge,
        disagreements: [Disagreement]
    ) -> Int {
        for item in disagreements where item.relatedTurnIDs.contains(challenge.turnID) {
            return severityRank(item.severity)
        }
        for item in disagreements
        where item.positions.contains(where: { $0.memberID == challenge.challengerID })
            && item.positions.contains(where: { challenge.targetMemberIDs.contains($0.memberID) }) {
            return severityRank(item.severity)
        }
        return 2
    }

    nonisolated private static func formatUnresolvedChallenges(
        _ challenges: [PendingChallenge],
        limit: Int = 50
    ) -> String {
        challenges.prefix(limit).map { formatUnresolvedChallengeLine($0) }.joined(separator: "\n")
    }

    private static func formatUnresolvedChallengeLine(_ challenge: PendingChallenge) -> String {
        let status: String
        if let reason = challenge.blockedReason {
            status = "（阻断：\(reason)，非回避）"
        } else if challenge.forcedAttempts > 0 {
            status = "（已补位 \(challenge.forcedAttempts) 次，仍未闭环）"
        } else {
            status = "（尚未得到正面回应）"
        }
        let scope = challenge.targetScope == .all ? "［对全体］"
            : (challenge.targetScope == .multiple ? "［多方］" : "")
        return "- [T\(DateFormatting.shortID(challenge.turnID))] R\(challenge.roundIndex)\(scope) "
            + "\(challenge.challengerName) → \(challenge.targetName)：\(challenge.excerpt)\(status)"
    }

    /// 按优先级与最新轮次排序，按条目边界截断，宁可少放一条也不截断半个 [T短ID]
    nonisolated private static func compactUnresolvedChallenges(
        _ challenges: [PendingChallenge],
        disagreements: [Disagreement],
        maxChars: Int
    ) -> String {
        let sorted = challenges.sorted { lhs, rhs in
            let lp = challengePriority(lhs, disagreements: disagreements)
            let rp = challengePriority(rhs, disagreements: disagreements)
            if lp != rp { return lp > rp }
            if lhs.roundIndex != rhs.roundIndex { return lhs.roundIndex > rhs.roundIndex }
            return lhs.turnID.uuidString < rhs.turnID.uuidString
        }
        var lines: [String] = []
        var used = 0
        for challenge in sorted {
            let line = formatUnresolvedChallengeLine(challenge)
            if used + line.count + 1 > maxChars { continue }
            lines.append(line)
            used += line.count + 1
        }
        return lines.isEmpty ? "（无未回应的质疑）" : lines.joined(separator: "\n")
    }

    /// 按行（条目）边界截断，避免把 [Txxxxxx] 从中间切开
    nonisolated private static func entryBoundedPrefix(_ text: String, maxChars: Int) -> String {
        if text.count <= maxChars { return text }
        var result = ""
        for line in text.components(separatedBy: "\n") {
            let candidate = result.isEmpty ? line : result + "\n" + line
            if candidate.count > maxChars { break }
            result = candidate
        }
        return result.isEmpty ? String(text.prefix(maxChars)) : result
    }

    // MARK: - Summary Fallback

    nonisolated private static func isUsableSummary(_ result: StructuredResult) -> Bool {
        guard result.parseStrategy == .strictJSON || result.parseStrategy == .fencedJSON
                || result.parseStrategy == .balancedBraceJSON || result.parseStrategy == .repairedJSON
                || result.parseStrategy == .sectionFallback else {
            return false
        }
        let conclusion = result.finalConclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !conclusion.isEmpty,
              !conclusion.contains("主持人未给出单一结论"),
              !conclusion.contains("请查看分项内容"),
              !conclusion.contains("主持人汇总服务暂未返回可解析内容") else { return false }
        // 5 项字段中至少 3 项有实质内容即可采信；空数组在落盘前按如实口径补齐，
        // 避免主持人如实输出「无共识」时被整包判失败并退回本地汇总。
        let filled = [result.consensus, result.keyDisagreements, result.reasoningBasis,
                      result.risksAndOpenQuestions].filter { !$0.isEmpty }.count
        return filled >= 3 && StructuredResultParser.isCredibleSummary(result)
    }

    /// 为主持人 JSON 中留空的数组补一条如实说明，不编造共识或分歧；落盘前统一做面向用户五栏口语化。
    nonisolated private static func normalizeUsableSummary(
        _ result: StructuredResult,
        memberNames: [String]
    ) -> StructuredResult {
        var copy = result
        if copy.consensus.isEmpty {
            copy.consensus = ["本场尚无 ≥2 位成员明确支持的共同判断（独立初轮判断不计入共识）；代表性立场见「推理依据」。"]
        }
        if copy.keyDisagreements.isEmpty { copy.keyDisagreements = ["本场未识别到需单列的关键分歧。"] }
        if copy.reasoningBasis.isEmpty { copy.reasoningBasis = ["主持人汇总未单列可检验依据，详见「全部发言」。"] }
        if copy.risksAndOpenQuestions.isEmpty { copy.risksAndOpenQuestions = ["主持人汇总未单列风险项，详见「质疑闭环账本」。"] }
        return PlainLanguageNormalizer.normalize(copy, memberNames: memberNames)
    }

    nonisolated private static func buildSummaryUserPrompt(
        question: String,
        followUpText: String,
        failedSummary: String,
        transcript: String,
        disagreementsText: String,
        unresolvedText: String,
        priorConclusion: String,
        closureStats: String,
        compact: Bool,
        markdownSections: Bool = false
    ) -> String {
        // 第 4 次 Markdown 降级：正向极简提示词，只给原始问题、最近发言节选与五个标题，
        // 不传 closureStats / priorConclusion / unresolvedBlock / 增量合并 / 质疑聚合等诱发思维链的元指令。
        if markdownSections {
            return """
            原始问题：\(question)
            最近发言节选：
            \(entryBoundedPrefix(transcript, maxChars: 1200))
            ## 最终结论
            ## 主要共识
            ## 关键分歧
            ## 推理依据
            ## 风险与待确认事项
            每节 1–2 条，每条一句话，直接开始
            """
        }
        let disagreementBlock = compact ? entryBoundedPrefix(disagreementsText, maxChars: 1000) : disagreementsText
        let unresolvedBlock = compact ? entryBoundedPrefix(unresolvedText, maxChars: 1000) : unresolvedText
        let priorBlock = priorConclusion.isEmpty
            ? "（本场尚无上一版结论，请按首次汇总输出）"
            : priorConclusion
        let followUpBlock = followUpText.isEmpty ? "" : "\n\n用户本次追问 / 指令：\(followUpText)\n"
        let failedBlock = failedSummary.isEmpty ? "" : "\n\n以下成员未能发言，不得替他们编造观点，仅可在风险项中说明代表性受限：\n\(failedSummary)\n"
        return """
        原始问题：\(question)\(followUpBlock)\(failedBlock)

        以下为内部核对信息（仅供你判断来源与冲突，严禁写进输出）：
        上一版结论（只作背景，不得复述成维持/新增清单）：
        \(priorBlock)

        质疑闭环统计：\(closureStats)

        已识别分歧：
        \(disagreementBlock)

        未被回应的质疑清单（按主题聚合成最多 2 条写入 keyDisagreements 或 risksAndOpenQuestions，
        写明双方立场与是否已得到正面回应，不写统计数字与编号，不得假装已解决）：
        \(unresolvedBlock)

        全部发言记录（首轮 + 结论变化句 + 最近轮，节选）：
        \(transcript)

        请严格按系统提示中的 5 项 JSON Schema 输出一个完整闭合的对象，不要解释文字；
        5 项一律用普通人看得懂的大白话，每条一句话，禁止编号、轮次、闭环统计、版本流水账与未解释术语。
        """
    }

    /// 取「②」之前的核心判断段（去 Markdown，最多 160 字），避免长推理正文稀释主题聚类
    nonisolated private static func coreJudgement(of content: String) -> String {
        let cleaned = content.replacingOccurrences(of: "**", with: "")
        let beforeSecond = cleaned.components(separatedBy: "②").first ?? cleaned
        return String(beforeSecond.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }

    /// 当言语行为分类未能抽出反面情形时，直接从初轮「③最担心的反面情形」小节做确定性兜底，
    /// 避免风险栏只剩「主持人汇总服务暂不可用」这类无信息占位句。
    nonisolated private static func fallbackSelfRiskLines(from initial: [Turn]) -> [String] {
        let markers = ["③最担心", "最担心的反面情形", "最担心的一个反面情形", "我担心", "我最怕", "反面情形：", "反面情形:"]
        let quoted = ["你自己列出", "你自列", "你列出的", "对方列出", "其自列", "其最担心",
                      "其所担心", "他最担心", "我将其升格", "而非作为反面情形", "恰自证我论",
                      "其反面情形", "上述反面情形", "该反面情形"]
        var lines: [String] = []
        for turn in initial {
            for rawLine in turn.content.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "**", with: "")
                guard markers.contains(where: { line.contains($0) }),
                      !quoted.contains(where: { line.contains($0) }) else { continue }
                var body = line
                if let colon = body.firstIndex(of: "：") {
                    let head = String(body[..<colon])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩ ：:"))
                    if head.contains("最担心") || head.contains("反面情形") {
                        body = String(body[body.index(after: colon)...])
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                body = body.trimmingCharacters(in: CharacterSet(charactersIn: "①②③④⑤⑥⑦⑧⑨⑩ ：:"))
                if let dot = body.firstIndex(of: "。") { body = String(body[..<dot]) }
                // 纯标题行（无冒号正文）不入风险栏
                let pureTitles = ["最担心的反面情形", "最担心的一个反面情形", "最担心的反面", "最担心", "反面情形", "我担心"]
                guard body.count >= 8, !pureTitles.contains(body) else { continue }
                let entry = "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R0) 反面情形：\(cleanExcerpt(body, limit: 100))"
                if !lines.contains(entry) { lines.append(entry) }
                if lines.count >= 4 { return lines }
            }
        }
        return lines
    }

    /// 所有模型尝试均失败或解析为空时的本地确定性汇总：严格按「识别出的言语行为」分类，不把单方初轮判断冒充共识，
    /// 不按字数取最长发言当推理依据，质疑/回应/结论变化数量全部取自真实发言。
    nonisolated private static func buildLocalSummary(
        question: String,
        turns: [Turn],
        disagreements: [Disagreement],
        unresolvedChallenges: [PendingChallenge],
        resolvedChallenges: [PendingChallenge],
        speechActs: [UUID: SpeechAct],
        failedMemberIDs: Set<UUID>,
        debatedDisagreementIDs: Set<UUID>,
        participants: [Member],
        priorResult: StructuredResult?,
        updateSinceRound: Int,
        diagnostics: [String] = [],
        rawText: String
    ) -> StructuredResult {
        let succeeded = turns.filter {
            $0.status == .succeeded && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let initial = succeeded.filter { $0.roundIndex == 0 }
        // 共识：按核心判断段的主题簇与字面相似度聚类；主轴两端对立立场保留为代表性立场，不当作共识归并。
        // 无 ≥2 人支持时才如实输出「尚无共同判断」。
        let initialCores = Dictionary(uniqueKeysWithValues: initial.map { ($0.id, coreJudgement(of: $0.content)) })
        var consensusGroups: [[Turn]] = []
        var clustered: Set<UUID> = []
        var representative: [Turn] = []
        for turn in initial {
            let core = initialCores[turn.id] ?? coreJudgement(of: turn.content)
            if DisagreementHeuristic.isAxisAnchored(core) {
                clustered.insert(turn.id)
                representative.append(turn)
                continue
            }
            guard !clustered.contains(turn.id) else { continue }
            let group = initial.filter { candidate in
                guard !clustered.contains(candidate.id),
                      let candidateCore = initialCores[candidate.id],
                      !DisagreementHeuristic.isAxisAnchored(candidateCore) else { return false }
                return DisagreementHeuristic.topicOverlap(core, candidateCore) >= 2
                    || DisagreementHeuristic.claimSimilarity(core, candidateCore) >= 0.28
            }
            group.forEach { clustered.insert($0.id) }
            if group.count >= 2 {
                consensusGroups.append(group)
            } else {
                representative.append(turn)
            }
        }
        // 二次归并：非主轴对立的孤立初轮判断，若与既有主题方向共享至少 1 个主题簇则并入该组
        var remainingRepresentative: [Turn] = []
        for turn in representative {
            let core = initialCores[turn.id] ?? coreJudgement(of: turn.content)
            if !DisagreementHeuristic.isAxisAnchored(core),
               let groupIndex = consensusGroups.firstIndex(where: { group in
                   group.contains { member in
                       let memberCore = initialCores[member.id] ?? coreJudgement(of: member.content)
                       return DisagreementHeuristic.topicOverlap(core, memberCore) >= 1
                   }
               }) {
                consensusGroups[groupIndex].append(turn)
                clustered.insert(turn.id)
            } else {
                remainingRepresentative.append(turn)
            }
        }
        representative = remainingRepresentative
        let consensusMemberIDs = Set(consensusGroups.flatMap { $0.map { $0.id } })
        let consensus = consensusGroups.map { group -> String in
            let example = group[0]
            let roster = group.dropFirst().prefix(5).map { $0.memberName }
                .joined(separator: "、")
            let more = group.count > 6 ? "等 \(group.count) 位成员" : "共 \(group.count) 位成员"
            let core = initialCores[example.id] ?? coreJudgement(of: example.content)
            // 示例立场必须归属到具体成员，避免把单方初轮判断冒充全员共同结论；
            // 成员名单不超过 5 人，避免长名单淹没共识本身。
            return "主题层面共同指向（\(roster)\(more)）；示例立场 [T\(DateFormatting.shortID(example.id))] \(example.memberName)：\(cleanExcerpt(core, limit: 80))（独立初轮判断不等于具体仓位共识）"
        }
        let consensusLines: [String] = consensus.isEmpty
            ? (initial.isEmpty
                ? ["本场暂无可用发言，无法归纳共识。"]
                : ["本场尚无 ≥2 位成员明确支持的共同判断（独立初轮判断不计入共识）；代表性立场见「推理依据」。"])
            : consensus

        // 关键分歧：未闭环质疑按主题聚合（最多 2 条），再列已识别分歧（概念簇语义去重，最多 3 条）
        var disagreementLines: [String] = []
        for challenge in unresolvedChallenges.sorted(by: { $0.roundIndex > $1.roundIndex }).prefix(2) {
            let tag = challenge.targetScope == .all ? "［对全体］"
                : (challenge.targetScope == .multiple ? "［多方］" : "")
            let line = "【未闭环质疑 R\(challenge.roundIndex)\(tag)】"
                + "[T\(DateFormatting.shortID(challenge.turnID))] \(challenge.challengerName) → \(challenge.targetName)："
                + cleanExcerpt(challenge.excerpt, limit: 120)
            if !disagreementLines.contains(where: { DisagreementHeuristic.isSameAxis($0, line) }) {
                disagreementLines.append(line)
            }
        }
        for item in disagreements where disagreementLines.count < 5 {
            let status = debatedDisagreementIDs.contains(item.id) ? "已交叉质询" : "待交叉质询"
            let line = "【\(status)】\(item.title)：\(cleanExcerpt(item.detail, limit: 120))"
            if !disagreementLines.contains(where: { DisagreementHeuristic.isSameAxis($0, line) }) {
                disagreementLines.append(line)
            }
        }
        if disagreementLines.isEmpty { disagreementLines.append("本场未识别到明确分歧。") }

        // 推理依据：按规范主轴两端覆盖 + 可检验判据数量选取代表性立场，绝不以字数作为排序键
        var representativePicks: [Turn] = []
        var pickedIDs: Set<UUID> = []
        func bestPick(from pool: [Turn], terms: [String], excluding picked: Set<UUID>, allowConsensus: Bool) -> Turn? {
            let blocked = allowConsensus ? picked : picked.union(consensusMemberIDs)
            let indexed = pool.enumerated().filter { _, turn in
                !blocked.contains(turn.id)
                    && terms.contains { term in
                        turn.content.contains(term) || (initialCores[turn.id] ?? "").contains(term)
                    }
            }
            return indexed.sorted { lhs, rhs in
                let lhsEvidence = speechActs[lhs.element.id]?.evidencePoints.count ?? 0
                let rhsEvidence = speechActs[rhs.element.id]?.evidencePoints.count ?? 0
                return lhsEvidence == rhsEvidence ? lhs.offset < rhs.offset : lhsEvidence > rhsEvidence
            }.first?.element
        }
        // 主轴从本场已识别分歧动态判定，避免上一场「平台 vs 垂直」词表错配本场「基础设施 vs 应用层」。
        let primaryAxisText = disagreements.map { "\($0.title) \($0.detail)" }.joined(separator: " ")
        let axisPairs: [[String]] = DisagreementHeuristic.axisIDs(primaryAxisText)
            .contains("infrastructure-vs-application")
            ? [DisagreementHeuristic.infrastructureAxisTerms, DisagreementHeuristic.applicationAxisTerms]
            : [DisagreementHeuristic.platformAxisTerms, DisagreementHeuristic.verticalAxisTerms]
        for terms in axisPairs {
            guard representativePicks.count < 2 else { break }
            guard let pick = bestPick(from: representative, terms: terms, excluding: pickedIDs, allowConsensus: false)
                ?? bestPick(from: initial, terms: terms, excluding: pickedIDs, allowConsensus: consensusMemberIDs.isEmpty) else { continue }
            representativePicks.append(pick)
            pickedIDs.insert(pick.id)
        }
        if representativePicks.count < 2 {
            // 已有主轴分歧时只在主轴锚定的代表性立场中补齐，避免选到无关赛道（如预防医学）的发言；
            // 同时排除已归入「主要共识」的成员，避免同一人既在共识又在「非共识代表性立场」。
            let fallbackBase = disagreements.isEmpty ? (representative + initial) : representative
            let fallbackPool = fallbackBase.enumerated().filter { !pickedIDs.contains($0.element.id) }
            let nonConsensusPool = fallbackPool.filter { !consensusMemberIDs.contains($0.element.id) }
            let chosenPool = nonConsensusPool.isEmpty ? fallbackPool : nonConsensusPool
            for entry in chosenPool.sorted(by: { lhs, rhs in
                let lhsEvidence = speechActs[lhs.element.id]?.evidencePoints.count ?? 0
                let rhsEvidence = speechActs[rhs.element.id]?.evidencePoints.count ?? 0
                return lhsEvidence == rhsEvidence ? lhs.offset < rhs.offset : lhsEvidence > rhsEvidence
            }) where representativePicks.count < 2 {
                representativePicks.append(entry.element)
                pickedIDs.insert(entry.element.id)
            }
        }
        var basisLines: [String] = []
        for turn in representativePicks {
            basisLines.append("[T\(DateFormatting.shortID(turn.id))] 初轮代表性立场（非共识，\(turn.memberName)）：\(cleanExcerpt(turn.content, limit: 110))")
        }
        var evidencePerMember: [UUID: Int] = [:]
        for turn in succeeded.reversed() {
            guard let act = speechActs[turn.id] else { continue }
            for point in act.evidencePoints {
                // 排除「（承认+澄清）：接受三层各自宣告」这类收敛表态，只保留可检验判据与证据句
                let isExplicitEvidence = ["可检验", "判据", "检验", "证伪", "回测", "领先指标", "观测时点", "检验标准"]
                    .contains { point.contains($0) }
                guard isExplicitEvidence, (evidencePerMember[turn.id] ?? 0) < 2 else { continue }
                let line = "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex))：\(cleanExcerpt(point, limit: 110))"
                if !basisLines.contains(line) {
                    basisLines.append(line)
                    evidencePerMember[turn.id, default: 0] += 1
                }
                if basisLines.count >= 5 { break }
            }
            if basisLines.count >= 5 { break }
        }
        if basisLines.isEmpty {
            basisLines = succeeded.filter { $0.content.contains("可检验") || $0.content.contains("判据") }
                .suffix(4).map { "[\(DateFormatting.shortID($0.id))] \($0.memberName)(R\($0.roundIndex))：\(cleanExcerpt($0.content, limit: 110))" }
        }
        if basisLines.isEmpty { basisLines.append("本场暂无可用于推理依据的成功发言。") }

        // 风险与待确认：未闭环质疑清单（指向关键分歧，不重复粘贴全文）+ 成员反面情形 + 失败成员
        var riskLines: [String] = []
        if !unresolvedChallenges.isEmpty {
            let refs = unresolvedChallenges.prefix(4).map {
                "R\($0.roundIndex) [T\(DateFormatting.shortID($0.turnID))] \($0.challengerName)→\($0.targetName)"
            }.joined(separator: "；")
            riskLines.append("未闭环质疑 \(unresolvedChallenges.count) 条（详见「关键分歧」）：\(refs)。")
        }
        for turn in succeeded.reversed() where riskLines.count < 5 {
            guard let act = speechActs[turn.id] else { continue }
            for point in act.riskPoints {
                let line = "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)) 反面情形：\(cleanExcerpt(point, limit: 100))"
                if !riskLines.contains(line) { riskLines.append(line) }
                if riskLines.count >= 5 { break }
            }
        }
        let failedNames = participants.filter { failedMemberIDs.contains($0.id) }.map { $0.name }
        if !failedNames.isEmpty {
            riskLines.append("发言失败成员（代表性受限，非回避）：\(failedNames.joined(separator: "、"))")
        }
        if riskLines.isEmpty {
            riskLines.append(contentsOf: fallbackSelfRiskLines(from: initial))
        }
        if riskLines.isEmpty {
            for item in disagreements where item.detail.contains("未闭环") || item.detail.contains("尚未") {
                riskLines.append("【待确认】\(item.title)：\(cleanExcerpt(item.detail, limit: 100))")
                if riskLines.count >= 3 { break }
            }
        }
        if riskLines.isEmpty {
            riskLines.append("主持人汇总服务暂不可用，以上条目仅基于实际发言与分歧记录，建议人工复核未决问题。")
        }

        // 最终结论：三段大白话（直接回答 / 第一步 / 还不确定），不拼元统计与版本流水账
        let axisTitle = disagreements.first(where: { debatedDisagreementIDs.contains($0.id) })?.title
            ?? disagreements.first?.title
        let conclusion: String
        if let priorResult {
            let priorHead = PlainLanguageNormalizer.stripInternalMarkers(
                PlainLanguageNormalizer.applyGlossary(Self.corePriorConclusion(priorResult.finalConclusion))
            )
            let firstStep = PlainLanguageNormalizer.stripInternalMarkers(
                PlainLanguageNormalizer.applyGlossary(
                    consensusLines.first(where: { $0.contains("0-3月") || $0.contains("先") || $0.contains("第一步") })
                        ?? basisLines.first ?? ""
                )
            )
            let stepLine = firstStep.isEmpty ? "本场成员尚未形成一致的第一步" : "可以先从这件事做起：\(firstStep)"
            let openLine = PlainLanguageNormalizer.qualitativeOpenQuestion(from: riskLines)
                ?? "还不确定的是：仍有待验证的前提，需自己用真实数据校准。"
            conclusion = [
                "围绕本场分歧，主要判断仍是「\(priorHead)」",
                stepLine,
                openLine
            ].joined(separator: "\n\n")
        } else {
            let firstConsensus = consensusLines.first.map {
                PlainLanguageNormalizer.stripInternalMarkers(PlainLanguageNormalizer.applyGlossary($0))
            } ?? "本场成员尚未形成明确共识"
            let focus = axisTitle.map { "争论焦点是「\(PlainLanguageNormalizer.stripInternalMarkers($0))」" }
                ?? "争论焦点见「关键分歧」"
            let openLine = PlainLanguageNormalizer.qualitativeOpenQuestion(from: riskLines)
                ?? "还不确定的是：仍有待验证的前提，需自己用真实数据校准。"
            conclusion = [
                "大家比较一致的看法是：\(firstConsensus)",
                focus,
                "可以先从最容易验证的一步开始；\(openLine)"
            ].joined(separator: "\n\n")
        }

        let result = StructuredResult(
            finalConclusion: conclusion,
            consensus: consensusLines,
            keyDisagreements: disagreementLines,
            reasoningBasis: basisLines,
            risksAndOpenQuestions: riskLines,
            confidence: nil,
            rawText: rawText,
            parseStrategy: .localDeterministic
        )
        let normalized = PlainLanguageNormalizer.normalize(
            result,
            memberNames: participants.map { $0.name }
        )
        var copy = normalized
        // 哨兵字段保持不变：诊断与解析仍依赖归一化前的 rawText 负载结构
        copy.rawText = localSummaryRawText(result, diagnostics: diagnostics, fallback: rawText)
        return copy
    }

    /// 剥离上一版结论中已有的「相对上一版「…」：」包装，避免多轮追问层层嵌套并把句子截断在半腰。
    nonisolated private static func corePriorConclusion(_ text: String) -> String {
        var current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<5 {
            guard current.hasPrefix("相对上一版「"),
                  let end = current.range(of: "」：") else { break }
            let innerStart = current.index(current.startIndex, offsetBy: "相对上一版「".count)
            current = String(current[innerStart..<end.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 兼容历史脏数据中「相对上一版「…」」未闭合的嵌套前缀
        while current.hasPrefix("相对上一版「") {
            current = String(current.dropFirst("相对上一版「".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while current.hasSuffix("」") {
            current = String(current.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if current.hasPrefix("首次汇总"), let colon = current.range(of: "：") {
            current = String(current[colon.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 按完整分句截取，最多 90 字，避免硬截断在半个词上
        let maxChars = 90
        var head = String(current.prefix(maxChars))
        for delimiter in ["。", "；", "！", "？"] {
            if let cut = head.range(of: delimiter, options: .backwards),
               cut.lowerBound > head.startIndex {
                return String(head[..<cut.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        for delimiter in ["，", "、", "："] {
            if let cut = head.range(of: delimiter, options: .backwards),
               cut.lowerBound > head.startIndex {
                return String(head[..<cut.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
            }
        }
        if current.count > maxChars { head.append("…") }
        return head.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 按完整句截断中文（句末标点优先，其次逗号/顿号/冒号），绝不把半句塞进提示词
    nonisolated private static func sentenceBoundedPrefix(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        for delimiter in ["。", "；", "！", "？"] {
            if let cut = head.range(of: delimiter, options: .backwards),
               cut.lowerBound > head.startIndex {
                return String(text[..<cut.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        for delimiter in ["，", "、", "："] {
            if let cut = head.range(of: delimiter, options: .backwards),
               cut.lowerBound > head.startIndex {
                return String(text[..<cut.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return String(text[..<head.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 清除 Markdown 标记并按完整句截断，避免导出/界面出现「**①核心判断**」与半句「…」
    nonisolated private static func cleanExcerpt(_ text: String, limit: Int) -> String {
        var cleaned = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("…") || cleaned.hasSuffix("...") {
            cleaned = String(cleaned.dropLast(cleaned.hasSuffix("...") ? 3 : 1))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard cleaned.count > limit else { return cleaned }
        let head = String(cleaned.prefix(limit))
        for delimiter in ["。", "；", "！", "？"] {
            if let cut = head.range(of: delimiter, options: .backwards),
               cut.lowerBound > head.startIndex {
                return String(cleaned[..<cut.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return head.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 将本地汇总序列化为 5 项 JSON 并带本地汇总哨兵，保证「重新解析原文」不会被误标为「严格 JSON」
    nonisolated private static func localSummaryRawText(
        _ result: StructuredResult,
        diagnostics: [String],
        fallback: String
    ) -> String {
        var payload: [String: Any] = [
            "__cabinetLocalSummary": true,
            "finalConclusion": result.finalConclusion,
            "consensus": result.consensus,
            "keyDisagreements": result.keyDisagreements,
            "reasoningBasis": result.reasoningBasis,
            "risksAndOpenQuestions": result.risksAndOpenQuestions
        ]
        if !diagnostics.isEmpty { payload["__summaryDiagnostics"] = diagnostics.joined(separator: "；") }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return fallback.isEmpty ? result.finalConclusion : fallback
        }
        return text
    }

    // MARK: - Direction Validation

    private func validateDirection(
        _ direction: HostDirection,
        eligibleMembers: [Member],
        host: Member,
        turns: [Turn],
        round: Int,
        sessionID: UUID,
        config: DiscussionConfig,
        summonCount: [UUID: Int],
        lastRole: [UUID: SummonMode],
        failedMemberIDs: Set<UUID>
    ) -> HostDirection {
        let idSet = Set(eligibleMembers.map { $0.id })
        let orderedMembers = Dictionary(
            eligibleMembers.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var seen = Set<String>()
        var validSummons: [Summon] = []
        for summon in direction.summons {
            guard idSet.contains(summon.memberID) else { continue }
            if summon.memberID == host.id && !config.allowHostSelfSummon { continue }
            if let target = summon.targetMemberID {
                guard idSet.contains(target), target != summon.memberID else { continue }
                if target == host.id && !config.allowHostSelfSummon { continue }
            }
            let key = "\(summon.memberID)|\(summon.mode.rawValue)|\(summon.targetMemberID?.uuidString ?? "")"
            guard !seen.insert(key).inserted else { continue }
            validSummons.append(summon)
        }

        let cap = min(config.maxSummonsPerRound, max(1, eligibleMembers.count - (config.allowHostSelfSummon ? 0 : 1)))
        validSummons.sort { lhs, rhs in
            let ls = summonScore(lhs, direction: direction, summonCount: summonCount,
                                 lastRole: lastRole, failedMemberIDs: failedMemberIDs, members: orderedMembers)
            let rs = summonScore(rhs, direction: direction, summonCount: summonCount,
                                 lastRole: lastRole, failedMemberIDs: failedMemberIDs, members: orderedMembers)
            if ls.severity != rs.severity { return ls.severity > rs.severity }
            if ls.invocations != rs.invocations { return ls.invocations > rs.invocations }
            if ls.notFailed != rs.notFailed { return ls.notFailed > rs.notFailed }
            if ls.roleFresh != rs.roleFresh { return ls.roleFresh > rs.roleFresh }
            if ls.priority != rs.priority { return ls.priority > rs.priority }
            return lhs.memberID.uuidString < rhs.memberID.uuidString
        }
        validSummons = Array(validSummons.prefix(cap))

        let cleanDirection = HostDirection(
            disagreements: direction.disagreements,
            summons: validSummons,
            converged: direction.converged,
            hostNote: direction.hostNote
        )
        return cleanDirection
    }

    nonisolated private static func makeDisagreements(
        from drafts: [DisagreementDraft],
        round: Int,
        sessionID: UUID,
        turns: [Turn],
        eligibleMembers: [Member]
    ) -> [Disagreement] {
        let idSet = Set(eligibleMembers.map { $0.id })
        let turnIDSet = Set(turns.map { $0.id })
        return drafts.map { draft in
            Disagreement(
                id: UUID(),
                sessionID: sessionID,
                roundIndex: round,
                title: draft.title,
                detail: draft.detail,
                positions: draft.positions.filter { idSet.contains($0.memberID) },
                relatedTurnIDs: draft.relatedTurnIDs.filter { turnIDSet.contains($0) },
                severity: draft.severity
            )
        }
    }

    private func summonScore(
        _ summon: Summon,
        direction: HostDirection,
        summonCount: [UUID: Int],
        lastRole: [UUID: SummonMode],
        failedMemberIDs: Set<UUID>,
        members: [UUID: Member]
    ) -> (severity: Int, invocations: Int, notFailed: Int, roleFresh: Int, priority: Int) {
        let index = summon.aboutDisagreementIndex ?? -1
        let severity = direction.disagreements.indices.contains(index)
            ? Self.severityRank(direction.disagreements[index].severity)
            : 0
        let invocations = -(summonCount[summon.memberID] ?? 0)
        let notFailed = failedMemberIDs.contains(summon.memberID) ? 0 : 1
        let roleFresh = (lastRole[summon.memberID] == summon.mode) ? 0 : 1
        let priority = members[summon.memberID]?.sortOrder ?? 0
        return (severity, invocations, notFailed, roleFresh, priority)
    }

    private func parseDirection(
        _ text: String,
        members: [Member] = [],
        turns: [Turn] = [],
        host: Member? = nil,
        allowHostSelfSummon: Bool = false
    ) -> HostDirection? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenced = JSONRepair.fencedJSON(from: text) ?? ""
        let balanced = JSONRepair.balancedBraceJSON(from: text) ?? ""
        let truncated = JSONRepair.closeTruncatedJSON(from: fenced.isEmpty ? balanced : fenced) ?? ""
        let candidates = [
            trimmed,
            fenced,
            balanced,
            truncated,
            JSONRepair.repaired(balanced.isEmpty ? (fenced.isEmpty ? trimmed : fenced) : balanced),
            recoveredDirectionJSON(from: trimmed)
        ]
        for candidate in candidates {
            guard !candidate.isEmpty, let data = candidate.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                  let direction = hostDirection(
                      from: object,
                      members: members,
                      turns: turns,
                      host: host,
                      allowHostSelfSummon: allowHostSelfSummon
                  ) else { continue }
            return direction
        }
        return nil
    }

    /// 逐字段宽松解析：兼容完整 UUID、成员姓名/简称、[T短ID] 指向的作者，避免模型写成名字就整包判失败。
    private func hostDirection(
        from object: [String: Any],
        members: [Member],
        turns: [Turn],
        host: Member?,
        allowHostSelfSummon: Bool
    ) -> HostDirection? {
        let converged = (object["converged"] as? Bool) ?? false
        let hostNote = Self.cleanString(object["hostNote"])
        let allDisagreements: [DisagreementDraft] = (object["disagreements"] as? [Any] ?? []).compactMap { raw in
            guard let item = raw as? [String: Any],
                  let title = Self.cleanString(item["title"]),
                  let detail = Self.cleanString(item["detail"]) else { return nil }
            let severity = DisagreementSeverity(rawValue: Self.cleanString(item["severity"]) ?? "") ?? .medium
            let positions: [DisagreementPosition] = (item["positions"] as? [Any] ?? []).compactMap { rawPos in
                guard let pos = rawPos as? [String: Any],
                      let idText = Self.cleanString(pos["memberID"]),
                      let id = Self.resolveMemberID(idText, members: members, turns: turns) else { return nil }
                return DisagreementPosition(
                    memberID: id,
                    memberName: Self.cleanString(pos["memberName"])
                        ?? members.first(where: { $0.id == id })?.name ?? "",
                    stance: Self.cleanString(pos["stance"]) ?? ""
                )
            }
            let turnIDs: [UUID] = (item["relatedTurnIDs"] as? [Any] ?? []).compactMap { rawID in
                Self.cleanString(rawID).flatMap { Self.resolveTurnID($0, turns: turns) }
            }
            return DisagreementDraft(
                title: title,
                detail: detail,
                positions: positions,
                relatedTurnIDs: turnIDs,
                severity: severity
            )
        }
        // 只接受至少包含 2 名「可被点名」的真实成员的对立立场：
        // 既防止编造 UUID 的假分歧吞掉解析重试，也防止主持人出现在 positions 时生成无法被 validateDirection 通过的空点名。
        let disagreements: [DisagreementDraft] = allDisagreements.compactMap { draft in
            let filtered = draft.positions.filter { pos in
                members.contains(where: { $0.id == pos.memberID })
                    && (allowHostSelfSummon || host == nil || pos.memberID != host!.id)
            }
            guard Set(filtered.map(\.memberID)).count >= 2 else { return nil }
            var copy = draft
            copy.positions = filtered
            return copy
        }
        let summons: [Summon] = (object["summons"] as? [Any] ?? []).compactMap { raw in
            guard let item = raw as? [String: Any],
                  let idText = Self.cleanString(item["memberID"]),
                  let id = Self.resolveMemberID(idText, members: members, turns: turns) else { return nil }
            let mode = SummonMode(rawValue: Self.cleanString(item["mode"]) ?? "") ?? .challenge
            let target = Self.cleanString(item["targetMemberID"])
                .flatMap { Self.resolveMemberID($0, members: members, turns: turns) }
            let index = (item["aboutDisagreementIndex"] as? NSNumber)?.intValue
            return Summon(
                memberID: id,
                mode: mode,
                targetMemberID: target,
                aboutDisagreementIndex: index,
                instruction: Self.cleanString(item["instruction"]) ?? "请围绕分歧明确立场与依据。"
            )
        }
        let validSummons = members.isEmpty ? [] : summons.filter { summon in
            members.contains(where: { $0.id == summon.memberID })
        }
        // 编造 UUID 导致「有分歧、无有效点名」时不得算解析成功，必须进入重试 / 本地兜底
        if !allDisagreements.isEmpty && disagreements.isEmpty && validSummons.isEmpty { return nil }
        guard converged || !disagreements.isEmpty || !validSummons.isEmpty else { return nil }
        return HostDirection(
            disagreements: disagreements,
            summons: validSummons,
            converged: converged,
            hostNote: hostNote
        )
    }

    nonisolated private static func resolveMemberID(_ text: String, members: [Member], turns: [Turn]) -> UUID? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uuid = UUID(uuidString: trimmed), members.contains(where: { $0.id == uuid }) { return uuid }
        if let shortID = turnShortID(from: trimmed),
           let turn = turns.first(where: {
               let candidate = DateFormatting.shortID($0.id).uppercased()
               return candidate == shortID || (shortID.count == 5 && candidate.hasPrefix(shortID))
           }),
           members.contains(where: { $0.id == turn.memberID }) {
            return turn.memberID
        }
        let stripped = trimmed.replacingOccurrences(of: "**", with: "")
        if let exact = members.first(where: { $0.name == stripped || $0.shortName == stripped }) {
            return exact.id
        }
        if let partial = members.first(where: {
            !$0.shortName.isEmpty && (stripped.contains($0.shortName) || $0.name.contains(stripped))
        }) {
            return partial.id
        }
        return nil
    }

    nonisolated private static func resolveTurnID(_ text: String, turns: [Turn]) -> UUID? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uuid = UUID(uuidString: trimmed) { return uuid }
        guard let shortID = turnShortID(from: trimmed) else { return nil }
        return turns.first(where: {
            let candidate = DateFormatting.shortID($0.id).uppercased()
            return candidate == shortID || (shortID.count == 5 && candidate.hasPrefix(shortID))
        })?.id
    }

    nonisolated private static func turnShortID(from text: String) -> String? {
        let pattern = "\\[?T?([0-9A-Fa-f]{5,6})\\]?"
        guard let regex = try? NSRegularExpression(pattern: "^\\s*\(pattern)\\s*$"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range]).uppercased()
    }

    private static func cleanString(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 输出被截断时补全数组与对象括号，尽量恢复可解析片段
    private func recoveredDirectionJSON(from text: String) -> String {
        var output = JSONRepair.repaired(text)
        for key in ["disagreements", "summons"] {
            let opens = output.components(separatedBy: "\"\(key)\"").count - 1
            let closes = output.components(separatedBy: "]").count - 1
            if closes < opens {
                output.append(String(repeating: "]", count: opens - closes))
            }
        }
        let openBraces = output.components(separatedBy: "{").count - 1
        let closeBraces = output.components(separatedBy: "}").count - 1
        if closeBraces < openBraces {
            output.append(String(repeating: "}", count: openBraces - closeBraces))
        }
        return output
    }

    // MARK: - Transcript & Prompts

    /// 三层配额：R0 每人 160 字（最多占 35% 预算）+ 结论变化句专用配额 30%（按轮倒序，每条 300 字）
    /// + 其余按最近轮倒序 480 字填充，避免初轮长文本吃光预算导致质疑与结论变化在汇总前被丢弃。
    private func formatTranscript(
        turns: [Turn],
        budget: Int,
        speechActs: [UUID: SpeechAct] = [:],
        followUpFocus: Bool = false
    ) -> String {
        let maxChars = max(1000, budget)
        let initialCap = maxChars * (followUpFocus ? 15 : 35) / 100
        let changeCap = maxChars * (followUpFocus ? 20 : 30) / 100
        var used = 0
        var usedTurnIDs: Set<UUID> = []

        // 第一层：R0 每人 160 字，总占用不超过 35%
        var selectedInitial: [String] = []
        for turn in turns where turn.roundIndex == 0 && turn.status == .succeeded {
            let body = Self.sentenceBoundedPrefix(turn.content, limit: 160)
            let line = "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R0/analysis)：\(body)"
            let lineCost = line.count + 1
            guard used + lineCost <= initialCap, used + lineCost <= maxChars else { continue }
            selectedInitial.append(line)
            used += lineCost
            usedTurnIDs.insert(turn.id)
        }

        // 第二层：结论变化句专用 30%，按轮倒序、每条 300 字
        var selectedChanges: [String] = []
        var changeUsed = 0
        let changeTurns = turns
            .filter { turn in
                turn.status == .succeeded
                    && (speechActs[turn.id]?.declaresConclusionUpdate == true
                        || turn.content.contains("结论变化声明"))
            }
            .sorted { lhs, rhs in
                if lhs.roundIndex != rhs.roundIndex { return lhs.roundIndex > rhs.roundIndex }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        for turn in changeTurns where !usedTurnIDs.contains(turn.id) {
            let body = Self.sentenceBoundedPrefix(turn.content, limit: 300)
            let line = "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)/\(turn.kind.rawValue))：\(body)"
            let lineCost = line.count + 1
            guard changeUsed + lineCost <= changeCap, used + lineCost <= maxChars else { continue }
            selectedChanges.append(line)
            used += lineCost
            changeUsed += lineCost
            usedTurnIDs.insert(turn.id)
        }

        // 第三层：其余按最近轮倒序 480 字填充
        var selectedRecent: [String] = []
        for turn in turns.filter({ $0.roundIndex > 0 && $0.status == .succeeded }).reversed() {
            guard !usedTurnIDs.contains(turn.id) else { continue }
            let body = Self.sentenceBoundedPrefix(turn.content, limit: 480)
            let line = "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)/\(turn.kind.rawValue))：\(body)"
            guard used + line.count + 1 <= maxChars else { continue }
            selectedRecent.append(line)
            used += line.count + 1
            usedTurnIDs.insert(turn.id)
        }
        return (selectedInitial + selectedChanges.reversed() + selectedRecent.reversed()).joined(separator: "\n")
    }

    nonisolated private static func disagreementTitle(in instruction: String) -> String? {
        guard let start = instruction.range(of: "围绕「"),
              let end = instruction[start.upperBound...].range(of: "」") else { return nil }
        let title = String(instruction[start.upperBound..<end.lowerBound])
        return title.isEmpty ? nil : title
    }

    nonisolated private static func targetExcerpt(for targetID: UUID?, in turns: [Turn]) -> String {
        guard let targetID,
              let turn = turns.last(where: { $0.memberID == targetID && $0.status == .succeeded }) else {
            return "（无引用原话）"
        }
        let body = String(turn.content.prefix(420))
        return "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)：\(body)"
    }

    nonisolated private static func buildFollowUpAwareSummonPrompt(
        question: String,
        disagreement: Disagreement?,
        targetQuote: String,
        instruction: String,
        mode: SummonMode,
        recentTurns: [Turn]
    ) -> String {
        let disagreementText = disagreement.map { "分歧主题：\($0.title)\n分歧实质：\($0.detail)" } ?? "分歧主题：观点交叉核对"
        let modeText = mode == .challenge ? "请提出质询" : "请正面回应"
        let recent = recentTurns.suffix(4).map { turn in
            "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex))：\(excerpt(turn.content, limit: 220))"
        }.joined(separator: "\n")
        return """
        原始问题：\(question)

        \(disagreementText)

        目标成员原话引用：
        \(targetQuote)

        最近讨论要点（供承接上下文，不要逐条复述）：
        \(recent.isEmpty ? "（无）" : recent)

        主持人指令：\(instruction)
        \(modeText)，并给出可检验的推理依据。
        """
    }

    // MARK: - Helpers

    nonisolated private static func resolveProvider(for member: Member, providers: [ProviderConfig]) -> ProviderConfig? {
        if let preferredID = member.binding.providerID,
           let match = providers.first(where: { $0.id == preferredID }) {
            return match
        }
        return providers.first
    }

    nonisolated private static func memberNameMap(for members: [Member]) -> [UUID: String] {
        Dictionary(members.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    nonisolated private static func excerpt(_ text: String, limit: Int) -> String {
        let cleaned = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(limit)) + (cleaned.count > limit ? "…" : "")
    }

    private func accumulate(usage: inout UsageTotals, turn: Turn) {
        usage.promptTokens += turn.promptTokens ?? 0
        usage.completionTokens += turn.completionTokens ?? 0
        usage.totalLatency += turn.latency
        if turn.promptTokens == nil || turn.completionTokens == nil {
            usage.isEstimated = true
        }
    }

    private func waitIfPaused(sessionID: UUID) async throws {
        while true {
            guard let state = control[sessionID] else { return }
            if state.isTerminated { throw CancellationError() }
            if !state.isPaused { return }
            await withCheckedContinuation { continuation in
                guard var current = control[sessionID] else {
                    continuation.resume()
                    return
                }
                if current.isTerminated || !current.isPaused {
                    continuation.resume()
                } else {
                    current.pausedWaiters.append(continuation)
                    control[sessionID] = current
                }
            }
        }
    }

    private func finalizeTerminated(sessionID: UUID) async {
        let snapshot = try? await sessionRepository.fetch(id: sessionID)
        // 已完成并落盘的结论不得被退出/取消动作降级为「已终止」
        if snapshot?.status == .completed { return }
        try? await writer.finalizeSession(
            sessionID,
            result: snapshot?.result,
            status: .terminated,
            usage: snapshot?.usage ?? UsageTotals()
        )
    }

    private func finalizeFailed(sessionID: UUID) async {
        let snapshot = try? await sessionRepository.fetch(id: sessionID)
        try? await writer.finalizeSession(
            sessionID,
            result: snapshot?.result,
            status: .failed,
            usage: snapshot?.usage ?? UsageTotals()
        )
    }

    private static func severityRank(_ severity: DisagreementSeverity) -> Int {
        switch severity {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        }
    }

    private static func errorCode(_ error: NetworkError) -> String {
        switch error {
        case .invalidBaseURL: return "invalidBaseURL"
        case .missingAPIKey: return "missingAPIKey"
        case .vaultLocked: return "vaultLocked"
        case .biometryDenied: return "biometryDenied"
        case .biometryUnavailable: return "biometryUnavailable"
        case .unauthorized: return "unauthorized"
        case .rateLimited: return "rateLimited"
        case .serverError: return "serverError"
        case .timeout: return "timeout"
        case .networkUnavailable: return "networkUnavailable"
        case .decodingFailed: return "decodingFailed"
        case .unsupportedProvider: return "unsupportedProvider"
        case .cancelled: return "cancelled"
        case .allMembersFailed: return "allMembersFailed"
        case .contextOverflow: return "contextOverflow"
        }
    }
}

// MARK: - Supporting Types

private struct TurnOutcome: Sendable {
    let turn: Turn
    var closesChallengeIDs: Set<UUID> = []
}

struct ChallengeLedgerEntry: Codable, Sendable, Equatable {
    let turnID: UUID
    let roundIndex: Int
    let challengerID: UUID
    let challengerName: String
    let targetScope: TargetScope
    let targetName: String
    let requiredResponders: [UUID]
    let respondedByMemberIDs: [UUID]
    let blockedReason: String?
    let isClosed: Bool
    let forcedAttempts: Int
}

private struct PendingChallenge: Sendable, Equatable {
    let turnID: UUID
    let roundIndex: Int
    let challengerID: UUID
    let challengerName: String
    let targetMemberID: UUID?
    let targetMemberIDs: [UUID]
    var requiredResponders: Set<UUID> = []
    let targetScope: TargetScope
    let targetName: String
    let excerpt: String
    var respondedByMemberIDs: Set<UUID> = []
    var blockedReason: String? = nil
    var forcedAttempts: Int = 0

    var primaryTargetID: UUID? { targetMemberID ?? targetMemberIDs.first }
    var isClosed: Bool { !respondedByMemberIDs.isEmpty }
}

private struct OrchestrationState: Sendable {
    var turns: [Turn] = []
    var disagreements: [Disagreement] = []
    var seenDisagreementKeys: Set<String> = []
    var debatedDisagreementIDs: Set<UUID> = []
    var pendingChallenges: [PendingChallenge] = []
    var resolvedChallenges: [PendingChallenge] = []
    var speechActs: [UUID: SpeechAct] = [:]
    var usage = UsageTotals()
    var summonCount: [UUID: Int] = [:]
    var lastRole: [UUID: SummonMode] = [:]
    var failedMemberIDs: Set<UUID> = []
    var consecutiveEmptyRounds = 0
}

private struct ChallengeClosurePlan: Sendable {
    var direction: HostDirection
    var closesBySummonIndex: [[UUID]]
    var forcedChallengeIDs: Set<UUID>
}

private struct RoundExecutionResult: Sendable {
    var state: OrchestrationState
    var shouldContinue: Bool
}

private struct BatchResult: Sendable {
    var state: OrchestrationState
    var outcomes: [TurnOutcome]
}

private struct ControlState {
    var isPaused = false
    var isTerminated = false
    var pausedWaiters: [CheckedContinuation<Void, Never>] = []
    var driverTask: Task<Void, Never>?
    let box: StreamBox
}

private final class StreamBox: @unchecked Sendable {
    private let mutex = NSLock()
    private var continuation: AsyncThrowingStream<DiscussionEvent, Error>.Continuation?
    private var pending: [DiscussionEvent] = []
    private var pendingError: Error?
    private var finished = false

    func attach(_ continuation: AsyncThrowingStream<DiscussionEvent, Error>.Continuation) {
        mutex.lock()
        guard self.continuation == nil else {
            mutex.unlock()
            continuation.finish()
            return
        }
        self.continuation = continuation
        let buffered = pending
        let error = pendingError
        let done = finished
        pending.removeAll()
        pendingError = nil
        mutex.unlock()
        // 在锁外回放缓冲事件：yield 可能内联恢复 @MainActor 消费端并回调本 box，
        // 若在锁内回放会造成 NSLock 自锁（watchdog 杀进程）。
        for event in buffered { continuation.yield(event) }
        if let error {
            continuation.finish(throwing: error)
        } else if done {
            continuation.finish()
        }
    }

    func yield(_ event: DiscussionEvent) {
        mutex.lock()
        guard !finished else {
            mutex.unlock()
            return
        }
        if let current = continuation {
            mutex.unlock()
            current.yield(event)
        } else {
            pending.append(event)
            mutex.unlock()
        }
    }

    func finish(throwing error: Error? = nil) {
        mutex.lock()
        guard !finished else {
            mutex.unlock()
            return
        }
        finished = true
        let current = continuation
        if current == nil { pendingError = error }
        mutex.unlock()
        guard let current else { return }
        if let error {
            current.finish(throwing: error)
        } else {
            current.finish()
        }
    }
}

private final class RetryCounter: @unchecked Sendable {
    private let mutex = NSLock()
    private var count = 0

    func increment() {
        mutex.lock()
        count += 1
        mutex.unlock()
    }

    var value: Int {
        mutex.lock()
        defer { mutex.unlock() }
        return count
    }
}
