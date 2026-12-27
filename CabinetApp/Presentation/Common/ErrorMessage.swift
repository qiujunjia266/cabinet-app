import Foundation

enum ErrorMessage {
    static func text(for error: Error) -> String {
        if let network = error as? NetworkError {
            return network.localizedDescription
        }
        if let keychain = error as? KeychainError {
            return keychain.localizedDescription
        }
        return "发生错误：\(error.localizedDescription)"
    }

    static func failureHint(code: String?, message: String?) -> String {
        guard let code else { return message ?? "请求失败" }
        switch code {
        case "rateLimited":
            return "限流中，等待退避后自动重试（\(message ?? "")）"
        case "missingAPIKey":
            return "未配置 API Key，请到「设置 → 服务提供方」解锁并填入"
        case "vaultLocked":
            return "设备锁屏导致内存密钥清零，解锁设备并验证后自动恢复，API Key 未丢失"
        case "unauthorized":
            return "鉴权失败，请重新解锁并更新 API Key"
        case "timeout":
            return "请求超时，可稍后重试"
        default:
            return message ?? code
        }
    }
}
