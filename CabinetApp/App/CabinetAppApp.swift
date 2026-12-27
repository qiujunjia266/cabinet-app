import SwiftUI

@main
struct CabinetAppApp: App {
    @State private var container = AppContainer()
    @State private var router = AppRouter()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(container)
                .environment(router)
        }
    }
}

struct RootView: View {
    @Environment(AppContainer.self) private var container
    @Environment(AppRouter.self) private var router
    @State private var showBiometryGate = false
    @State private var biometricError: String?

    var body: some View {
        TabView(selection: Bindable(router).selectedTab) {
            NavigationStack {
                DiscussionLaunchView()
            }
            .tabItem {
                Label("发起讨论", systemImage: "bubble.left.and.bubble.right")
            }
            .tag(AppRouter.Tab.launch)

            NavigationStack {
                HistoryListView()
            }
            .tabItem {
                Label("历史复盘", systemImage: "clock.arrow.circlepath")
            }
            .tag(AppRouter.Tab.history)

            NavigationStack {
                MemberListView()
            }
            .tabItem {
                Label("内阁成员", systemImage: "person.3")
            }
            .tag(AppRouter.Tab.members)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
            .tag(AppRouter.Tab.settings)
        }
        .tint(Theme.brand)
        .fullScreenCover(isPresented: Bindable(router).showLiveView) {
            if let sessionID = router.activeSessionID {
                NavigationStack {
                    DiscussionLiveView(sessionID: sessionID)
                }
            }
        }
        .fullScreenCover(isPresented: $showBiometryGate) {
            BiometryGateView(
                errorMessage: biometricError,
                onUnlock: {
                    do {
                        try await container.unlockVault()
                        showBiometryGate = false
                        biometricError = nil
                    } catch {
                        biometricError = error.localizedDescription
                    }
                }
            )
        }
        .task {
            await container.bootstrap()
            do {
                try await container.unlockVault()
            } catch {
                if container.settings.requireBiometry {
                    biometricError = error.localizedDescription
                    showBiometryGate = true
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // 锁屏/退后台立即清零内存密钥，安全等级保持不变
                container.lockSecrets()
            case .active:
                // 回到前台必须重新载入内存密钥，否则在途讨论会把「已锁屏」误报为「未配置 API Key」
                guard !container.vault.isUnlocked else { return }
                Task {
                    do {
                        try await container.restoreVaultOnForeground()
                        showBiometryGate = false
                        biometricError = nil
                    } catch {
                        if container.settings.requireBiometry {
                            biometricError = error.localizedDescription
                            showBiometryGate = true
                        }
                    }
                }
            default:
                break
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
}
