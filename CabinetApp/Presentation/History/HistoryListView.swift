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
                Section { Text(error).foregroundStyle(Theme.danger) }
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
            }
            ForEach(viewModel.sessions) { session in
                NavigationLink {
                    SessionDetailView(sessionID: session.id)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(session.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            StatusBadge(kind: .status(session.status))
                        }
                        Text(session.question).font(Theme.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                        HStack(spacing: 10) {
                            Text(DateFormatting.string(from: session.createdAt))
                            Text("\(session.turns.count) 条发言")
                            Text("\(session.disagreements.count) 项分歧")
                        }
                        .font(Theme.caption2)
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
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
                    Text("暂无匹配的讨论记录").font(Theme.body).foregroundStyle(Theme.secondaryText)
                }
            }
        }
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
