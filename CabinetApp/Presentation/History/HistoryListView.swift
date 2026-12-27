import SwiftUI

@MainActor
@Observable
final class HistoryListViewModel {
    var sessions: [SessionSnapshot] = []
    var query: String = ""
    var statusFilter: SessionStatus?
    var errorMessage: String?

    func load(container: AppContainer) async {
        do {
            sessions = try await container.sessionRepository.fetchAll(query: query)
            if let statusFilter {
                sessions = sessions.filter { $0.status == statusFilter }
            }
            errorMessage = nil
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
    }

    func delete(_ session: SessionSnapshot, container: AppContainer) async {
        do {
            try await container.sessionRepository.delete(id: session.id)
            await load(container: container)
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
    }
}

struct HistoryListView: View {
    @Environment(AppContainer.self) private var container
    @State private var viewModel = HistoryListViewModel()
    @State private var selectedSessionID: UUID?

    var body: some View {
        List {
            if let error = viewModel.errorMessage {
                Section { InfoNotice(kind: .danger, message: error) }
            }
            Section {
                Picker("状态筛选", selection: $viewModel.statusFilter) {
                    Text("全部").tag(SessionStatus?.none)
                    Text("已完成").tag(Optional(SessionStatus.completed))
                    Text("进行中").tag(Optional(SessionStatus.inProgress))
                    Text("已暂停").tag(Optional(SessionStatus.paused))
                    Text("已终止").tag(Optional(SessionStatus.terminated))
                    Text("失败").tag(Optional(SessionStatus.failed))
                }
                .pickerStyle(.segmented)
                .font(Theme.caption2)
            } header: {
                Text("状态筛选")
            }
            ForEach(viewModel.sessions) { session in
                NavigationLink {
                    SessionDetailView(sessionID: session.id)
                } label: {
                    VStack(alignment: .leading, spacing: Theme.spacingTight) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.spacingTight) {
                            Text(session.title)
                                .font(Theme.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            StatusBadge(kind: .status(session.status))
                        }
                        Text(session.question)
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(2)
                            .lineSpacing(2)
                        HStack(spacing: Theme.spacingTight) {
                            StatChip(text: DateFormatting.string(from: session.createdAt))
                            StatChip(text: "\(session.turns.count) 条发言")
                            StatChip(text: "\(session.disagreements.count) 项分歧")
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.vertical, Theme.spacingTight)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deleteSession(session)
                    } label: {
                        Text("删除")
                    }
                }
            }
            if viewModel.sessions.isEmpty {
                Section {
                    VStack(spacing: Theme.spacingTight) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Theme.gold)
                        Text("暂无匹配的讨论记录")
                            .font(Theme.body)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.spacingSection)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("历史复盘")
        .searchable(text: $viewModel.query, prompt: "搜索标题、问题或最终结论")
        .task(id: viewModel.query) { await viewModel.load(container: container) }
        .refreshable { await viewModel.load(container: container) }
        .onChange(of: viewModel.statusFilter) { _, _ in Task { await viewModel.load(container: container) } }
    }

    @MainActor
    private func deleteSession(_ session: SessionSnapshot) {
        Task { await viewModel.delete(session, container: container) }
    }
}
