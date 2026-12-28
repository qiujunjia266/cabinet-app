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
                    VStack(alignment: .leading, spacing: Theme.spacingLoose) {
                        VStack(alignment: .leading, spacing: Theme.spacingTight) {
                            HStack {
                                StatusBadge(kind: .status(snapshot.status))
                                StatusBadge(kind: .phase(snapshot.phase))
                                Spacer(minLength: 0)
                                StatChip(text: DateFormatting.string(from: snapshot.createdAt))
                            }
                            Text(snapshot.title)
                                .font(Theme.display)
                                .padding(.top, 4)
                            HStack(spacing: Theme.spacingTight) {
                                StatChip(text: "主持人：\(snapshot.hostMemberName)")
                                StatChip(text: "配置轮数：\(snapshot.roundsConfigured)")
                                Spacer(minLength: 0)
                            }
                            Text("原始问题：\(snapshot.question)")
                                .font(Theme.body)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .padding(.top, 4)
                            Text("Token：入 \(snapshot.usage.promptTokens) / 出 \(snapshot.usage.completionTokens)\(snapshot.usage.isEstimated ? "（估算）" : "") · 总耗时 \(DateFormatting.duration(snapshot.usage.totalLatency))")
                                .font(Theme.caption2)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .padding(Theme.spacing)
                        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.radiusLarge)
                                .strokeBorder(Theme.gold.opacity(0.22), lineWidth: 0.75)
                        )
                        .overlay(alignment: .top) {
                            LinearGradient(
                                colors: [Theme.gold.opacity(0.65), Theme.gold.opacity(0.04)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(height: 3)
                            .padding(.horizontal, Theme.spacingLoose)
                            .cornerRadius(1.5)
                        }
                        .shadow(color: Theme.shadowColor, radius: 6, x: 0, y: 2)

                        if let result = localResult ?? snapshot.result {
                            StructuredResultView(result: result) { updated in
                                localResult = updated
                            }
                        }

                        PrimaryActionButton(
                            title: "对同一问题继续讨论 / 指定角色二次辩论",
                            systemImage: "plus.bubble"
                        ) {
                            router.presentLive(sessionID: sessionID)
                        }

                        if !snapshot.followUps.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.spacingTight) {
                                SectionHeader("追问与二次辩论记录（\(snapshot.followUps.count)）",
                                              systemImage: "bubble.left.and.bubble.right")
                                ForEach(snapshot.followUps) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(modeTitle(item.mode)).font(Theme.subheadline)
                                            Spacer(minLength: 0)
                                            Text(item.startRound == item.endRound
                                                 ? "R\(item.startRound)"
                                                 : "R\(item.startRound)–R\(item.endRound)")
                                                .font(Theme.caption2)
                                                .foregroundStyle(Theme.secondaryText)
                                        }
                                        if item.targetMemberNames.count > 3 {
                                            Text("点名：全员参与（\(item.targetMemberNames.count) 位）")
                                                .font(Theme.caption)
                                                .foregroundStyle(Theme.info)
                                        } else if !item.targetMemberNames.isEmpty {
                                            Text("点名：\(item.targetMemberNames.joined(separator: "、"))")
                                                .font(Theme.caption)
                                                .foregroundStyle(Theme.info)
                                        }
                                        if !item.text.isEmpty {
                                            Text(item.text).font(Theme.caption).textSelection(.enabled)
                                        }
                                    }
                                    .surfaceCard()
                                }
                            }
                        }

                        if !snapshot.disagreements.isEmpty {
                            VStack(alignment: .leading, spacing: Theme.spacingTight) {
                                SectionHeader("分歧记录", systemImage: "bolt", tint: Theme.gold)
                                ForEach(snapshot.disagreements) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(item.title).font(Theme.subheadline)
                                            Spacer(minLength: 0)
                                            StatusBadge(kind: .severity(item.severity))
                                        }
                                        Text(PlainLanguageNormalizer.applyGlossary(
                                            PlainLanguageNormalizer.stripInternalMarkers(item.detail)
                                        )).font(Theme.caption)
                                        ForEach(item.positions, id: \.memberID) { position in
                                            Text("\(position.memberName)：\(position.stance)")
                                                .font(Theme.caption)
                                                .foregroundStyle(Theme.secondaryText)
                                        }
                                    }
                                    .surfaceCard()
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: Theme.spacingTight) {
                            SectionHeader("全部发言（\(snapshot.turns.count)）", systemImage: "bubble.left.and.bubble.right.fill")
                            ForEach(snapshot.turns) { turn in
                                TurnCardView(
                                    turn: turn,
                                    isActive: false,
                                    targetName: snapshot.turns.first { $0.memberID == turn.targetMemberID }?.memberName
                                )
                            }
                        }
                    }
                    .padding(Theme.spacing)
                    .readableWidth()
                }
            } else if let errorMessage {
                VStack(spacing: Theme.spacing) {
                    InfoNotice(kind: .danger, title: "无法加载讨论记录", message: errorMessage)
                    Text("该讨论记录可能已被删除")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(Theme.spacing)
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
