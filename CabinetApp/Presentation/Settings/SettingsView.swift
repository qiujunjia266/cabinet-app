import SwiftUI

struct SettingsView: View {
    @Environment(AppContainer.self) private var container
    @State private var draft: AppSettings
    @State private var members: [Member] = []
    @State private var savedNotice: String?

    init() {
        _draft = State(initialValue: AppSettings(config: DiscussionConfig()))
    }

    var body: some View {
        Form {
            Section("主持人") {
                Picker("主持成员", selection: $draft.hostMemberID) {
                    Text("自动（默认第一位成员）").tag(UUID?.none)
                    ForEach(members) { Text($0.name).tag(Optional($0.id)) }
                }
                Toggle("允许主持人被点名发言", isOn: $draft.config.allowHostSelfSummon)
            }

            Section("讨论编排") {
                Stepper("质询轮数：\(draft.config.rounds)", value: $draft.config.rounds, in: 0...5)
                Stepper("每轮最多点名：\(draft.config.maxSummonsPerRound)", value: $draft.config.maxSummonsPerRound, in: 1...8)
                Stepper("单提供方并发：\(draft.config.maxConcurrentPerProvider)", value: $draft.config.maxConcurrentPerProvider, in: 1...8)
                Stepper("全局并发：\(draft.config.globalMaxConcurrent)", value: $draft.config.globalMaxConcurrent, in: 1...16)
                Stepper("请求超时：\(Int(draft.config.requestTimeout)) 秒", value: Binding(
                    get: { Int(draft.config.requestTimeout) },
                    set: { draft.config.requestTimeout = TimeInterval($0) }
                ), in: 10...300, step: 10)
                Stepper("失败重试：\(draft.config.retryAttempts) 次", value: $draft.config.retryAttempts, in: 0...5)
                Stepper("上下文字符预算：\(draft.config.transcriptCharBudget)", value: $draft.config.transcriptCharBudget, in: 4000...24000, step: 2000)
                Text("上下文按当前字符预算 \(draft.config.transcriptCharBudget) 裁剪，采用初轮全保留 + 最近轮优先，不做 tokenizer 计算。")
                    .font(Theme.caption2)
                    .foregroundStyle(Theme.secondaryText)
            }
            .font(Theme.subheadline)

            Section("配置与服务") {
                NavigationLink {
                    ProviderListView()
                } label: {
                    Label("服务提供方（5 家预设可编辑）", systemImage: "server.rack")
                }
                NavigationLink {
                    SecuritySettingsView()
                } label: {
                    Label("安全与密钥", systemImage: "lock.shield")
                }
            }

            if let savedNotice {
                Section {
                    InfoNotice(kind: .success, message: savedNotice)
                }
            }
        }
        .navigationTitle("设置")
        .toolbar {
            Button("保存") {
                container.saveSettings(draft)
                savedNotice = "设置已保存"
            }
        }
        .task {
            draft = container.settings
            members = (try? await container.memberRepository.fetchAll()) ?? []
        }
    }
}
