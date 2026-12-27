import SwiftUI

struct ProviderListView: View {
    @Environment(AppContainer.self) private var container
    @State private var providers: [ProviderConfig] = []
    @State private var keyStatus: [String: KeyAvailability] = [:]
    @State private var showNew = false

    var body: some View {
        List {
            Section {
                ForEach(providers) { provider in
                    let availability = keyStatus[provider.keychainAccount] ?? .missing
                    NavigationLink {
                        ProviderEditorView(provider: provider)
                    } label: {
                        HStack(spacing: Theme.spacingTight) {
                            Image(systemName: "server.rack")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(availability == .missing ? Theme.brand : Theme.success)
                                .frame(width: 36, height: 36)
                                .background((availability == .missing ? Theme.brand : Theme.success).opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(provider.name).font(Theme.subheadline)
                                    Spacer(minLength: 0)
                                    StatusBadge(kind: .plain(
                                        availability == .missing ? "待填 Key"
                                            : (availability == .locked ? "已保存·待解锁" : "已配置 Key"),
                                        availability == .missing ? Theme.warning : Theme.success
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
        var status: [String: KeyAvailability] = [:]
        for provider in loaded {
            status[provider.keychainAccount] = container.vault.availability(for: provider.keychainAccount)
        }
        providers = loaded
        keyStatus = status
    }
}
