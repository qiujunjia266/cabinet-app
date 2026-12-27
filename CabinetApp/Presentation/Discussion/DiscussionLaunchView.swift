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
    var lockedKeyProviderNames: [String] = []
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
        var missing: [String] = []
        var locked: [String] = []
        var checked = Set<UUID>()
        let relevant = members.filter { selectedMemberIDs.contains($0.id) || $0.id == hostID }
        for member in relevant where checked.insert(member.id).inserted {
            let provider = providers.first { $0.id == member.binding.providerID } ?? defaultProvider
            guard let provider else { continue }
            switch container.vault.availability(for: provider.keychainAccount) {
            case .missing:
                if !missing.contains(provider.name) { missing.append(provider.name) }
            case .locked:
                if !locked.contains(provider.name) { locked.append(provider.name) }
            case .available:
                break
            }
        }
        missingKeyProviderNames = missing
        lockedKeyProviderNames = locked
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
                hero

                VStack(alignment: .leading, spacing: Theme.spacing) {
                    SectionHeader("讨论问题", systemImage: "text.bubble")
                    TextEditor(text: $viewModel.question)
                        .scrollContentBackground(.hidden)
                        .font(Theme.body)
                        .frame(minHeight: 120)
                        .padding(Theme.spacingTight)
                        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.radiusMedium)
                                .strokeBorder(Theme.hairline, lineWidth: 0.75)
                        )
                    Text("示例：我该接受大厂稳定岗位，还是加入早期 AI 创业公司担任核心成员？")
                        .font(Theme.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
                .surfaceCard()

                VStack(alignment: .leading, spacing: Theme.spacingTight) {
                    HStack(spacing: Theme.spacingTight) {
                        SectionHeader("参与成员（已选 \(viewModel.selectedMemberIDs.count) 位）",
                                      systemImage: "person.3.fill")
                        Spacer(minLength: 0)
                        Button("全选") { viewModel.selectedMemberIDs = Set(viewModel.members.map { $0.id }) }
                            .font(Theme.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.brandTint, in: Capsule())
                            .buttonStyle(.plain)
                        Button("仅核心") {
                            viewModel.selectedMemberIDs = Set(viewModel.members.filter { $0.tier == .core }.map { $0.id })
                        }
                        .font(Theme.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.brandTint, in: Capsule())
                        .buttonStyle(.plain)
                    }

                    ForEach(viewModel.members) { member in
                        let selected = viewModel.selectedMemberIDs.contains(member.id)
                        HStack(spacing: Theme.spacingTight) {
                            MemberAvatar(name: member.name, size: 36, isHost: member.id == viewModel.hostID)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.name).font(Theme.subheadline)
                                Text(member.roleDefinition)
                                    .font(Theme.caption2)
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button {
                                showPresetInfo = member
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryText)
                                    .frame(width: 32, height: 44)
                            }
                            .buttonStyle(.plain)
                            Button {
                                if selected {
                                    viewModel.selectedMemberIDs.remove(member.id)
                                } else {
                                    viewModel.selectedMemberIDs.insert(member.id)
                                }
                            } label: {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selected ? Theme.brand : Theme.tertiaryText)
                                    .frame(width: 36, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(selected ? "取消选择 \(member.name)" : "选择 \(member.name)")
                        }
                        .padding(.horizontal, Theme.spacingTight)
                        .frame(minHeight: 52)
                        .background(selected ? Theme.brandTint : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    }
                }
                .surfaceCard()

                VStack(alignment: .leading, spacing: Theme.spacing) {
                    SectionHeader("主持人与轮次", systemImage: "slider.horizontal.3")
                    Picker("主持人", selection: $viewModel.hostID) {
                        Text("自动（首位成员）").tag(UUID?.none)
                        ForEach(viewModel.members) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Stepper("质询轮数：\(viewModel.rounds)（0 表示仅初轮+汇总）", value: $viewModel.rounds, in: 0...5)
                        .font(Theme.subheadline)
                }
                .surfaceCard()

                let locked = viewModel.lockedKeyProviderNames
                if !locked.isEmpty {
                    InfoNotice(
                        kind: .info,
                        title: "密钥库已锁定，等待解锁",
                        message: "\(locked.joined(separator: "、")) 的 API Key 仍保存在本机；回到前台验证后自动恢复，不会记为未配置。"
                    )
                }

                let missing = viewModel.missingKeyProviderNames
                if !missing.isEmpty {
                    InfoNotice(
                        kind: .warning,
                        title: "部分服务尚未配置 API Key",
                        message: "\(missing.joined(separator: "、"))。缺失成员将记为失败发言，不会中断全场。"
                    )
                }

                if let error = viewModel.errorMessage {
                    InfoNotice(kind: .danger, message: error)
                }

                PrimaryActionButton(
                    title: "开始讨论",
                    systemImage: "sparkles",
                    isLoading: viewModel.isStarting
                ) {
                    Task { await viewModel.start(container: container, router: router) }
                }
            }
            .padding(Theme.spacing)
            .readableWidth()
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

    private var hero: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            HStack(spacing: Theme.spacing) {
                BrandMark(size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("发起内阁讨论")
                        .font(Theme.display)
                    Rectangle()
                        .fill(Theme.gold)
                        .frame(width: 36, height: 2)
                        .cornerRadius(1)
                }
                Spacer(minLength: 0)
            }
            Text("独立初轮 → 主持人识别分歧与点名质询 → 五部分结构化结论 → 可继续追问或指定角色二次辩论")
                .font(Theme.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.top, Theme.spacingTight)
    }
}
