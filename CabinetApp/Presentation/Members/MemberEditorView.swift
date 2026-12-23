import SwiftUI

struct MemberEditorView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss

    let member: Member?
    @State private var draft: Member
    @State private var mentalModelsText: String
    @State private var heuristicsText: String
    @State private var scenariosText: String
    @State private var warningsText: String
    @State private var triggersText: String
    @State private var providers: [ProviderConfig] = []
    @State private var errorMessage: String?

    init(member: Member?) {
        self.member = member
        let initial = member ?? Member(
            id: UUID(),
            name: "",
            shortName: "",
            tier: .custom,
            roleDefinition: "",
            fusionLogic: nil,
            mentalModels: [],
            decisionHeuristics: [],
            scenarios: [],
            usageWarnings: [],
            triggerWords: [],
            promptOverride: nil,
            promptAppend: nil,
            isBuiltIn: false,
            isEnabled: true,
            sortOrder: 100,
            binding: ProviderBinding(),
            createdAt: Date(),
            updatedAt: Date()
        )
        _draft = State(initialValue: initial)
        _mentalModelsText = State(initialValue: initial.mentalModels.joined(separator: "\n"))
        _heuristicsText = State(initialValue: initial.decisionHeuristics.joined(separator: "\n"))
        _scenariosText = State(initialValue: initial.scenarios.joined(separator: "\n"))
        _warningsText = State(initialValue: initial.usageWarnings.joined(separator: "\n"))
        _triggersText = State(initialValue: initial.triggerWords.joined(separator: "、"))
    }

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("成员名称", text: $draft.name)
                TextField("简称", text: $draft.shortName)
                TextField("角色定位", text: $draft.roleDefinition, axis: .vertical)
                TextField("融合逻辑（可选）", text: Binding(
                    get: { draft.fusionLogic ?? "" },
                    set: { draft.fusionLogic = $0.isEmpty ? nil : $0 }
                ), axis: .vertical)
                Toggle("启用参与讨论", isOn: $draft.isEnabled)
            }

            Section("心智模型与启发式（每行一条）") {
                TextEditor(text: $mentalModelsText)
                    .frame(minHeight: 110)
                    .overlay(alignment: .topLeading) {
                        if mentalModelsText.isEmpty { Text("核心心智模型").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 4) }
                    }
                TextEditor(text: $heuristicsText)
                    .frame(minHeight: 80)
                    .overlay(alignment: .topLeading) {
                        if heuristicsText.isEmpty { Text("决策启发式").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 4) }
                    }
            }

            Section("适用场景、警告与触发词") {
                TextEditor(text: $scenariosText).frame(minHeight: 70)
                TextEditor(text: $warningsText).frame(minHeight: 70)
                TextField("触发词（以顿号分隔）", text: $triggersText)
            }

            Section("提示词定制") {
                TextEditor(text: Binding(
                    get: { draft.promptOverride ?? "" },
                    set: { draft.promptOverride = $0.isEmpty ? nil : $0 }
                )).frame(minHeight: 70)
                Text("自定义提示词将替代预设角色说明；追加提示词会附在讨论纪律之前。")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
                TextEditor(text: Binding(
                    get: { draft.promptAppend ?? "" },
                    set: { draft.promptAppend = $0.isEmpty ? nil : $0 }
                )).frame(minHeight: 70)
            }

            Section("模型绑定") {
                Picker("服务提供方", selection: Binding(
                    get: { draft.binding.providerID ?? UUID.zero },
                    set: { draft.binding.providerID = $0 == UUID.zero ? nil : $0 }
                )) {
                    Text("跟随默认").tag(UUID.zero)
                    ForEach(providers) { Text($0.name).tag($0.id) }
                }
                TextField("模型（留空使用提供方默认）", text: Binding(
                    get: { draft.binding.model ?? "" },
                    set: { draft.binding.model = $0.isEmpty ? nil : $0 }
                ))
                HStack {
                    Text("温度")
                    Slider(value: Binding(
                        get: { draft.binding.temperature ?? 0.7 },
                        set: { draft.binding.temperature = $0 }
                    ), in: 0...2, step: 0.05)
                    Text(String(format: "%.2f", draft.binding.temperature ?? 0.7))
                        .font(Theme.mono)
                }
                Stepper("最大 Token：\(draft.binding.maxTokens ?? 0)", value: Binding(
                    get: { draft.binding.maxTokens ?? 0 },
                    set: { draft.binding.maxTokens = $0 == 0 ? nil : $0 }
                ), in: 0...16000, step: 256)
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(Theme.danger)
                }
            }

            if member != nil {
                Section {
                    Button("删除成员", role: .destructive) {
                        Task {
                            guard let id = member?.id else { return }
                            try? await container.memberRepository.delete(id: id)
                            dismiss()
                        }
                    }
                }
            }
        }
        .navigationTitle(member == nil ? "新建成员" : "编辑成员")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
        }
        .task {
            providers = (try? await container.providerRepository.fetchAll()) ?? []
        }
    }

    private func save() {
        guard !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "请填写成员名称"
            return
        }
        var updated = draft
        updated.mentalModels = Self.lines(from: mentalModelsText)
        updated.decisionHeuristics = Self.lines(from: heuristicsText)
        updated.scenarios = Self.lines(from: scenariosText)
        updated.usageWarnings = Self.lines(from: warningsText, keepEmptyLines: true)
        updated.triggerWords = triggersText.components(separatedBy: CharacterSet(charactersIn: "、,，"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        updated.shortName = updated.shortName.isEmpty ? updated.name : updated.shortName
        updated.roleDefinition = updated.roleDefinition.isEmpty ? "自定义决策顾问" : updated.roleDefinition
        updated.updatedAt = Date()
        Task {
            do {
                try await container.memberRepository.save(updated)
                dismiss()
            } catch {
                errorMessage = ErrorMessage.text(for: error)
            }
        }
    }

    private static func lines(from text: String, keepEmptyLines: Bool = false) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { keepEmptyLines || !$0.isEmpty }
    }
}

private extension UUID {
    static let zero = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
}
