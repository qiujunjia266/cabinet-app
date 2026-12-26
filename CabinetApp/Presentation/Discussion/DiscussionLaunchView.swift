import SwiftUI

@MainActor
@Observable
final class DiscussionLaunchViewModel {
    var question: String = ""
    var selectedMemberIDs: Set<UUID> = []
    var hostID: UUID?
    var rounds: Int = 2
    var members: [Member] = []
    var providers: [ProviderConfig] = []
    var missingKeyProviderNames: [String] = []
    var errorMessage: String?
    var isStarting = false

    func load(container: AppContainer) async {
        members = (try? await container.memberRepository.fetchAll()) ?? []
        providers = (try? await container.providerRepository.fetchAll()) ?? []
        if hostID == nil { hostID = container.settings.hostMemberID ?? members.first?.id }
        if rounds == 2 { rounds = container.settings.config.rounds }
        if selectedMemberIDs.isEmpty {
            selectedMemberIDs = Set(members.filter { $0.isEnabled }.prefix(4).map { $0.id })
        }
        refreshMissingKeys(container: container)
    }

    func refreshMissingKeys(container: AppContainer) {
        let defaultProvider = providers.first
        var result: [String] = []
        var checked = Set<UUID>()
        let relevant = members.filter { selectedMemberIDs.contains($0.id) || $0.id == hostID }
        for member in relevant where checked.insert(member.id).inserted {
            let provider = providers.first { $0.id == member.binding.providerID } ?? defaultProvider
            if let provider, !container.vault.containsSecret(for: provider.keychainAccount), !result.contains(provider.name) {
                result.append(provider.name)
            }
        }
        missingKeyProviderNames = result
    }

    func start(container: AppContainer, router: AppRouter) async {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "请输入要讨论的问题"
            return
        }
        var chosen = members.filter { selectedMemberIDs.contains($0.id) }
        if let hostID, let host = members.first(where: { $0.id == hostID }), !chosen.contains(where: { $0.id == host.id }) {
            chosen.append(host)
        }
        guard chosen.count >= 2 else {
            errorMessage = "请至少选择 2 位内阁成员参与讨论"
            return
        }
        guard let host = members.first(where: { $0.id == (hostID ?? chosen.first?.id) }) else {
            errorMessage = "请指定主持人"
            return
        }
        isStarting = true
        errorMessage = nil
        do {
            try await container.unlockVault()
            var config = container.settings.config
            config.rounds = rounds
            let sessionID = try await container.sessionRepository.createSession(
                question: question.trimmingCharacters(in: .whitespacesAndNewlines),
                host: host,
                participantIDs: chosen.map { $0.id },
                config: config
            )
            router.presentLive(sessionID: sessionID)
        } catch {
            errorMessage = ErrorMessage.text(for: error)
        }
        isStarting = false
    }
}

struct DiscussionLaunchView: View {
    @Environment(AppContainer.self) private var container
    @Environment(AppRouter.self) private var router
    @State private var viewModel = DiscussionLaunchViewModel()
    @State private var showPresetInfo: Member?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacingLoose) {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    Text("发起内阁讨论").font(Theme.title)
                    Text("独立初轮 → 主持人识别分歧与点名质询 → 五部分结构化结论 → 可继续追问或指定角色二次辩论")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("讨论问题").font(Theme.sectionTitle)
                    TextEditor(text: $viewModel.question)
                        .frame(minHeight: 110)
                        .padding(8)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    Text("示例：我该接受大厂稳定岗位，还是加入早期 AI 创业公司担任核心成员？")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("参与成员（已选 \(viewModel.selectedMemberIDs.count) 位）").font(Theme.sectionTitle)
                        Spacer()
                        Button("全选") { viewModel.selectedMemberIDs = Set(viewModel.members.map { $0.id }) }
                            .font(Theme.caption)
                        Button("仅核心") {
                            viewModel.selectedMemberIDs = Set(viewModel.members.filter { $0.tier == .core }.map { $0.id })
                        }
                        .font(Theme.caption)
                    }
                    ForEach(viewModel.members) { member in
                        HStack {
                            Button {
                                if viewModel.selectedMemberIDs.contains(member.id) {
                                    viewModel.selectedMemberIDs.remove(member.id)
                                } else {
                                    viewModel.selectedMemberIDs.insert(member.id)
                                }
                            } label: {
                                Image(systemName: viewModel.selectedMemberIDs.contains(member.id)
                                      ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.name).font(.subheadline.weight(.medium))
                                Text(member.roleDefinition).font(Theme.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Button {
                                showPresetInfo = member
                            } label: {
                                Image(systemName: "info.circle").foregroundStyle(Theme.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("主持人与轮次").font(Theme.sectionTitle)
                    Picker("主持人", selection: $viewModel.hostID) {
                        Text("自动（首位成员）").tag(UUID?.none)
                        ForEach(viewModel.members) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Stepper("质询轮数：\(viewModel.rounds)（0 表示仅初轮+汇总）", value: $viewModel.rounds, in: 0...5)
                }

                let missing = viewModel.missingKeyProviderNames
                if !missing.isEmpty {
                    Text("部分服务尚未配置 API Key：\(missing.joined(separator: "、"))。缺失成员将记为失败发言，不会中断全场。")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.warning)
                }

                if let error = viewModel.errorMessage {
                    Text(error).font(Theme.caption).foregroundStyle(Theme.danger)
                }

                Button {
                    Task { await viewModel.start(container: container, router: router) }
                } label: {
                    HStack {
                        if viewModel.isStarting { ProgressView() }
                        Text("开始讨论").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    .foregroundStyle(.white)
                }
                .disabled(viewModel.isStarting)
            }
            .padding()
        }
        .background(Theme.background)
        .sheet(item: $showPresetInfo) { member in
            NavigationStack {
                ScrollView { MemberPresetSectionView(member: member) { _ in }.padding() }
                    .navigationTitle(member.shortName)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("关闭") { showPresetInfo = nil } }
                    }
            }
        }
        .task { await viewModel.load(container: container) }
        .onChange(of: viewModel.selectedMemberIDs) { _, _ in viewModel.refreshMissingKeys(container: container) }
        .onChange(of: viewModel.hostID) { _, _ in viewModel.refreshMissingKeys(container: container) }
    }

}
