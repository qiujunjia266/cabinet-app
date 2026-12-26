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

        var turns: [Turn] = []
        var disagreements: [Disagreement] = []
        var seenDisagreementKeys: Set<String> = []
        var usage = UsageTotals()
        var summonCount: [UUID: Int] = [:]
        var lastRole: [UUID: SummonMode] = [:]
        var failedMemberIDs: Set<UUID> = []
        var consecutiveEmptyRounds = 0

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
            turns.append(outcome.turn)
            accumulate(usage: &usage, turn: outcome.turn)
            if outcome.turn.status == .failed { failedMemberIDs.insert(outcome.turn.memberID) }
        }
        try? await writer.updateUsage(usage, for: sessionID)

        let initialSuccess = turns.filter { $0.status == .succeeded }.count
        guard initialSuccess > 0 else {
            try? await writer.finalizeSession(sessionID, result: nil, status: .failed, usage: usage)
            throw NetworkError.allMembersFailed(count: participants.count)
        }

        // MARK: 阶段 B：多轮质询
        if config.rounds > 0 {
        for round in 1...config.rounds {
            try await waitIfPaused(sessionID: sessionID)
            box.yield(.phaseChanged(.inquiry))
            try? await writer.updatePhase(.inquiry, for: sessionID)

            let transcript = formatTranscript(turns: turns, budget: config.transcriptCharBudget)
            let hostSystemPrompt = MemberPromptBuilder.hostDirectionPrompt(members: participants)
            let hostUserPrompt = """
            原始问题：\(question)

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
                turns: turns,
                eligibleMembers: participants,
                host: host,
                maxSummons: config.maxSummonsPerRound,
                allowHostSelfSummon: config.allowHostSelfSummon
            )
            let validated = validateDirection(
                baseDirection,
                eligibleMembers: participants,
                host: host,
                turns: turns,
                round: round,
                sessionID: sessionID,
                config: config,
                summonCount: summonCount,
                lastRole: lastRole,
                failedMemberIDs: failedMemberIDs
            )
            let direction = fallback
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
            let roundDisagreements = Self.makeDisagreements(
                from: direction.disagreements,
                round: round,
                sessionID: sessionID,
                turns: turns,
                eligibleMembers: participants
            )

            let uniqueRoundDisagreements = roundDisagreements.filter { item in
                seenDisagreementKeys.insert("\(item.title)|\(item.detail)").inserted
            }
            disagreements.append(contentsOf: uniqueRoundDisagreements)
            try? await writer.replaceDisagreements(uniqueRoundDisagreements, for: sessionID, round: round)
            box.yield(.disagreementsIdentified(uniqueRoundDisagreements))
            box.yield(.hostDirective(direction.hostNote))

            if direction.converged || direction.summons.isEmpty {
                if uniqueRoundDisagreements.isEmpty {
                    consecutiveEmptyRounds += 1
                    if consecutiveEmptyRounds >= 2 { break }
                } else {
                    consecutiveEmptyRounds = 0
                }
                if direction.converged { break }
                continue
            }

            let summonOutcomes = await withTaskGroup(of: TurnOutcome.self) { group in
                for (summonIndex, summon) in direction.summons.enumerated() {
                    group.addTask { [self] in
                        guard let member = participants.first(where: { $0.id == summon.memberID }) else {
                            let skipped = Turn(
                                id: UUID(),
                                sessionID: sessionID,
                                phase: .inquiry,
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
                        let disagreementIndex = summon.aboutDisagreementIndex ?? summonIndex
                        let relatedDisagreement = roundDisagreements.indices.contains(disagreementIndex)
                            ? roundDisagreements[disagreementIndex] : nil
                        let targetQuote = Self.targetExcerpt(for: summon.targetMemberID, in: turns)
                        let userPrompt = Self.buildSummonUserPrompt(
                            question: question,
                            disagreement: relatedDisagreement,
                            targetQuote: targetQuote,
                            instruction: summon.instruction,
                            mode: summon.mode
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
                            phase: .inquiry,
                            roundIndex: round,
                            kind: summon.mode == .challenge ? .challenge : .response,
                            targetMemberID: summon.targetMemberID,
                            citedTurnIDs: relatedDisagreement?.relatedTurnIDs ?? [],
                            config: config,
                            box: box
                        )
                        try? await self.waitIfPaused(sessionID: sessionID)
                        return outcome
                    }
                }
                var results: [TurnOutcome] = []
                for await outcome in group { results.append(outcome) }
                return results
            }

            for outcome in summonOutcomes where outcome.turn.status != .skipped {
                turns.append(outcome.turn)
                accumulate(usage: &usage, turn: outcome.turn)
                if outcome.turn.status == .failed { failedMemberIDs.insert(outcome.turn.memberID) }
                if outcome.turn.status == .succeeded {
                    summonCount[outcome.turn.memberID, default: 0] += 1
                    lastRole[outcome.turn.memberID] = outcome.turn.kind == .challenge ? .challenge : .response
                    failedMemberIDs.remove(outcome.turn.memberID)
                }
            }
            try? await writer.updateUsage(usage, for: sessionID)

            if roundDisagreements.isEmpty {
                consecutiveEmptyRounds += 1
            } else {
                consecutiveEmptyRounds = 0
            }

            let roundFailures = summonOutcomes.filter { $0.turn.status == .failed }.count
            if roundFailures > summonOutcomes.count / 2 && roundFailures >= 2 {
                box.yield(.hostDirective("本轮失败率过高，结论代表性受限，即将进入汇总。"))
                break
            }
            if consecutiveEmptyRounds >= 2 { break }
        }
        }

        // MARK: 阶段 C：结构化汇总
        try await waitIfPaused(sessionID: sessionID)
        box.yield(.phaseChanged(.summary))
        try? await writer.updatePhase(.summary, for: sessionID)

        let summaryTranscript = formatTranscript(turns: turns, budget: config.transcriptCharBudget)
        let disagreementsText = disagreements.isEmpty
            ? "（本场未识别到明确分歧）"
            : disagreements.map { "- 【\($0.severity.rawValue)】\($0.title)：\($0.detail)" }.joined(separator: "\n")
        let failedSummary = failedMemberIDs.isEmpty
            ? ""
            : participants.filter { failedMemberIDs.contains($0.id) }
                .map { "- \($0.name)" }.joined(separator: "\n")

        let summaryUserPrompt = """
        原始问题：\(question)

        全部发言记录：
        \(summaryTranscript)

        已识别分歧：
        \(disagreementsText)

        请严格按系统提示中的 5 项 JSON Schema 输出。
        """

        var summaryResult: StructuredResult?
        do {
            let hostProvider = Self.resolveProvider(for: host, providers: providers)
            let baseSystemPrompt = MemberPromptBuilder.hostSummaryPrompt(question: question, failedSummary: failedSummary)
            let text = try await callHost(
                provider: hostProvider,
                host: host,
                config: config,
                systemPrompt: baseSystemPrompt,
                userPrompt: summaryUserPrompt,
                temperature: 0.2,
                maxTokens: 4096,
                expectsJSON: true
            )
            let parsed = StructuredResultParser.parse(text)
            let needsRetry = parsed.parseStrategy == .plainTextFallback
                || parsed.parseStrategy == .sectionFallback
                || (parsed.consensus.isEmpty && parsed.keyDisagreements.isEmpty
                    && parsed.reasoningBasis.isEmpty && parsed.risksAndOpenQuestions.isEmpty)
            let finalParsed: StructuredResult
            if needsRetry {
                let retryPrompt = baseSystemPrompt
                    + "\n\n重要：上一次输出被截断或格式不正确。请重新输出一个简短、完整、可解析的 JSON 对象，5 项字段全部给出，每项最多 2 条、每条不超过 60 字，不要输出 Markdown 围栏或额外说明。"
                let retryText = try await callHost(
                    provider: hostProvider,
                    host: host,
                    config: config,
                    systemPrompt: retryPrompt,
                    userPrompt: summaryUserPrompt,
                    temperature: 0.1,
                    maxTokens: 4096,
                    expectsJSON: true
                )
                finalParsed = StructuredResultParser.parse(retryText)
            } else {
                finalParsed = parsed
            }
            summaryResult = finalParsed
            box.yield(.summaryParsed(finalParsed))
        } catch let error as NetworkError {
            if case .unauthorized = error,
               let provider = Self.resolveProvider(for: host, providers: providers) {
                vault.invalidate(account: provider.keychainAccount)
            }
            let fallback = StructuredResultParser.parse("")
            summaryResult = fallback
            box.yield(.summaryParsed(fallback))
        } catch {
            let fallback = StructuredResultParser.parse("")
            summaryResult = fallback
            box.yield(.summaryParsed(fallback))
        }

        try? await writer.finalizeSession(sessionID, result: summaryResult, status: .completed, usage: usage)
        if let snapshot = try? await sessionRepository.fetch(id: sessionID) {
            box.yield(.finished(snapshot))
        } else {
            box.yield(.phaseChanged(.done))
        }
        _ = defaultProvider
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

    private func formatTranscript(turns: [Turn], budget: Int) -> String {
        let maxChars = max(1000, budget)
        let lines: [String] = turns.map { turn in
            let body = String(turn.content.prefix(1000))
            return "[T\(DateFormatting.shortID(turn.id))] \(turn.memberName)(R\(turn.roundIndex)/\(turn.kind.rawValue))：\(body)"
        }
        let initialLines = zip(turns, lines).filter { $0.0.roundIndex == 0 }.map { $0.1 }
        let recentLines = zip(turns, lines).filter { $0.0.roundIndex > 0 }.map { $0.1 }.reversed()
        var selectedInitial: [String] = []
        var used = 0
        for line in initialLines {
            guard used + line.count <= maxChars else { break }
            selectedInitial.append(line)
            used += line.count + 1
        }
        var selectedRecent: [String] = []
        for line in recentLines {
            guard used + line.count <= maxChars else { break }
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

    nonisolated private static func buildSummonUserPrompt(
        question: String,
        disagreement: Disagreement?,
        targetQuote: String,
        instruction: String,
        mode: SummonMode
    ) -> String {
        let disagreementText = disagreement.map { "分歧主题：\($0.title)\n分歧实质：\($0.detail)" } ?? "分歧主题：观点交叉核对"
        let modeText = mode == .challenge ? "请提出质询" : "请正面回应"
        return """
        原始问题：\(question)

        \(disagreementText)

        目标成员原话引用：
        \(targetQuote)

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
