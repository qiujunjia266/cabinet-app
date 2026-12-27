import SwiftUI

struct ProviderEditorView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss

    let provider: ProviderConfig?
    @State private var draft: ProviderConfig
    @State private var apiKeyInput: String = ""
    @State private var modelsText: String
    @State private var keyAvailability: KeyAvailability = .missing
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    init(provider: ProviderConfig?) {
        self.provider = provider
        let initial = provider ?? ProviderConfig(
            id: UUID(),
            name: "",
            kind: .openAICompatible,
            baseURLString: "https://",
            keychainAccount: "",
            defaultModel: "",
            models: [],
            isBuiltIn: false,
            createdAt: Date()
        )
        _draft = State(initialValue: initial)
        _modelsText = State(initialValue: initial.models.joined(separator: "\n"))
    }

    var body: some View {
        Form {
            Section("服务配置") {
                TextField("名称", text: $draft.name)
                Picker("协议类型", selection: $draft.kind) {
                    Text("OpenAI 兼容").tag(ProviderKind.openAICompatible)
                    Text("Anthropic Messages").tag(ProviderKind.anthropicMessages)
                    Text("Google Gemini").tag(ProviderKind.googleGemini)
                }
                TextField("Base URL", text: $draft.baseURLString)
                    .keyboardType(.URL)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                TextField("默认模型", text: $draft.defaultModel)
                    .autocapitalization(.none)
                FormTextEditor(text: $modelsText, minHeight: 100, placeholder: "每行一个可选模型")
                Text("每行一个可选模型；Base URL 与模型列表均可自由编辑。")
                    .font(Theme.caption2)
                    .foregroundStyle(Theme.secondaryText)
            }

            Section("API Key（仅存本机钥匙串）") {
                SecureField("API Key", text: $apiKeyInput)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                if keyAvailability != .missing {
                    HStack {
                        StatusBadge(kind: .plain(
                            keyAvailability == .locked ? "已保存·待解锁" : "已保存密钥",
                            Theme.success
                        ))
                        Spacer()
                        Button("清除密钥", role: .destructive) { deleteKey() }
                            .font(Theme.caption)
                    }
                } else {
                    StatusBadge(kind: .plain("未保存密钥", Theme.warning))
                }
                InfoNotice(
                    kind: .info,
                    message: "保存时先进行生物识别验证，密钥写入 kSecAttrAccessibleWhenUnlockedThisDeviceOnly，不进入 iCloud 备份、日志或导出文件。"
                )
            }

            if let statusMessage {
                Section { InfoNotice(kind: .success, message: statusMessage) }
            }
            if let errorMessage {
                Section { InfoNotice(kind: .danger, message: errorMessage) }
            }

            if provider != nil {
                Section {
                    Button("删除此服务", role: .destructive) { deleteProvider() }
                }
            }
        }
        .navigationTitle(provider == nil ? "新增服务" : "编辑服务")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("保存") { save() } }
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        }
        .task {
            if draft.keychainAccount.isEmpty {
                draft.keychainAccount = "provider.\(draft.id.uuidString)"
            }
            keyAvailability = container.vault.availability(for: draft.keychainAccount)
        }
    }

    private func save() {
        guard !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "请填写服务名称"
            return
        }
        guard let url = URL(string: draft.baseURLString), url.scheme == "https" else {
            errorMessage = "请填写有效的 HTTPS Base URL（禁止明文 http 传输 API Key）"
            return
        }
        guard !draft.defaultModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "请填写默认模型"
            return
        }
        draft.keychainAccount = "provider.\(draft.id.uuidString)"
        draft.models = modelsText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        Task {
            do {
                if !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try await container.auth.evaluate(reason: "验证身份后保存 API Key 到本机钥匙串")
                    try container.vault.setSecret(
                        apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines),
                        for: draft.keychainAccount
                    )
                    apiKeyInput = ""
                    keyAvailability = .available
                }
                try await container.providerRepository.save(draft)
                statusMessage = "已保存"
                errorMessage = nil
                dismiss()
            } catch {
                errorMessage = ErrorMessage.text(for: error)
            }
        }
    }

    private func deleteKey() {
        Task {
            do {
                try await container.auth.evaluate(reason: "验证身份后删除本机保存的 API Key")
                try container.vault.deleteSecret(for: draft.keychainAccount)
                keyAvailability = .missing
                statusMessage = "密钥已删除"
            } catch {
                errorMessage = ErrorMessage.text(for: error)
            }
        }
    }

    private func deleteProvider() {
        Task {
            try? await container.providerRepository.delete(id: draft.id)
            try? container.vault.deleteSecret(for: draft.keychainAccount)
            dismiss()
        }
    }
}
