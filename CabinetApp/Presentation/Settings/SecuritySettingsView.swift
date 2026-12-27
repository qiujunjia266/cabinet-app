import SwiftUI

struct SecuritySettingsView: View {
    @Environment(AppContainer.self) private var container
    @State private var message: String?

    var body: some View {
        Form {
            Section("生物识别") {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("设备所有者验证")
                            .font(Theme.subheadline)
                        Text("真机使用 LocalAuthentication.deviceOwnerAuthentication；模拟器调试时自动降级跳过。")
                            .font(Theme.caption2)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } icon: {
                    Image(systemName: container.auth.isAvailable ? "faceid" : "lock.slash")
                        .foregroundStyle(Theme.brand)
                }
                Toggle("前台返回时要求重新解锁", isOn: Binding(
                    get: { container.settings.requireBiometry },
                    set: { var s = container.settings; s.requireBiometry = $0; container.saveSettings(s) }
                ))
            }

            Section("密钥生命周期") {
                InfoNotice(
                    kind: .info,
                    message: "API Key 仅保存在本机钥匙串（WhenUnlockedThisDeviceOnly，不进 iCloud 备份）。讨论期间从内存解锁态读取；退到后台或锁屏立即清零，回到前台后按上方生物识别设置自动恢复，讨论会暂停等待解锁而不是报「未配置」。"
                )
                Button("立即锁库", role: .destructive) {
                    container.lockSecrets()
                    message = "内存密钥已清零，下次讨论前需重新解锁"
                }
                Button("重新解锁") {
                    Task {
                        do {
                            try await container.unlockVault()
                            message = "已解锁"
                        } catch {
                            message = ErrorMessage.text(for: error)
                        }
                    }
                }
                if let message {
                    InfoNotice(kind: .success, message: message)
                }
            }

            Section("脱敏说明") {
                InfoNotice(
                    kind: .info,
                    message: "日志自动屏蔽 Authorization、x-api-key 与 sk- 开头的密钥；SwiftData 与分享导出使用白名单字段，绝不包含任何 Key。"
                )
            }
        }
        .navigationTitle("安全与密钥")
    }
}
