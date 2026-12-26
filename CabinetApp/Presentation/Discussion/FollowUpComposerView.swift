import SwiftUI

/// 围绕同一问题继续讨论的发起面板：自由追问 / 指定任意角色二次辩论 / 指定角色补充质询。
struct FollowUpComposerView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let session: SessionSnapshot
    let onStart: (FollowUpRequest) -> Void

    @State private var mode: FollowUpMode = .debate
    @State private var selectedMemberIDs: Set<UUID> = []
    @State private var text: String = ""
    @State private var members: [Member] = []
    @State private var providers: [ProviderConfig] = []
    @State private var unresolvedCount: Int = 0
    @State private var showConclusion = false

    private let quickPrompts = [
        "针对结论中最大的分歧展开二次辩论",
        "请各方给出可检验的依据与反面情形",
        "如果最关键的前提不成立，结论会如何变化？",
        "补充此前被忽略的风险与待确认事项"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacingLoose) {
                    VStack(alignment: .leading, spacing: Theme.spacingTight) {
                        Text("围绕同一问题继续讨论").font(Theme.title)
                        Text("不会新建讨论：本轮发言会追加到同一场记录，并基于全部发言重新更新五部分结构化结论。")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("原始问题").font(Theme.sectionTitle)
                        Text(session.question).font(Theme.body).textSelection(.enabled)
                    }
                    .padding()
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))

                    if let result = session.result {
                        DisclosureGroup("参考上一版结构化结论", isExpanded: $showConclusion) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(result.finalConclusion).font(Theme.caption).textSelection(.enabled)
                                Text("关键分歧：\(result.keyDisagreements.joined(separator: "；"))")
                                    .font(Theme.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                Text("风险与待确认：\(result.risksAndOpenQuestions.joined(separator: "；"))")
                                    .font(Theme.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            .padding(.top, 8)
                        }
                        .font(Theme.sectionTitle)
                        .padding()
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("讨论方式").font(Theme.sectionTitle)
                        Picker("讨论方式", selection: $mode) {
                            Text("自由追问").tag(FollowUpMode.question)
                            Text("指定角色辩论").tag(FollowUpMode.debate)
                            Text("补充质询").tag(FollowUpMode.challenge)
                        }
                        .pickerStyle(.segmented)
                        Text(modeDescription)
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondaryText)
                        Text("当前未闭环质疑：\(unresolvedCount) 条；输入含「收尾 / 未闭环 / 逐条回应」将执行逐条回应而非新增质疑。")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.info)
                        if !closureHint.isEmpty {
                            Text(closureHint)
                                .font(Theme.caption.weight(.medium))
                                .foregroundStyle(Theme.accent)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(mode == .question
                                 ? "指定角色（可选，已选 \(selectedMemberIDs.count) 位）"
                                 : "点名角色（已选 \(selectedMemberIDs.count) 位）").font(Theme.sectionTitle)
                            Spacer()
                            Button("全选") { selectedMemberIDs = Set(members.map { $0.id }) }
                                .font(Theme.caption)
                            Button("清空") { selectedMemberIDs.removeAll() }
                                .font(Theme.caption)
                        }
                        ForEach(members) { member in
                                HStack {
                                    Button {
                                        if selectedMemberIDs.contains(member.id) {
                                            selectedMemberIDs.remove(member.id)
                                        } else {
                                            selectedMemberIDs.insert(member.id)
                                        }
                                    } label: {
                                        Image(systemName: selectedMemberIDs.contains(member.id)
                                              ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(Theme.accent)
                                    }
                                    .buttonStyle(.plain)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(member.name).font(.subheadline.weight(.medium))
                                            if member.id == session.hostMemberID {
                                                Text("主持人").font(Theme.caption2).foregroundStyle(Theme.info)
                                            }
                                        }
                                        Text(member.roleDefinition)
                                            .font(Theme.caption)
                                            .foregroundStyle(Theme.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if selectedMemberIDs.contains(member.id) {
                                        selectedMemberIDs.remove(member.id)
                                    } else {
                                        selectedMemberIDs.insert(member.id)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        Text("可点名任意一名或多名角色，含主持人（主持人本轮将以成员身份发言）；仅点名 1 位时会自动安排一位对立角色发起交叉质询。")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(mode == .question ? "你的追问（必填）" : "补充说明 / 具体指令（选填）")
                            .font(Theme.sectionTitle)
                        TextEditor(text: $text)
                            .frame(minHeight: 100)
                            .padding(8)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickPrompts, id: \.self) { prompt in
                                    Button {
                                        text = text.isEmpty ? prompt : text + "\n" + prompt
                                    } label: {
                                        Text(prompt)
                                            .font(Theme.caption)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(Theme.accent.opacity(0.10), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if let error = validationError {
                        Text(error).font(Theme.caption).foregroundStyle(Theme.warning)
                    }

                    if !membersMissingKey.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(missingKeyMessage)
                                .font(Theme.caption)
                                .foregroundStyle(Theme.warning)
                            Button("排除缺 Key 成员") {
                                selectedMemberIDs.subtract(membersMissingKey.map { $0.id })
                            }
                            .font(Theme.caption)
                        }
                        .padding()
                        .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    }

                    Button {
                        onStart(draftRequest)
                        dismiss()
                    } label: {
                        Text("发起本轮讨论")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                            .foregroundStyle(.white)
                    }
                    .disabled(validationError != nil)
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("继续讨论")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                let all = (try? await container.memberRepository.fetchAll()) ?? []
                let allowed = Set(session.participantIDs)
                members = all.filter { allowed.contains($0.id) || $0.id == session.hostMemberID }
                    .sorted { $0.sortOrder < $1.sortOrder }
                providers = (try? await container.providerRepository.fetchAll()) ?? []
                unresolvedCount = DiscussionOrchestrator.challengeLedger(from: session.turns)
                    .filter { !$0.isClosed }.count
            }
            .onChange(of: mode) { _, newValue in
                if newValue == .question { selectedMemberIDs.removeAll() }
            }
        }
    }

    private var draftRequest: FollowUpRequest {
        FollowUpRequest(
            mode: mode,
            targetMemberIDs: members.filter { selectedMemberIDs.contains($0.id) }.map { $0.id },
            text: text,
            priorConclusion: session.result?.finalConclusion
        )
    }

    private var isClosureIntent: Bool {
        let intent = draftRequest.outcomeIntent
        return intent == .closeUnresolved || intent == .closeSpecific
    }

    private var closureHint: String {
        switch draftRequest.outcomeIntent {
        case .closeUnresolved:
            return "将执行收尾：对全部未闭环质疑逐条正面回应，而非新增质疑。"
        case .closeSpecific:
            return "将执行定向收尾：仅对指定成员或 [T短ID] 引用的未闭环质疑逐条回应，而非新增质疑。"
        case .newRound:
            return ""
        }
    }

    /// 与编排器一致的服务解析规则：优先 member.binding.providerID，否则取首个 provider
    private func resolvedProvider(for member: Member) -> ProviderConfig? {
        if let preferredID = member.binding.providerID,
           let match = providers.first(where: { $0.id == preferredID }) {
            return match
        }
        return providers.first
    }

    private var membersMissingKey: [Member] {
        let relevant = (isClosureIntent && selectedMemberIDs.isEmpty)
            ? members
            : members.filter { selectedMemberIDs.contains($0.id) }
        return relevant.filter { member in
            guard let provider = resolvedProvider(for: member) else { return true }
            return !container.vault.containsSecret(for: provider.keychainAccount)
        }
    }

    private var missingKeyMessage: String {
        guard !membersMissingKey.isEmpty else { return "" }
        let services = Array(Set(membersMissingKey.compactMap { resolvedProvider(for: $0)?.name })).sorted()
        let names = membersMissingKey.map { $0.name }.joined(separator: "、")
        return "以下服务尚未配置 API Key：\(services.isEmpty ? "未配置服务" : services.joined(separator: "、"))；缺失成员（\(names)）将记为失败发言，对应质疑会被标注为阻断。"
    }

    private var modeDescription: String {
        switch mode {
        case .question:
            return "由主持人围绕你的追问与上一版结论，点名最相关的成员继续讨论；也可在下方勾选指定角色。"
        case .debate:
            return "被点名角色互相质询，并在下一轮逐一正面回应，形成「质询 → 回应」完整交锋。"
        case .challenge:
            return "被点名角色围绕既有结论提出补充质询、反面情形或被忽略的依据。"
        }
    }

    private var validationError: String? {
        switch mode {
        case .question:
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedMemberIDs.isEmpty {
                return "请输入追问内容，或至少点名一位角色。"
            }
            return nil
        case .debate, .challenge:
            if selectedMemberIDs.isEmpty {
                return "请至少点名一位角色发起本轮讨论。"
            }
            return nil
        }
    }
}
