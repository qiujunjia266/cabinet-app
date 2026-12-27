import SwiftUI

struct BiometryGateView: View {
    let errorMessage: String?
    let onUnlock: () async -> Void
    @State private var isWorking = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: Theme.spacingLoose) {
                BrandMark(size: 68)
                VStack(spacing: Theme.spacingTight) {
                    Text("解锁本机密钥库")
                        .font(Theme.display)
                        .multilineTextAlignment(.center)
                    Text("API Key 仅保存在本设备钥匙串中，验证通过后才载入内存用于本次讨论。后台或锁定时立即清零。")
                        .font(Theme.body)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let errorMessage {
                    InfoNotice(kind: .danger, title: "验证未通过", message: errorMessage)
                }
                #if targetEnvironment(simulator)
                InfoNotice(kind: .info, message: "模拟器调试模式：将跳过生物识别直接解锁。")
                #endif

                PrimaryActionButton(
                    title: "验证并解锁",
                    systemImage: "faceid",
                    isLoading: isWorking
                ) {
                    isWorking = true
                    Task {
                        await onUnlock()
                        isWorking = false
                    }
                }
            }
            .padding(Theme.spacingLoose)
            .readableWidth(maxWidth: 420)
        }
    }
}
