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
                    let configured = keyStatus[provider.keychainAccount] == true
                    NavigationLink {
                        ProviderEditorView(provider: provider)
                    } label: {
                        HStack(spacing: Theme.spacingTight) {
                            Image(systemName: "server.rack")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(configured ? Theme.success : Theme.brand)
                                .frame(width: 36, height: 36)
                                .background((configured ? Theme.success : Theme.brand).opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(provider.name).font(Theme.subheadline)
                                    Spacer(minLength: 0)
                                    StatusBadge(kind: .plain(
                                        configured ? "已配置 Key" : "待填 Key",
                                        configured ? Theme.success : Theme.warning
                                    ))
                                }
                                Text(provider.baseURLString)
                                    .font(Theme.mono)
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                                Text("默认模型：\(provider.defaultModel)")
                                    .font(Theme.caption2)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .padding(.vertical, Theme.spacingTight)
                    }
                }
            } header: {
                Text("全部可编辑（密钥独立存于钥匙串）")
            } footer: {
                Text("仅保存 Base URL、模型列表与非流式 /chat/completions 兼容配置；删除服务会同时清除对应钥匙串条目。")
            }
        }
        .listStyle(.insetGrouped)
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
