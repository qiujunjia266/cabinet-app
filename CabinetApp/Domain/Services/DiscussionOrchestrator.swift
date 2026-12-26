import Foundation

actor DiscussionOrchestrator {
    private let factory: LLMClientFactory
    private let vault: SecretVaultProviding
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
        let participants = members.filter { $0.isEnabled || $0.id == host.id }
        guard participants.count >= 2 else {
            throw NetworkError.allMembersFailed(count: participants.count)
        }
        let memberNames = Self.memberNameMap(for: participants)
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

        // MARK: 阶段 B：多轮质询（含未闭环质疑强制补位）
        if config.rounds > 0 {
            for round in 1...config.rounds {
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
            guard let targetID = challenge.primaryTargetID else { return false }
            return Self.challengePriority(challenge, disagreements: state.disagreements) >= 2
                && challenge.forcedAttempts < 2
                && !state.failedMemberIDs.contains(targetID)
                && memberNames[targetID] != nil
                && memberNames[challenge.challengerID] != nil
                && (config.allowHostSelfSummon || targetID != host.id)
        }
        if !closingCandidates.isEmpty {
            box.yield(.hostDirective("仍有 \(closingCandidates.count) 条质疑未闭环，追加收尾回应轮要求被质疑者正面作答。"))
            let result = try await runInquiryRound(
                sessionID: sessionID,
                round: config.rounds + 1,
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

        // MARK: 阶段 C：结构化汇总（多轮降级 + 本地确定性兜底）
        _ = try await generateAndPersistSummary(
            sessionID: sessionID,
            question: question,
            state: state,
            participants: participants,
            host: host,
            providers: providers,
            config: config,
            box: box
        )
        if let snapshot = try? await sessionRepository.fetch(id: sessionID) {
            box.yield(.finished(snapshot))
        } else {
            box.yield(.phaseChanged(.done))
        }
        _ = defaultProvider
    }

    // MARK: - Shared Summary Stage

    private func generateAndPersistSummary(
        sessionID: UUID,
        question: String,
        state: OrchestrationState,
        participants: [Member],
        host: Member,
        providers: [ProviderConfig],
        config: DiscussionConfig,
        box: StreamBox
    ) async throws -> StructuredResult {
        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.summary))
        try? await writer.updatePhase(.summary, for: sessionID)

        let summaryBudget = min(config.transcriptCharBudget, 10_000)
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
        let baseSystemPrompt = MemberPromptBuilder.hostSummaryPrompt(
            question: question,
            failedSummary: failedSummary,
            unresolvedChallenges: unresolvedForPrompt
        )
        let compactExtra = "\n\n重要：上一次输出未能解析或不完整。请直接输出简短、完整、可解析的 JSON 对象，5 项字段全部给出，每项最多 2 条、每条不超过 60 字，不要 Markdown 围栏或额外说明。"
        let minimalExtra = "\n\n重要：这是最后一次尝试。请只输出一个最小但完整的 JSON 对象，5 项字段全部存在且非空，每项 1 条、每条不超过 45 字，不要围栏与解释。"
        let attempts: [(budget: Int, systemPrompt: String, temperature: Double)] = [
            (summaryBudget, baseSystemPrompt, 0.2),
            (min(summaryBudget, 4_500), baseSystemPrompt + compactExtra, 0.1),
            (min(summaryBudget, 1_800), baseSystemPrompt + minimalExtra, 0.0)
        ]

        var summaryResult: StructuredResult?
        var lastRawText = ""
        for attempt in attempts {
            let summaryTranscript = formatTranscript(turns: state.turns, budget: attempt.budget)
            let summaryUserPrompt = Self.buildSummaryUserPrompt(
                question: question,
                transcript: summaryTranscript,
                disagreementsText: disagreementsText,
                unresolvedText: unresolvedForPrompt,
                compact: attempt.temperature < 0.2
            )
            do {
                let text = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: attempt.systemPrompt,
                    userPrompt: summaryUserPrompt,
                    temperature: attempt.temperature,
                    maxTokens: 4096,
                    expectsJSON: true
                )
                lastRawText = text
                let parsed = StructuredResultParser.parse(text)
                if Self.isUsableSummary(parsed) {
                    summaryResult = parsed
                    break
                }
            } catch {
                // 单次尝试的超时/限流/网络错误绝不覆盖已取得的结果，直接进入下一级降级尝试
            }
        }

        let finalResult = summaryResult ?? Self.buildLocalSummary(
            question: question,
            turns: state.turns,
            disagreements: state.disagreements,
            unresolvedChallenges: state.pendingChallenges,
            resolvedChallenges: state.resolvedChallenges,
            speechActs: state.speechActs,
            failedMemberIDs: state.failedMemberIDs,
            participants: participants,
            rawText: lastRawText
        )
        box.yield(.summaryParsed(finalResult))
        try? await writer.finalizeSession(sessionID, result: finalResult, status: .completed, usage: state.usage)
        return finalResult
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

        let transcript = formatTranscript(turns: state.turns, budget: config.transcriptCharBudget)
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
            unresolvedChallenges: unresolvedForHost
        )
        let hostUserPrompt = """
        原始问题：\(question)
        \(unresolvedSection)
        当前讨论记录（[T短ID] 成员(轮次/类型)：内容）：
        \(transcript)
        """

        var directionText: String
        do {
            directionText = try await callHost(
                provider: Self.resolveProvider(for: host, providers: providers),
                host: host,
                config: config,
                systemPrompt: hostSystemPrompt,
                userPrompt: hostUserPrompt,
                temperature: 0.3,
                maxTokens: 3072,
                expectsJSON: true
            )
        } catch let error as NetworkError {
            if case .unauthorized = error,
               let provider = Self.resolveProvider(for: host, providers: providers) {
                vault.invalidate(account: provider.keychainAccount)
            }
            directionText = ""
        } catch {
            directionText = ""
        }

        var rawDirection = directionText.isEmpty ? nil : parseDirection(directionText)
        if rawDirection == nil && !directionText.isEmpty {
            let retryPrompt = hostSystemPrompt
                + "\n\n重要：上一次输出未能解析。请重新输出简短、完整、可解析的 JSON：disagreements 最多 1 条、summons 最多 2 条，relatedTurnIDs 可为 []，所有字段必须齐全，UUID 必须原样复制白名单。"
            do {
                let retryText = try await callHost(
                    provider: Self.resolveProvider(for: host, providers: providers),
                    host: host,
                    config: config,
                    systemPrompt: retryPrompt,
                    userPrompt: hostUserPrompt,
                    temperature: 0.1,
                    maxTokens: 3072,
                    expectsJSON: true
                )
                rawDirection = parseDirection(retryText)
            } catch let error as NetworkError {
                if case .unauthorized = error,
                   let provider = Self.resolveProvider(for: host, providers: providers) {
                    vault.invalidate(account: provider.keychainAccount)
                }
            } catch {
                // 交给本地确定性兜底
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
            allowHostSelfSummon: config.allowHostSelfSummon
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
        let direction = plan.direction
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
            closesBySummonIndex: plan.closesBySummonIndex,
            box: box
        )
        state = batch.state
        let summonOutcomes = batch.outcomes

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
        let turnsSnapshot = state.turns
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
                    if let explicitIndex = summon.aboutDisagreementIndex {
                        relatedDisagreement = roundDisagreements.indices.contains(explicitIndex)
                            ? roundDisagreements[explicitIndex] : nil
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
                    members: participants
                )
            }
        }
        // 仅当点名回应实际成功时消耗闭环额度，网络失败不扣减额度
        let succeededForcedChallengeIDs = Set(
            summonOutcomes.filter { $0.turn.status == .succeeded }
                .flatMap { $0.closesChallengeIDs }
        )
        for challengeID in closesBySummonIndex.flatMap({ $0 }) where succeededForcedChallengeIDs.contains(challengeID) {
            if let index = state.pendingChallenges.firstIndex(where: { $0.turnID == challengeID }) {
                state.pendingChallenges[index].forcedAttempts += 1
            }
        }
        try? await writer.updateUsage(state.usage, for: sessionID)
        return BatchResult(state: state, outcomes: summonOutcomes)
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
        var participants = members.filter { $0.isEnabled || $0.id == host.id || requestedIDs.contains($0.id) }
        participants.sort { $0.sortOrder < $1.sortOrder }
        guard participants.count >= 2 else { throw NetworkError.allMembersFailed(count: participants.count) }
        let memberNames = Self.memberNameMap(for: participants)
        let lockedIDs = request.targetMemberIDs.filter { memberNames[$0] != nil }

        var state = OrchestrationState()
        state.turns = snapshot.turns
        state.disagreements = snapshot.disagreements
        state.seenDisagreementKeys = Set(snapshot.disagreements.map { "\($0.title)|\($0.detail)" })
        state.usage = snapshot.usage
        let rebuilt = Self.rebuildPendingChallenges(from: snapshot.turns, memberNames: memberNames, members: participants)
        state.pendingChallenges = rebuilt.pending
        state.resolvedChallenges = rebuilt.resolved
        state.speechActs = rebuilt.speechActs
        for turn in snapshot.turns where turn.status == .succeeded {
            state.summonCount[turn.memberID, default: 0] += 1
            state.lastRole[turn.memberID] = turn.kind == .challenge ? .challenge : .response
        }
        let startRound = (snapshot.turns.map { $0.roundIndex }.max() ?? 0) + 1
        let priorConclusion = Self.formatPriorConclusion(snapshot.result)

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
        box.yield(.hostDirective(
            "\(modeTitle)开始：\(request.trimmedText.isEmpty ? "围绕原问题与上一版结论展开新一轮讨论" : request.trimmedText)"
        ))

        let directSummons = Self.buildDirectSummons(
            request: request,
            participants: participants,
            lockedIDs: lockedIDs,
            priorConclusion: priorConclusion,
            round: startRound
        )

        let direction: HostDirection
        if request.mode == .question && lockedIDs.isEmpty {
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

        // 二次辩论：每位被质询者必须在下一轮正面回应，形成「质询 → 回应」闭环
        if request.mode == .debate && lockedIDs.count >= 2 {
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
            try? await writer.replaceDisagreements(uniqueNewDisagreements, for: sessionID, round: startRound)
            box.yield(.disagreementsIdentified(uniqueNewDisagreements))
        }

        // 追问阶段同样执行未闭环质疑收尾回应，避免「补充质询 → 直接汇总」跳过回应
        let closureCandidates = state.pendingChallenges.filter { challenge in
            guard let targetID = challenge.primaryTargetID else { return false }
            return challenge.forcedAttempts < 1
                && !state.failedMemberIDs.contains(targetID)
                && memberNames[targetID] != nil
                && (config.allowHostSelfSummon || targetID != host.id)
        }
        if !closureCandidates.isEmpty {
            let plan = enforceChallengeClosure(
                direction: HostDirection(disagreements: [], summons: [], converged: false, hostNote: nil),
                candidates: closureCandidates,
                disagreements: state.disagreements,
                participants: participants,
                host: host,
                config: config,
                summonCount: state.summonCount,
                lastRole: state.lastRole,
                failedMemberIDs: state.failedMemberIDs
            )
            if !plan.direction.summons.isEmpty {
                let closureRound = (state.turns.map { $0.roundIndex }.max() ?? startRound) + 1
                box.yield(.hostDirective("仍有 \(closureCandidates.count) 条质疑未闭环，追加收尾正面回应轮。"))
                let closureBatch = await runSummonBatch(
                    sessionID: sessionID,
                    round: closureRound,
                    phase: .followUp,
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
                state = closureBatch.state
            }
        }

        _ = try await generateAndPersistSummary(
            sessionID: sessionID,
            question: baseQuestion,
            state: state,
            participants: participants,
            host: host,
            providers: providers,
            config: config,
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
        let transcript = formatTranscript(turns: state.turns, budget: config.transcriptCharBudget)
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
            raw = parseDirection(text)
            if raw == nil {
                let retryPrompt = systemPrompt
                    + "\n\n重要：上一次输出未能解析。请重新输出简短、完整、可解析的 JSON：disagreements 最多 1 条、summons 最多 2 条，relatedTurnIDs 可为 []，UUID 必须原样复制白名单。"
                let retryText = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: retryPrompt,
                    userPrompt: userPrompt,
                    temperature: 0.1,
                    maxTokens: 3072,
                    expectsJSON: true
                )
                raw = parseDirection(retryText)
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
            allowHostSelfSummon: true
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
        memberNames: [UUID: String],
        members: [Member]
    ) -> (pending: [PendingChallenge], resolved: [PendingChallenge], speechActs: [UUID: SpeechAct]) {
        var pending: [PendingChallenge] = []
        var resolved: [PendingChallenge] = []
        var acts: [UUID: SpeechAct] = [:]
        for turn in turns where turn.status == .succeeded {
            let act = SpeechActClassifier.classify(turn: turn, members: members, allTurns: turns)
            acts[turn.id] = act
            reconcilePendingChallenges(
                &pending,
                resolved: &resolved,
                with: TurnOutcome(turn: turn),
                speechAct: act,
                memberNames: memberNames,
                members: members
            )
        }
        return (pending, resolved, acts)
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
        box: StreamBox
    ) async -> TurnOutcome {
        _ = question
        let startedAt = Date()
        var turn = Turn(
            id: UUID(),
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
            startedAt: startedAt,
            finishedAt: nil
        )
        box.yield(.turnStarted(turn))
        let counter = RetryCounter()

        do {
            guard let provider else {
                throw NetworkError.missingAPIKey(providerName: "未配置服务")
            }
            guard vault.containsSecret(for: provider.keychainAccount) else {
                throw NetworkError.missingAPIKey(providerName: provider.name)
            }
            let request = LLMRequest(
                systemPrompt: systemPrompt,
                messages: [ChatMessage(role: .user, content: userPrompt)],
                model: member.binding.model ?? provider.defaultModel,
                temperature: member.binding.temperature ?? 0.7,
                topP: member.binding.topP,
                maxTokens: member.binding.maxTokens,
                timeout: member.binding.timeoutSeconds ?? config.requestTimeout,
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
                operation: { [clientFactory, provider, request, counter] in
                    counter.increment()
                    let client = try clientFactory.makeClient(for: provider)
                    return try await client.complete(request)
                }
            )
            turn.content = response.text
            turn.promptTokens = response.promptTokens ?? TokenCounter.estimate(systemPrompt + userPrompt)
            turn.completionTokens = response.completionTokens ?? TokenCounter.estimate(response.text)
            turn.latency = response.latency
            turn.finishedAt = Date()
            try? await writer.appendTurn(turn, to: sessionID)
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
            try? await writer.appendTurn(turn, to: sessionID)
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
            try? await writer.appendTurn(turn, to: sessionID)
            box.yield(.turnFailed(turn, mapped))
        }
        return TurnOutcome(turn: turn)
    }

    private func callHost(
        provider: ProviderConfig?,
        host: Member,
        config: DiscussionConfig,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        maxTokens: Int?,
        expectsJSON: Bool
    ) async throws -> String {
        guard let provider else { throw NetworkError.missingAPIKey(providerName: "主持人未配置服务") }
        guard vault.containsSecret(for: provider.keychainAccount) else {
            throw NetworkError.missingAPIKey(providerName: provider.name)
        }
        let request = LLMRequest(
            systemPrompt: systemPrompt,
            messages: [ChatMessage(role: .user, content: userPrompt)],
            model: host.binding.model ?? provider.defaultModel,
            temperature: temperature,
            topP: nil,
            maxTokens: maxTokens,
            timeout: config.requestTimeout,
            expectsJSON: expectsJSON,
            providerID: provider.id
        )
        let clientFactory = factory
        do {
            let response = try await scheduler.run(
                providerID: provider.id,
                maxConcurrentPerProvider: config.maxConcurrentPerProvider,
                globalMaxConcurrent: config.globalMaxConcurrent,
                retryAttempts: config.retryAttempts,
                retryBaseDelay: config.retryBaseDelay,
                operation: { [clientFactory, provider, request] in
                    let client = try clientFactory.makeClient(for: provider)
                    return try await client.complete(request)
                }
            )
            return response.text
        } catch let error as NetworkError {
            if case .unauthorized = error {
                vault.invalidate(account: provider.keychainAccount)
            }
            throw error
        }
    }

    // MARK: - Challenge Closure

    /// 将尚未闭环的质疑按 (被质疑者 → 质疑者) 配对强制补位，不改变既有主持人分歧识别与点名排序逻辑
    private func enforceChallengeClosure(
        direction: HostDirection,
        candidates: [PendingChallenge],
        disagreements: [Disagreement],
        participants: [Member],
        host: Member,
        config: DiscussionConfig,
        summonCount: [UUID: Int],
        lastRole: [UUID: SummonMode],
        failedMemberIDs: Set<UUID>
    ) -> ChallengeClosurePlan {
        let membersByID = Dictionary(
            participants.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let cap = min(
            config.maxSummonsPerRound,
            max(1, participants.count - (config.allowHostSelfSummon ? 0 : 1))
        )

        var seenMembers: Set<UUID> = []
        var slots: [(summon: Summon, closes: [UUID], forced: Bool)] = []
        for summon in direction.summons where seenMembers.insert(summon.memberID).inserted {
            slots.append((summon, [], false))
        }

        let actionable = candidates.filter { challenge in
            guard let targetID = challenge.primaryTargetID else { return false }
            return challenge.forcedAttempts < 2
                && !failedMemberIDs.contains(targetID)
                && membersByID[targetID] != nil
                && membersByID[challenge.challengerID] != nil
                && (config.allowHostSelfSummon || targetID != host.id)
        }
        let sorted = actionable.sorted { lhs, rhs in
            let lp = Self.challengePriority(lhs, disagreements: disagreements)
            let rp = Self.challengePriority(rhs, disagreements: disagreements)
            if lp != rp { return lp > rp }
            if lhs.forcedAttempts != rhs.forcedAttempts { return lhs.forcedAttempts < rhs.forcedAttempts }
            if lhs.roundIndex != rhs.roundIndex { return lhs.roundIndex < rhs.roundIndex }
            return lhs.turnID.uuidString < rhs.turnID.uuidString
        }

        // 同一被质疑者面对多条质疑时合并到同一条回应点名，避免同轮重复点名与超上限
        var groups: [(target: UUID, challenges: [PendingChallenge])] = []
        for challenge in sorted {
            guard let targetID = challenge.primaryTargetID else { continue }
            if let index = groups.firstIndex(where: { $0.target == targetID }) {
                var existing = groups[index]
                existing.challenges.append(challenge)
                groups[index] = existing
            } else {
                groups.append((targetID, [challenge]))
            }
        }

        for group in groups {
            let ids = group.challenges.map { $0.turnID }
            let lines = group.challenges.map { challenge in
                "- 正面回应 \(challenge.challengerName) 在 R\(challenge.roundIndex) 的质疑 [T\(DateFormatting.shortID(challenge.turnID))]：「\(challenge.excerpt)」"
            }.joined(separator: "\n")
            let instruction = "主持人强制补位：请逐条正面回应以下尚未闭环的具体质疑，针对其前提假设给出可检验依据，不得回避或转移话题：\n\(lines)"
            let primary = group.challenges[0]
            let forced = Summon(
                memberID: group.target,
                mode: .response,
                targetMemberID: primary.challengerID,
                aboutDisagreementIndex: nil,
                instruction: instruction
            )

            if let existingIndex = slots.firstIndex(where: { $0.summon.memberID == group.target }) {
                if slots[existingIndex].forced {
                    var merged = slots[existingIndex].closes
                    for id in ids where !merged.contains(id) { merged.append(id) }
                    var updated = slots[existingIndex].summon
                    updated.instruction += "\n" + lines
                    slots[existingIndex] = (updated, merged, true)
                } else {
                    let existing = slots[existingIndex].summon
                    let challengerIDs = Set(group.challenges.map { $0.challengerID })
                    // 仅当该 response 点名显式覆盖本组「全部」质疑者时，才允许关闭整组 ids
                    let coversAll = existing.mode == .response
                        && challengerIDs.count == 1
                        && (existing.targetMemberID.map { challengerIDs.contains($0) } ?? false)
                    if coversAll {
                        slots[existingIndex] = (existing, ids, false)
                    } else {
                        // 直接替换同一成员的冲突槽位：forced.instruction 含全部 lines、closes 含全部 ids，
                        // 同一成员仍只有一个槽位，不重复点名、不淘汰其他成员槽位
                        slots[existingIndex] = (forced, ids, true)
                    }
                }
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
            updatedDirection.hostNote = note + "（已强制补位未闭环质疑的正面回应）"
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

    /// 基于「调度标签 + 发言内容识别」双轨维护未闭环质疑。
    /// 质疑可以没有调度 targetMemberID（如「指定角色补充质询」），也可指向多名成员或全体；
    /// 回应必须来自被质疑者且显式指向质疑者（点名、引用 [T短ID] 或调度配对），避免误闭环。
    nonisolated private static func reconcilePendingChallenges(
        _ pending: inout [PendingChallenge],
        resolved: inout [PendingChallenge],
        with outcome: TurnOutcome,
        speechAct: SpeechAct,
        memberNames: [UUID: String],
        members: [Member]
    ) {
        let turn = outcome.turn
        guard turn.status == .succeeded else { return }
        let isChallenge = speechAct.intent == .challenge || speechAct.intent == .mixed || turn.kind == .challenge
        let isResponse = speechAct.intent == .response || speechAct.intent == .mixed
            || speechAct.intent == .conclusionUpdate || turn.kind == .response

        if isChallenge, !pending.contains(where: { $0.turnID == turn.id }) {
            var targets = Set(speechAct.mentionedMemberIDs)
            if let scheduled = turn.targetMemberID { targets.insert(scheduled) }
            if speechAct.targetScope == .all {
                targets = Set(members.map { $0.id })
            }
            targets.remove(turn.memberID)
            let orderedTargets = members.map { $0.id }.filter { targets.contains($0) }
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
                targetScope: speechAct.targetScope,
                targetName: targetName,
                excerpt: excerpt(turn.content, limit: 140)
            ))
        }

        guard isResponse else { return }
        var index = 0
        while index < pending.count {
            let challenge = pending[index]
            // 不能把质疑者自己的「承认/澄清」算作对他人质疑的闭环
            guard turn.memberID != challenge.challengerID else { index += 1; continue }
            let targetedByScope = challenge.targetScope == .all
                || challenge.targetMemberIDs.contains(turn.memberID)
                || challenge.targetMemberID == turn.memberID
            let explicitlyAddressed = speechAct.referencedTurnIDs.contains(challenge.turnID)
                || speechAct.addressedChallengerIDs.contains(challenge.challengerID)
                || outcome.closesChallengeIDs.contains(challenge.turnID)
                || turn.targetMemberID == challenge.challengerID
                || turn.citedTurnIDs.contains(challenge.turnID)
            // 「对全体」的质疑须由回应者显式点名质疑者，避免泛泛表态被当成闭环
            let satisfiesScope = challenge.targetScope == .all
                ? (speechAct.referencedTurnIDs.contains(challenge.turnID)
                    || speechAct.addressedChallengerIDs.contains(challenge.challengerID)
                    || outcome.closesChallengeIDs.contains(challenge.turnID))
                : (targetedByScope && explicitlyAddressed)
            if satisfiesScope {
                var closed = challenge
                closed.respondedByMemberIDs = [turn.memberID]
                resolved.append(closed)
                pending.remove(at: index)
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
        limit: Int = 20
    ) -> String {
        challenges.prefix(limit).map { challenge in
            let status = challenge.forcedAttempts > 0
                ? "（已补位 \(challenge.forcedAttempts) 次，仍未闭环）"
                : "（尚未得到正面回应）"
            let scope = challenge.targetScope == .all ? "［对全体］"
                : (challenge.targetScope == .multiple ? "［多方］" : "")
            return "- [T\(DateFormatting.shortID(challenge.turnID))] R\(challenge.roundIndex)\(scope) "
                + "\(challenge.challengerName) → \(challenge.targetName)：\(challenge.excerpt)\(status)"
        }.joined(separator: "\n")
    }

    // MARK: - Summary Fallback

    nonisolated private static func isUsableSummary(_ result: StructuredResult) -> Bool {
        guard result.parseStrategy == .strictJSON || result.parseStrategy == .fencedJSON
                || result.parseStrategy == .balancedBraceJSON || result.parseStrategy == .repairedJSON else {
            return false
        }
        let conclusion = result.finalConclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !conclusion.isEmpty,
              !conclusion.contains("主持人未给出单一结论"),
              !conclusion.contains("请查看分项内容"),
              !conclusion.contains("主持人汇总服务暂未返回可解析内容") else { return false }
        // 与 hostSummaryPrompt「5 项字段全部给出、非空」对齐，避免 UI 出现「（无）」
        return !result.consensus.isEmpty
            && !result.keyDisagreements.isEmpty
            && !result.reasoningBasis.isEmpty
            && !result.risksAndOpenQuestions.isEmpty
    }

    nonisolated private static func buildSummaryUserPrompt(
        question: String,
        transcript: String,
        disagreementsText: String,
        unresolvedText: String,
        compact: Bool
    ) -> String {
        let disagreementBlock = compact ? String(disagreementsText.prefix(1400)) : disagreementsText
        let unresolvedBlock = compact ? String(unresolvedText.prefix(1400)) : unresolvedText
        return """
        原始问题：\(question)

        已识别分歧：
        \(disagreementBlock)

        未被回应的质疑清单（必须如实写入 keyDisagreements 或 risksAndOpenQuestions，不得假装已解决）：
        \(unresolvedBlock)

        全部发言记录（首轮 + 最近轮，节选）：
        \(transcript)

        请严格按系统提示中的 5 项 JSON Schema 输出。
        """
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
        participants: [Member],
        rawText: String
    ) -> StructuredResult {
        let succeeded = turns.filter {
            $0.status == .succeeded && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let initial = succeeded.filter { $0.roundIndex == 0 }

        // 共识：独立初轮的单方判断不构成共识，只有 ≥2 人立场高度相似才记为共同判断
        var consensus: [String] = []
        var clustered: Set<UUID> = []
        for turn in initial where !clustered.contains(turn.id) {
            let group = initial.filter { DisagreementHeuristic.similarity($0.content, turn.content) >= 0.35 }
            group.forEach { clustered.insert($0.id) }
            if group.count >= 2 {
                consensus.append("共同判断（\(group.map { $0.memberName }.joined(separator: "、"))）：\(excerpt(turn.content, limit: 100))")
            }
        }
        if consensus.isEmpty {
            consensus = initial.sorted { $0.content.count > $1.content.count }.prefix(3).map {
                "初轮代表性判断（非共识，\($0.memberName)）：\(excerpt($0.content, limit: 100))"
            }
        }
        if consensus.isEmpty {
            consensus = ["本场暂无可用发言，无法归纳共识。"]
        }

        // 关键分歧：未闭环质疑优先，其次已识别分歧（语义去重）
        var disagreementLines: [String] = []
        for challenge in unresolvedChallenges.prefix(4) {
            let tag = challenge.targetScope == .all ? "［对全体］"
                : (challenge.targetScope == .multiple ? "［多方］" : "")
            disagreementLines.append("【未闭环质疑 R\(challenge.roundIndex)\(tag)】"
                + "[T\(DateFormatting.shortID(challenge.turnID))] \(challenge.challengerName) → \(challenge.targetName)：\(challenge.excerpt)")
        }
        for item in disagreements where disagreementLines.count < 5 {
            let line = "【\(item.severity.rawValue)】\(item.title)：\(excerpt(item.detail, limit: 130))"
            let duplicate = disagreementLines.contains { DisagreementHeuristic.similarity($0, line) >= 0.62 }
            if !duplicate { disagreementLines.append(line) }
        }
        if disagreementLines.isEmpty { disagreementLines.append("本场未识别到明确分歧。") }

        // 推理依据：取发言中真实出现的「可检验判据 / 证据句」，不再按字数取最长发言
        var basisLines: [String] = []
        for turn in succeeded.reversed() {
            guard let act = speechActs[turn.id] else { continue }
            for point in act.evidencePoints {
                let line = "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex))：\(point)"
                if !basisLines.contains(line) { basisLines.append(line) }
                if basisLines.count >= 4 { break }
            }
            if basisLines.count >= 4 { break }
        }
        if basisLines.isEmpty {
            basisLines = succeeded.filter { $0.content.contains("可检验") || $0.content.contains("判据") }
                .suffix(4).map { "[\(DateFormatting.shortID($0.id))] \($0.memberName)(R\($0.roundIndex))：\(excerpt($0.content, limit: 130))" }
        }
        if basisLines.isEmpty { basisLines.append("本场暂无可用于推理依据的成功发言。") }

        // 风险与待确认：未闭环质疑 + 各成员自述反面情形 + 失败成员
        var riskLines: [String] = []
        for challenge in unresolvedChallenges.prefix(4) {
            riskLines.append("未闭环质疑：R\(challenge.roundIndex) \(challenge.challengerName) → \(challenge.targetName) "
                + "[T\(DateFormatting.shortID(challenge.turnID))]：\(challenge.excerpt)")
        }
        for turn in succeeded.reversed() where riskLines.count < 6 {
            guard let act = speechActs[turn.id] else { continue }
            for point in act.riskPoints {
                let line = "[\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)) 反面情形：\(point)"
                if !riskLines.contains(line) { riskLines.append(line) }
                if riskLines.count >= 6 { break }
            }
        }
        let failedNames = participants.filter { failedMemberIDs.contains($0.id) }.map { $0.name }
        if !failedNames.isEmpty {
            riskLines.append("发言失败成员（代表性受限）：\(failedNames.joined(separator: "、"))")
        }
        if riskLines.isEmpty {
            riskLines.append("主持人汇总服务暂不可用，以上条目仅基于实际发言与分歧记录，建议人工复核未决问题。")
        }

        let totalChallenges = unresolvedChallenges.count + resolvedChallenges.count
        let updateCount = succeeded.filter { speechActs[$0.id]?.declaresConclusionUpdate == true }.count
        var conclusion = "主持人汇总服务暂不可用，以下为基于实际发言的本地确定性汇总：围绕「\(excerpt(question, limit: 60))」"
            + "记录了 \(succeeded.count) 条成功发言、\(disagreements.count) 项已识别分歧、"
            + "\(totalChallenges) 条质疑（已闭环 \(resolvedChallenges.count) 条、未闭环 \(unresolvedChallenges.count) 条），"
            + "其中 \(updateCount) 条发言明确声明了前提失效后的结论变化。"
        if let firstDisagreement = disagreementLines.first {
            conclusion += " 核心分歧：\(firstDisagreement)"
        } else if let firstConsensus = consensus.first {
            conclusion += " 代表性判断：\(firstConsensus)"
        }

        let result = StructuredResult(
            finalConclusion: conclusion,
            consensus: consensus,
            keyDisagreements: disagreementLines,
            reasoningBasis: basisLines,
            risksAndOpenQuestions: riskLines,
            confidence: nil,
            rawText: rawText,
            parseStrategy: .plainTextFallback
        )
        var copy = result
        copy.rawText = localSummaryRawText(result, fallback: rawText)
        return copy
    }

    /// 将本地汇总序列化为严格 5 项 JSON 存入 rawText，保证「本地重新解析原文」不会把有效内容清空
    nonisolated private static func localSummaryRawText(
        _ result: StructuredResult,
        fallback: String
    ) -> String {
        let payload: [String: Any] = [
            "finalConclusion": result.finalConclusion,
            "consensus": result.consensus,
            "keyDisagreements": result.keyDisagreements,
            "reasoningBasis": result.reasoningBasis,
            "risksAndOpenQuestions": result.risksAndOpenQuestions
        ]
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

    private func parseDirection(_ text: String) -> HostDirection? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenced = JSONRepair.fencedJSON(from: text) ?? ""
        let balanced = JSONRepair.balancedBraceJSON(from: text) ?? ""
        let candidates = [
            trimmed,
            fenced,
            balanced,
            JSONRepair.repaired(balanced.isEmpty ? (fenced.isEmpty ? trimmed : fenced) : balanced),
            recoveredDirectionJSON(from: trimmed)
        ]
        for candidate in candidates {
            guard !candidate.isEmpty, let data = candidate.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
                  let direction = hostDirection(from: object) else { continue }
            return direction
        }
        return nil
    }

    /// 逐字段宽松解析，避免单个非法 UUID 或缺失可选字段导致整包解码失败
    private func hostDirection(from object: [String: Any]) -> HostDirection? {
        let converged = (object["converged"] as? Bool) ?? false
        let hostNote = Self.cleanString(object["hostNote"])
        let disagreements: [DisagreementDraft] = (object["disagreements"] as? [Any] ?? []).compactMap { raw in
            guard let item = raw as? [String: Any],
                  let title = Self.cleanString(item["title"]),
                  let detail = Self.cleanString(item["detail"]) else { return nil }
            let severity = DisagreementSeverity(rawValue: Self.cleanString(item["severity"]) ?? "") ?? .medium
            let positions: [DisagreementPosition] = (item["positions"] as? [Any] ?? []).compactMap { rawPos in
                guard let pos = rawPos as? [String: Any],
                      let idText = Self.cleanString(pos["memberID"]),
                      let id = UUID(uuidString: idText) else { return nil }
                return DisagreementPosition(
                    memberID: id,
                    memberName: Self.cleanString(pos["memberName"]) ?? "",
                    stance: Self.cleanString(pos["stance"]) ?? ""
                )
            }
            let turnIDs: [UUID] = (item["relatedTurnIDs"] as? [Any] ?? []).compactMap {
                Self.cleanString($0).flatMap(UUID.init(uuidString:))
            }
            return DisagreementDraft(
                title: title,
                detail: detail,
                positions: positions,
                relatedTurnIDs: turnIDs,
                severity: severity
            )
        }
        let summons: [Summon] = (object["summons"] as? [Any] ?? []).compactMap { raw in
            guard let item = raw as? [String: Any],
                  let idText = Self.cleanString(item["memberID"]),
                  let id = UUID(uuidString: idText) else { return nil }
            let mode = SummonMode(rawValue: Self.cleanString(item["mode"]) ?? "") ?? .challenge
            let target = Self.cleanString(item["targetMemberID"]).flatMap(UUID.init(uuidString:))
            let index = (item["aboutDisagreementIndex"] as? NSNumber)?.intValue
            return Summon(
                memberID: id,
                mode: mode,
                targetMemberID: target,
                aboutDisagreementIndex: index,
                instruction: Self.cleanString(item["instruction"]) ?? "请围绕分歧明确立场与依据。"
            )
        }
        guard converged || !disagreements.isEmpty || !summons.isEmpty else { return nil }
        return HostDirection(
            disagreements: disagreements,
            summons: summons,
            converged: converged,
            hostNote: hostNote
        )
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

    /// 按「初轮每人限额 + 最近轮优先」裁剪：避免初轮长文本吃光预算导致后续质疑在汇总前被丢弃。
    private func formatTranscript(turns: [Turn], budget: Int) -> String {
        let maxChars = max(1000, budget)
        var used = 0
        var selectedInitial: [String] = []
        for turn in turns where turn.roundIndex == 0 {
            let body = String(turn.content.prefix(240))
            let line = "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R0/analysis)：\(body)"
            guard used + line.count <= maxChars else { break }
            selectedInitial.append(line)
            used += line.count + 1
        }
        var selectedRecent: [String] = []
        for turn in turns.filter({ $0.roundIndex > 0 }).reversed() {
            let body = String(turn.content.prefix(480))
            let line = "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)/\(turn.kind.rawValue))：\(body)"
            guard used + line.count <= maxChars else { continue }
            selectedRecent.append(line)
            used += line.count + 1
        }
        return (selectedInitial + selectedRecent.reversed()).joined(separator: "\n")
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

private struct PendingChallenge: Sendable, Equatable {
    let turnID: UUID
    let roundIndex: Int
    let challengerID: UUID
    let challengerName: String
    let targetMemberID: UUID?
    let targetMemberIDs: [UUID]
    let targetScope: TargetScope
    let targetName: String
    let excerpt: String
    var respondedByMemberIDs: [UUID] = []
    var forcedAttempts: Int = 0

    var primaryTargetID: UUID? { targetMemberID ?? targetMemberIDs.first }
    var isClosed: Bool { !respondedByMemberIDs.isEmpty }
}

private struct OrchestrationState: Sendable {
    var turns: [Turn] = []
    var disagreements: [Disagreement] = []
    var seenDisagreementKeys: Set<String> = []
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
        self.continuation = continuation
        let buffered = pending
        pending.removeAll()
        let error = pendingError
        let done = finished
        mutex.unlock()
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
