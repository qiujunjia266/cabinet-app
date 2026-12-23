import SwiftUI

@MainActor
@Observable
final class DiscussionLiveViewModel {
    var session: SessionSnapshot?
    var turns: [Turn] = []
    var activeTurnIDs: Set<UUID> = []
    var disagreements: [Disagreement] = []
    var result: StructuredResult?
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
        session = loaded
        turns = loaded?.turns ?? []
        disagreements = loaded?.disagreements ?? []
        result = loaded?.result
        status = loaded?.status ?? .inProgress
        currentPhase = loaded?.phase ?? .initial

        guard status != .completed, status != .failed, status != .terminated else { return }
        let allMembers = (try? await container.memberRepository.fetchAll()) ?? []
        let selected = allMembers.filter { loaded?.participantIDs.contains($0.id) ?? true }
        let chosen = selected.isEmpty ? allMembers : selected
        guard chosen.count >= 2,
              let host = allMembers.first(where: { $0.id == loaded?.hostMemberID }) ?? chosen.first else {
            errorMessage = "参与成员不足，无法开始讨论"
            status = .failed
            return
        }
        var config = container.settings.config
        config.rounds = loaded?.roundsConfigured ?? config.rounds
        status = .inProgress
        try? await container.sessionRepository.updateStatus(.inProgress, for: sessionID)

        let stream = await container.orchestrator.run(
            sessionID: sessionID,
            question: loaded?.question ?? "",
            members: chosen,
            host: host,
            config: config
        )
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
                self.session = snapshot
                self.turns = snapshot.turns
                self.disagreements = snapshot.disagreements
                self.result = snapshot.result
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
            session = snapshot
            turns = snapshot.turns
            disagreements = snapshot.disagreements
            result = snapshot.result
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
    @State private var markdownFile: URL?
    @State private var jsonFile: URL?
    @State private var exportError: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    header
                    if let hint = viewModel.rateLimitHint {
                        Text(hint).font(Theme.caption).foregroundStyle(Theme.warning)
                    }
                    if let directive = viewModel.hostDirective {
                        HStack(alignment: .top) {
                            Image(systemName: "megaphone").foregroundStyle(Theme.info)
                            Text("主持人：\(directive)").font(Theme.caption)
                        }
                        .padding()
                        .background(Theme.info.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    }
                    if !viewModel.disagreements.isEmpty {
                        disagreementsSection
                    }
                    if let result = viewModel.result {
                        StructuredResultView(result: result) { updated in
                            viewModel.reparse(updated)
                        }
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
                        Text(error).font(Theme.caption).foregroundStyle(Theme.danger)
                    }
                }
                .padding()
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
                } else if let markdownFile, let jsonFile {
                    ShareLink(item: markdownFile) { Label("导出 MD", systemImage: "square.and.arrow.up") }
                    ShareLink(item: jsonFile) { Label("导出 JSON", systemImage: "doc.badge.gearshape") }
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
                Task { await container.orchestrator.terminate(sessionID: sessionID) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private var canControl: Bool {
        viewModel.status == .inProgress || viewModel.status == .paused
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack {
                StatusBadge(kind: .phase(viewModel.currentPhase))
                StatusBadge(kind: .status(viewModel.status))
                Spacer()
                if let usage = viewModel.session?.usage {
                    Text("\(usage.promptTokens + usage.completionTokens) tok\(usage.isEstimated ? "（估算）" : "")")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            if let question = viewModel.session?.question {
                Text(question).font(Theme.sectionTitle)
            }
            Text("已完成 \(viewModel.turns.filter { $0.status == .succeeded }.count) 条发言 · \(viewModel.disagreements.count) 项分歧")
                .font(Theme.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
    }

    private var disagreementsSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            Text("主持人识别的分歧").font(Theme.sectionTitle)
            ForEach(viewModel.disagreements) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.title).font(.subheadline.weight(.semibold))
                        Spacer()
                        StatusBadge(kind: .severity(item.severity))
                    }
                    Text(item.detail).font(Theme.caption).foregroundStyle(Theme.secondaryText)
                }
                .padding()
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
            }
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
