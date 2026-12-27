import Foundation
import SwiftData

/// Composition Root：唯一负责组装容器、Repository、网络与安全依赖。
@MainActor
@Observable
final class AppContainer {
    let modelContainer: ModelContainer
    let memberRepository: SwiftDataMemberRepository
    let providerRepository: SwiftDataProviderRepository
    let sessionRepository: SwiftDataSessionRepository
    let settingsRepository: SwiftDataSettingsRepository
    let keychain: KeychainService
    let auth: LocalAuthService
    let vault: SecretVault
    let httpClient: URLSessionHTTPClient
    let reachability: ReachabilityMonitor
    let scheduler: RequestScheduler
    let factory: LLMClientFactoryImpl
    let orchestrator: DiscussionOrchestrator

    var settings: AppSettings = AppSettings(config: DiscussionConfig())
    var lastSecurityMessage: String?

    init(memoryOnly: Bool = false) {
        let container: ModelContainer
        if let disk = try? SwiftDataContainer.make(memoryOnly: memoryOnly) {
            container = disk
        } else {
            RedactedLogger.error("SwiftData 磁盘容器初始化失败，降级为内存容器")
            guard let memory = try? SwiftDataContainer.make(memoryOnly: true) else {
                fatalError("SwiftData 内存容器无法创建，请检查 @Model schema 定义")
            }
            container = memory
        }
        self.modelContainer = container
        self.memberRepository = SwiftDataMemberRepository(container: container)
        self.providerRepository = SwiftDataProviderRepository(container: container)
        self.sessionRepository = SwiftDataSessionRepository(container: container)
        self.settingsRepository = SwiftDataSettingsRepository(container: container)
        let keychain = KeychainService()
        self.keychain = keychain
        self.auth = LocalAuthService()
        self.vault = SecretVault(keychain: keychain)
        let http = URLSessionHTTPClient()
        self.httpClient = http
        let reachability = ReachabilityMonitor()
        self.reachability = reachability
        reachability.start()
        self.scheduler = RequestScheduler(
            globalMaxConcurrent: 6,
            isOnline: { reachability.isConnected },
            onRateLimited: nil
        )
        let factory = LLMClientFactoryImpl(vault: self.vault, http: http)
        self.factory = factory
        self.orchestrator = DiscussionOrchestrator(
            factory: factory,
            vault: self.vault,
            writer: self.sessionRepository,
            scheduler: self.scheduler,
            providerRepository: self.providerRepository,
            sessionRepository: self.sessionRepository
        )
    }

    func bootstrap() async {
        do {
            try await memberRepository.seedBuiltInsIfNeeded()
            try await providerRepository.seedBuiltInsIfNeeded()
            settings = try await settingsRepository.load()
        } catch {
            RedactedLogger.error("初始化失败：\(error.localizedDescription)")
        }
    }

    func unlockVault(interactive: Bool = true) async throws {
        let providers = (try? await providerRepository.fetchAll()) ?? []
        if interactive {
            try await auth.evaluate(reason: "验证身份以解锁本机保存的 API Key")
        }
        try vault.unlock(accounts: providers.map { $0.keychainAccount })
        lastSecurityMessage = nil
    }

    /// 回到前台时按用户设置恢复内存密钥：要求重新解锁则弹生物识别，否则静默从钥匙串回填。
    func restoreVaultOnForeground() async throws {
        guard !vault.isUnlocked else { return }
        try await unlockVault(interactive: settings.requireBiometry)
    }

    func lockSecrets() {
        vault.lock()
    }

    func saveSettings(_ newSettings: AppSettings) {
        settings = newSettings
        Task {
            try? await settingsRepository.save(newSettings)
            await scheduler.updateGlobalLimit(newSettings.config.globalMaxConcurrent)
        }
    }
}
