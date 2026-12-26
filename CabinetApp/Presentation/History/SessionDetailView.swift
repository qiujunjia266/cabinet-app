import SwiftUI

struct SessionDetailView: View {
    @Environment(AppContainer.self) private var container
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var snapshot: SessionSnapshot?
    @State private var markdownFile: URL?
    @State private var jsonFile: URL?
    @State private var errorMessage: String?
    @State private var showDeleteConfirm = false
    @State private var localResult: StructuredResult?

    var body: some View {
        Group {
            if let snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.spacing) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                StatusBadge(kind: .status(snapshot.status))
                                StatusBadge(kind: .phase(snapshot.phase))
                                Spacer()
                                Text(DateFormatting.string(from: snapshot.createdAt))
                                    .font(Theme.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Text(snapshot.title).font(Theme.title)
                            Text("主持人：\(snapshot.hostMemberName) · 配置轮数：\(snapshot.roundsConfigured)")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text("原始问题：\(snapshot.question)")
                                .font(Theme.body)
                                .textSelection(.enabled)
                            Text("Token：入 \(snapshot.usage.promptTokens) / 出 \(snapshot.usage.completionTokens)\(snapshot.usage.isEstimated ? "（估算）" : "") · 总耗时 \(DateFormatting.duration(snapshot.usage.totalLatency))")
                                .font(Theme.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))

                        if let result = localResult ?? snapshot.result {
                            StructuredResultView(result: result) { updated in
                                localResult = updated
                            }
                        }

                        Button {
                            router.presentLive(sessionID: sessionID)
                        } label: {
                            HStack {
                                Image(systemName: "plus.bubble")
                                Text("对同一问题继续讨论 / 指定角色二次辩论")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                            .foregroundStyle(.white)
                        }

                        if !snapshot.followUps.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.spacingTight) {
                                Text("追问与二次辩论记录（\(snapshot.followUps.count)）").font(Theme.sectionTitle)
                                ForEach(snapshot.followUps) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(modeTitle(item.mode)).font(.subheadline.weight(.semibold))
                                            Spacer()
                                            Text("R\(item.startRound)–R\(item.endRound)")
                                                .font(Theme.caption2)
                                                .foregroundStyle(Theme.secondaryText)
                                        }
                                        if !item.targetMemberNames.isEmpty {
                                            Text("点名：\(item.targetMemberNames.joined(separator: "、"))")
                                                .font(Theme.caption)
                                                .foregroundStyle(Theme.info)
                                        }
                                        if !item.text.isEmpty {
                                            Text(item.text).font(Theme.caption).textSelection(.enabled)
                                        }
                                    }
                                    .padding()
                                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                                }
                            }
                        }

                        if !snapshot.disagreements.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.spacingTight) {
                                Text("分歧记录").font(Theme.sectionTitle)
                                ForEach(snapshot.disagreements) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(item.title).font(.subheadline.weight(.semibold))
                                            Spacer()
                                            StatusBadge(kind: .severity(item.severity))
                                        }
                                        Text(item.detail).font(Theme.caption)
                                        ForEach(item.positions, id: \.memberID) { position in
                                            Text("\(position.memberName)：\(position.stance)")
                                                .font(Theme.caption)
                                                .foregroundStyle(Theme.secondaryText)
                                        }
                                    }
                                    .padding()
                                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: Theme.spacingTight) {
                            Text("全部发言（\(snapshot.turns.count)）").font(Theme.sectionTitle)
                            ForEach(snapshot.turns) { turn in
                                TurnCardView(
                                    turn: turn,
                                    isActive: false,
                                    targetName: snapshot.turns.first { $0.memberID == turn.targetMemberID }?.memberName
                                )
                            }
                        }
                    }
                    .padding()
                }
            } else if let errorMessage {
                VStack(spacing: Theme.spacing) {
                    Text(errorMessage).foregroundStyle(Theme.danger)
                    Text("该讨论记录可能已被删除").font(Theme.caption).foregroundStyle(Theme.secondaryText)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("讨论复盘")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let markdownFile, let jsonFile {
                    ShareLink(item: markdownFile) { Label("MD", systemImage: "square.and.arrow.up") }
                    ShareLink(item: jsonFile) { Label("JSON", systemImage: "doc.badge.gearshape") }
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("删除记录", role: .destructive) { showDeleteConfirm = true }
            }
        }
        .alert("删除讨论记录？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    try? await container.sessionRepository.delete(id: sessionID)
                    dismiss()
                }
            }
        }
        .task { await load() }
    }

    private func modeTitle(_ mode: FollowUpMode) -> String {
        switch mode {
        case .question: return "继续追问"
        case .debate: return "指定角色二次辩论"
        case .challenge: return "指定角色补充质询"
        }
    }

    private func load() async {
        do {
            snapshot = try await container.sessionRepository.fetch(id: sessionID)
            if let snapshot { prepareExportFiles(for: snapshot) }
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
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
            errorMessage = ErrorMessage.text(for: error)
        }
    }
}
