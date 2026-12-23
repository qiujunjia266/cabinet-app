import SwiftUI

struct BiometryGateView: View {
    let errorMessage: String?
    let onUnlock: () async -> Void
    @State private var isWorking = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: Theme.spacingLoose) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 56))
                    .foregroundStyle(Theme.accent)
                Text("解锁本机密钥库")
                    .font(Theme.title)
                Text("API Key 仅保存在本设备钥匙串中，验证通过后才载入内存用于本次讨论。后台或锁定时立即清零。")
                    .font(Theme.body)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                if let errorMessage {
                    Text(errorMessage)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                }
                #if targetEnvironment(simulator)
                Text("模拟器调试模式：将跳过生物识别直接解锁。")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warning)
                #endif
                Button {
                    isWorking = true
                    Task {
                        await onUnlock()
                        isWorking = false
                    }
                } label: {
                    HStack {
                        if isWorking { ProgressView() }
                        Text("验证并解锁")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    .foregroundStyle(.white)
                }
                .disabled(isWorking)
            }
            .padding(Theme.spacingLoose)
        }
    }
}
