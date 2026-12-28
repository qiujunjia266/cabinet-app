import SwiftUI

@MainActor
@Observable
final class DiscussionLiveViewModel {
    var session: SessionSnapshot?
    var turns: [Turn] = []
    var activeTurnIDs: Set<UUID> = []
    var disagreements: [Disagreement] = []
    var result: StructuredResult?
    var followUps: [FollowUpRecord] = []
    var currentPhase: DiscussionPhase = .initial
    var status: SessionStatus = .inProgress
    var hostDirective: String?
    var rateLimitHint: String?
    var errorMessage: String?
    private var driverTask: Task<Void, Never>?
    private var activeSessionID: UUID?

    func start(sessionID: UUID, container: AppContainer) async {
        guard activeSessionID != sessionID else { return }
        activeSessionID = sessionID
        let loaded = try? await container.sessionRepository.fetch(id: sessionID)
        apply(snapshot: loaded)
        guard let loaded else {
            errorMessage = "无法读取讨论记录"
            status = .failed
            return
        }
        // 已完成 / 已终止 / 失败的会话不再自动重跑初轮，改为等待用户发起追问或二次辩论
        guard status != .completed, status != .failed, status != .terminated else { return }
        let allMembers = (try? await container.memberRepository.fetchAll()) ?? []
        let selected = allMembers.filter { loaded.participantIDs.contains($0.id) }
        let chosen = selected.isEmpty ? allMembers : selected
        guard chosen.count >= 2,
              let host = allMembers.first(where: { $0.id == loaded.hostMemberID }) ?? chosen.first else {
            errorMessage = "参与成员不足，无法开始讨论"
            status = .failed
            return
        }
        var config = container.settings.config
        config.rounds = loaded.roundsConfigured
        status = .inProgress
        try? await container.sessionRepository.updateStatus(.inProgress, for: sessionID)

        let stream = await container.orchestrator.run(
            sessionID: sessionID,
            question: loaded.question,
            members: chosen,
            host: host,
            config: config
        )
        consume(stream, sessionID: sessionID, container: container)
    }

    /// 围绕同一会话发起追问 / 二次辩论 / 补充质询，追加发言并更新结论。
    func startFollowUp(sessionID: UUID, container: AppContainer, request: FollowUpRequest) async {
        guard let snapshot = try? await container.sessionRepository.fetch(id: sessionID) else {
            errorMessage = "无法读取讨论记录，请稍后重试"
            return
        }
        guard status != .inProgress && status != .paused else {
            errorMessage = "当前讨论仍在进行，请等待本轮结束后再发起追问"
            return
        }
        do {
            try await container.unlockVault()
        } catch {
            errorMessage = ErrorMessage.text(for: error)
            return
        }
        let allMembers = (try? await container.memberRepository.fetchAll()) ?? []
        let allowed = Set(snapshot.participantIDs)
        var chosen = allMembers.filter { allowed.contains($0.id) || $0.id == snapshot.hostMemberID }
        let requested = Set(request.targetMemberIDs)
        for member in allMembers where requested.contains(member.id) && !chosen.contains(where: { $0.id == member.id }) {
            chosen.append(member)
        }
        guard let host = allMembers.first(where: { $0.id == snapshot.hostMemberID }) ?? chosen.first else {
            errorMessage = "主持人不存在，无法继续讨论"
            return
        }
        var config = container.settings.config
        config.rounds = snapshot.roundsConfigured
        status = .inProgress
        currentPhase = .followUp
        errorMessage = nil
        rateLimitHint = nil
        hostDirective = nil

        let stream = await container.orchestrator.continueSession(
            sessionID: sessionID,
            baseQuestion: snapshot.question,
            members: chosen,
            host: host,
            config: config,
            request: request,
            snapshot: snapshot
        )
        consume(stream, sessionID: sessionID, container: container)
    }

