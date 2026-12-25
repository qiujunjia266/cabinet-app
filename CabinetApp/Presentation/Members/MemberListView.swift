import SwiftUI

@MainActor
@Observable
final class MemberListViewModel {
    var members: [Member] = []
    var providers: [ProviderConfig] = []
    var errorMessage: String?

    func load(container: AppContainer) async {
        do {
            members = try await container.memberRepository.fetchAll()
            providers = try await container.providerRepository.fetchAll()
            errorMessage = nil
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
    }

    func setEnabled(_ member: Member, enabled: Bool, container: AppContainer) async {
        var updated = member
        updated.isEnabled = enabled
        updated.updatedAt = Date()
        try? await container.memberRepository.save(updated)
        members = (try? await container.memberRepository.fetchAll()) ?? members
    }

    func restoreBuiltIns(container: AppContainer) async {
        do {
            try await container.memberRepository.restoreBuiltIns()
            await load(container: container)
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
    }
}

struct MemberListView: View {
    @Environment(AppContainer.self) private var container
    @State private var viewModel = MemberListViewModel()
    @State private var editingMember: Member?
    @State private var showNewMember = false
    @State private var showRestoreConfirm = false

    var body: some View {
        List {
            if let error = viewModel.errorMessage {
                Section { Text(error).foregroundStyle(Theme.danger) }
            }
            ForEach(tiers, id: \.self) { tier in
                Section(tierTitle(tier)) {
                    ForEach(viewModel.members.filter { $0.tier == tier }) { member in
                        NavigationLink {
                            MemberDetailView(member: member, viewModel: viewModel, onEdit: { editingMember = $0 })
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(member.name).font(.subheadline.weight(.semibold))
                                    Text(member.roleDefinition)
                                        .font(Theme.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer()
                                StatusBadge(kind: .plain(member.isBuiltIn ? "预设" : "自定义",
                                                         member.isBuiltIn ? Theme.info : Theme.success))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("内阁成员")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("恢复预设") { showRestoreConfirm = true } }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNewMember = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editingMember) { member in
            NavigationStack { MemberEditorView(member: member) }
        }
        .sheet(isPresented: $showNewMember) {
            NavigationStack { MemberEditorView(member: nil) }
        }
        .alert("恢复 16 位预设成员？", isPresented: $showRestoreConfirm) {
            Button("取消", role: .cancel) {}
            Button("恢复", role: .destructive) {
                Task { await viewModel.restoreBuiltIns(container: container) }
            }
        } message: {
            Text("将重置所有内置成员的设定（自定义成员不会删除）。")
        }
        .task { await viewModel.load(container: container) }
        .refreshable { await viewModel.load(container: container) }
    }

    private var tiers: [MemberTier] { [.core, .specialist, .custom] }

    private func tierTitle(_ tier: MemberTier) -> String {
        switch tier {
        case .core: return "核心内阁（人生飞轮）"
        case .specialist: return "专项顾问"
        case .custom: return "自定义成员"
        }
    }
}

struct MemberDetailView: View {
    let member: Member
    let viewModel: MemberListViewModel
    let onEdit: (Member) -> Void
    @Environment(AppContainer.self) private var container

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                Toggle("参与讨论", isOn: Binding<Bool>(
                    get: { member.isEnabled },
                    set: { newValue in applyEnabled(newValue) }
                ))
                .padding()
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))

                MemberPresetSectionView(member: member) { copy in
                    Task { try? await container.memberRepository.save(copy) }
                }
            }
            .padding()
        }
        .navigationTitle(member.shortName)
        .toolbar {
            Button("编辑") { onEdit(member) }
        }
    }

    @MainActor
    private func applyEnabled(_ enabled: Bool) {
        Task { await viewModel.setEnabled(member, enabled: enabled, container: container) }
    }
}
