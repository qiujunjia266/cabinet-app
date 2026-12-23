import Foundation
import LocalAuthentication

struct LocalAuthService: BiometryAuthenticating, Sendable {
    var isAvailable: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        #endif
    }

    func evaluate(reason: String) async throws {
        #if targetEnvironment(simulator)
        // 模拟器无生物识别硬件，调试阶段允许跳过；真机始终走 deviceOwnerAuthentication。
        RedactedLogger.info("模拟器调试环境：跳过生物识别验证")
        return
        #else
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw NetworkError.biometryUnavailable
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            )
            guard success else { throw NetworkError.biometryDenied }
        } catch let error as NetworkError {
            throw error
        } catch {
            throw NetworkError.biometryDenied
        }
        #endif
    }
}