    private func consume(
        _ stream: AsyncThrowingStream<DiscussionEvent, Error>,
        sessionID: UUID,
        container: AppContainer
    ) {
        driverTask?.cancel()
        driverTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                for try await event in stream {
                    self.handle(event)
                }
            } catch is CancellationError {
                return
            } catch {
                self.errorMessage = ErrorMessage.text(for: error)
                self.status = .failed
            }
            if let snapshot = try? await container.sessionRepository.fetch(id: sessionID) {
                self.apply(snapshot: snapshot)
                if snapshot.status == .completed || snapshot.status == .failed || snapshot.status == .terminated {
                    self.status = snapshot.status
                }
            }
        }
    }

    func cancelDriver() {
        driverTask?.cancel()
        driverTask = nil
    }

    func pause(sessionID: UUID, container: AppContainer) {
        status = .paused
        Task { await container.orchestrator.pause(sessionID: sessionID) }
    }

    func resume(sessionID: UUID, container: AppContainer) {
        status = .inProgress
        Task { await container.orchestrator.resume(sessionID: sessionID) }
    }

    func terminate(sessionID: UUID, container: AppContainer) {
        Task { await container.orchestrator.terminate(sessionID: sessionID) }
    }

    func reparse(_ updated: StructuredResult) {
        result = updated
    }

    private func apply(snapshot: SessionSnapshot?) {
        session = snapshot
        turns = snapshot?.turns ?? []
        disagreements = snapshot?.disagreements ?? []
        result = snapshot?.result
        followUps = snapshot?.followUps ?? []
        status = snapshot?.status ?? .inProgress
        currentPhase = snapshot?.phase ?? .initial
    }

    private func handle(_ event: DiscussionEvent) {
        switch event {
        case .phaseChanged(let phase):
            currentPhase = phase
        case .turnStarted(let turn):
            activeTurnIDs.insert(turn.id)
            if !turns.contains(where: { $0.id == turn.id }) { turns.append(turn) }
        case .turnCompleted(let turn):
            activeTurnIDs.remove(turn.id)
            upsert(turn)
            rateLimitHint = nil
        case .turnFailed(let turn, let error):
            activeTurnIDs.remove(turn.id)
            upsert(turn)
            if case .rateLimited = error {
                let attempt = (turn.failure?.retryCount ?? 0) + 1
                rateLimitHint = "限流中，第 \(attempt)/3 次重试"
            }
        case .disagreementsIdentified(let items):
            disagreements.append(contentsOf: items)
        case .hostDirective(let note):
            if let note, !note.isEmpty { hostDirective = note }
        case .summaryParsed(let parsed):
            result = parsed
        case .paused:
            status = .paused
        case .resumed:
            status = .inProgress
        case .terminated(let reason):
            status = .terminated
            errorMessage = reason
        case .finished(let snapshot):
            apply(snapshot: snapshot)
            status = snapshot.status
            currentPhase = .done
            activeTurnIDs.removeAll()
            rateLimitHint = nil
        }
    }

    private func upsert(_ turn: Turn) {
        if let index = turns.firstIndex(where: { $0.id == turn.id }) {
            turns[index] = turn
        } else {
            turns.append(turn)
        }
        turns.sort { $0.startedAt < $1.startedAt }
    }
}

