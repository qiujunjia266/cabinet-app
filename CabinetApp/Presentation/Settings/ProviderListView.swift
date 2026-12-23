import SwiftUI

struct ProviderListView: View {
    @Environment(AppContainer.self) private var container
    @State private var providers: [ProviderConfig] = []
    @State private var keyStatus: [String: Bool] = [:]
    @State private var showNew = false

    var body: some View {
        List {
            Section {
                ForEach(providers) { provider in
                    NavigationLink {
                        ProviderEditorView(provider: provider)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(provider.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                StatusBadge(kind: .plain(
                                    keyStatus[provider.keychainAccount] == true ? "已配置 Key" : "待填 Key",
                                    keyStatus[provider.keychainAccount] == true ? Theme.success : Theme.warning
                                ))
                            }
                            Text(provider.baseURLString)
                                .font(Theme.mono)
                                .foregroundStyle(Theme.secondaryText)
                            Text("默认模型：\(provider.defaultModel)")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            } header: {
                Text("全部可编辑（密钥独立存于钥匙串）")
            } footer: {
                Text("仅保存 Base URL、模型列表与非流式 /chat/completions 兼容配置；删除服务会同时清除对应钥匙串条目。")
            }
        }
        .navigationTitle("服务提供方")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNew = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showNew) {
            NavigationStack { ProviderEditorView(provider: nil) }
        }
        .task { await reload() }
    }

    private func reload() async {
        let loaded = (try? await container.providerRepository.fetchAll()) ?? []
        var status: [String: Bool] = [:]
        for provider in loaded {
            status[provider.keychainAccount] = container.vault.containsSecret(for: provider.keychainAccount)
        }
        providers = loaded
        keyStatus = status
    }
}