struct DiscussionLiveView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var viewModel = DiscussionLiveViewModel()
    @State private var showTerminateConfirm = false
    @State private var showFollowUpComposer = false
    @State private var markdownFile: URL?
    @State private var jsonFile: URL?
    @State private var exportError: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    header
                    if let hint = viewModel.rateLimitHint {
                        InfoNotice(kind: .warning, title: "请求限流", message: hint)
                    }
                    if let directive = viewModel.hostDirective {
                        InfoNotice(kind: .info, title: "主持人指令", message: directive)
                    }
                    if !viewModel.followUps.isEmpty {
                        followUpsSection
                    }
                    if !viewModel.disagreements.isEmpty {
                        disagreementsSection
                    }
                    if let result = viewModel.result {
                        StructuredResultView(
                            result: result,
                            onReparse: { updated in viewModel.reparse(updated) },
                            onFollowUp: canStartFollowUp ? { showFollowUpComposer = true } : nil
                        )
                    }
                    ForEach(viewModel.turns) { turn in
                        TurnCardView(
                            turn: turn,
                            isActive: viewModel.activeTurnIDs.contains(turn.id),
                            targetName: targetName(for: turn.targetMemberID)
                        )
                        .id(turn.id)
                    }
                    if let error = viewModel.errorMessage {
                        InfoNotice(kind: .danger, message: error)
                    }
                    if canStartFollowUp {
                        PrimaryActionButton(
                            title: "继续讨论此问题 / 指定角色二次辩论",
                            systemImage: "bubble.left.and.bubble.right"
                        ) {
                            showFollowUpComposer = true
                        }
                    }
                }
                .padding(Theme.spacing)
                .readableWidth()
            }
            .background(Theme.background)
            .onChange(of: viewModel.turns.count) { _, _ in
                if let last = viewModel.turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
        .navigationTitle(viewModel.session?.title ?? "讨论进行中")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("返回") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if canControl {
                    if viewModel.status == .paused {
                        Button("继续") {
                            viewModel.resume(sessionID: sessionID, container: container)
                        }
                    } else {
                        Button("暂停") {
                            viewModel.pause(sessionID: sessionID, container: container)
                        }
                    }
                }
            }
            ToolbarItem(placement: .bottomBar) {
                if canControl {
                    Button("终止讨论", role: .destructive) { showTerminateConfirm = true }
                } else if canStartFollowUp {
                    HStack {
                        Button { showFollowUpComposer = true } label: {
                            Label("继续讨论", systemImage: "plus.bubble")
                        }
                        Spacer()
                        if let markdownFile, let jsonFile {
                            ShareLink(item: markdownFile) { Label("MD", systemImage: "square.and.arrow.up") }
                            ShareLink(item: jsonFile) { Label("JSON", systemImage: "doc.badge.gearshape") }
                        }
                    }
                } else if let markdownFile, let jsonFile {
                    ShareLink(item: markdownFile) { Label("导出 MD", systemImage: "square.and.arrow.up") }
                    ShareLink(item: jsonFile) { Label("导出 JSON", systemImage: "doc.badge.gearshape") }
                }
            }
        }
        .sheet(isPresented: $showFollowUpComposer) {
            if let snapshot = viewModel.session {
                FollowUpComposerView(session: snapshot) { request in
                    Task {
                        await viewModel.startFollowUp(sessionID: sessionID, container: container, request: request)
                    }
                }
            }
        }
        .alert("终止本次讨论？", isPresented: $showTerminateConfirm) {
            Button("取消", role: .cancel) {}
            Button("终止", role: .destructive) {
                viewModel.terminate(sessionID: sessionID, container: container)
            }
        } message: {
            Text("在途请求将被取消，已完成的发言与结论保留供复盘。")
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
        .onChange(of: viewModel.session) { _, snapshot in
            if let snapshot { prepareExportFiles(for: snapshot) }
        }
        .task {
            await viewModel.start(sessionID: sessionID, container: container)
            defer {
                viewModel.cancelDriver()
                if viewModel.status == .inProgress || viewModel.status == .paused {
                    Task { await container.orchestrator.terminate(sessionID: sessionID) }
                }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private var canControl: Bool {
        viewModel.status == .inProgress || viewModel.status == .paused
    }

    private var canStartFollowUp: Bool {
        !canControl && (viewModel.session != nil)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack {
                StatusBadge(kind: .phase(viewModel.currentPhase))
                StatusBadge(kind: .status(viewModel.status))
                Spacer(minLength: 0)
                if let usage = viewModel.session?.usage {
                    StatChip(text: "\(usage.promptTokens + usage.completionTokens) tok\(usage.isEstimated ? "（估算）" : "")")
                }
            }
            if let question = viewModel.session?.question {
                Text(question)
                    .font(Theme.title)
                    .lineSpacing(3)
                    .padding(.top, 4)
            }
            HStack(spacing: Theme.spacingTight) {
                StatChip(text: "\(viewModel.turns.filter { $0.status == .succeeded }.count) 条发言")
                StatChip(text: "\(viewModel.disagreements.count) 项分歧")
                StatChip(text: "\(viewModel.followUps.count) 次追问")
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
        .padding(Theme.spacing)
        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusLarge)
                .strokeBorder(Theme.gold.opacity(0.20), lineWidth: 0.75)
        )
        .shadow(color: Theme.shadowColor, radius: 6, x: 0, y: 2)
    }

    private var followUpsSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            SectionHeader("追问与二次辩论记录（\(viewModel.followUps.count)）",
                          systemImage: "bubble.left.and.bubble.right")
            ForEach(viewModel.followUps) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(modeTitle(item.mode)).font(Theme.subheadline)
                        Spacer()
                        Text(item.startRound == item.endRound
                             ? "R\(item.startRound)"
                             : "R\(item.startRound)–R\(item.endRound)")
                            .font(Theme.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    if item.targetMemberNames.count > 3 {
                        Label("点名：全员参与（\(item.targetMemberNames.count) 位）",
                              systemImage: "person.crop.circle.badge.checkmark")
                            .font(Theme.caption2)
                            .foregroundStyle(Theme.info)
                    } else if !item.targetMemberNames.isEmpty {
                        Label("点名：\(item.targetMemberNames.joined(separator: "、"))",
                              systemImage: "person.crop.circle.badge.checkmark")
                            .font(Theme.caption2)
                            .foregroundStyle(Theme.info)
                    }
                    if !item.text.isEmpty {
                        Text(item.text).font(Theme.caption).textSelection(.enabled)
                    }
                    Text(DateFormatting.string(from: item.createdAt))
                        .font(Theme.caption2)
                        .foregroundStyle(Theme.tertiaryText)
                }
                .surfaceCard(padding: Theme.spacing, radius: Theme.radiusMedium)
            }
        }
    }

    private var disagreementsSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            SectionHeader("主持人识别的分歧", systemImage: "bolt", tint: Theme.gold)
            ForEach(viewModel.disagreements) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.title).font(Theme.subheadline)
                        Spacer(minLength: 0)
                        StatusBadge(kind: .severity(item.severity))
                    }
                    Text(PlainLanguageNormalizer.applyGlossary(
                        PlainLanguageNormalizer.stripInternalMarkers(item.detail)
                    )).font(Theme.caption).foregroundStyle(Theme.secondaryText)
                }
                .surfaceCard(padding: Theme.spacing, radius: Theme.radiusMedium)
            }
        }
    }

    private func modeTitle(_ mode: FollowUpMode) -> String {
        switch mode {
        case .question: return "继续追问"
        case .debate: return "指定角色二次辩论"
        case .challenge: return "指定角色补充质询"
        }
    }

    private func targetName(for id: UUID?) -> String? {
        guard let id else { return nil }
        return viewModel.turns.first { $0.memberID == id }?.memberName
    }

    private func prepareExportFiles(for snapshot: SessionSnapshot) {
        do {
            markdownFile = try DiscussionExporter.makeTemporaryFile(
                content: DiscussionExporter.markdownText(for: snapshot),
                fileName: DiscussionExporter.fileName(for: snapshot, ext: "md")
            )
            jsonFile = try DiscussionExporter.makeTemporaryFile(
                content: DiscussionExporter.jsonText(for: snapshot),
                fileName: DiscussionExporter.fileName(for: snapshot, ext: "json")
            )
        } catch {
            exportError = ErrorMessage.text(for: error)
        }
    }
}
