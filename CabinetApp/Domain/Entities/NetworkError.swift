import Foundation

enum NetworkError: Error, Equatable, Sendable, LocalizedError {
    case invalidBaseURL(String)
    case missingAPIKey(providerName: String)
    case vaultLocked(providerName: String)
    case biometryDenied
    case biometryUnavailable
    case unauthorized(status: Int)
    case rateLimited(retryAfter: TimeInterval?)
    case serverError(status: Int, message: String)
    case timeout
    case networkUnavailable
    case decodingFailed(String)
    case unsupportedProvider(ProviderKind)
    case cancelled
    case allMembersFailed(count: Int)
    case contextOverflow

    var isRetryable: Bool {
        switch self {
        case .rateLimited, .timeout, .networkUnavailable:
            return true
        case .serverError(let status, _):
            return status >= 500 || status == 429
        case .invalidBaseURL, .missingAPIKey, .vaultLocked, .biometryDenied, .biometryUnavailable,
             .unauthorized, .decodingFailed, .unsupportedProvider, .cancelled,
             .allMembersFailed, .contextOverflow:
            return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let url):
            return "服务地址无效：\(url)"
        case .missingAPIKey(let name):
            return "\(name) 未配置 API Key"
        case .vaultLocked(let name):
            return "\(name) 密钥库已锁定，解锁后自动恢复（API Key 未丢失）"
        case .biometryDenied:
            return "生物识别验证未通过"
        case .biometryUnavailable:
            return "当前设备不支持生物识别验证"
        case .unauthorized(let status):
            return "密钥鉴权失败（HTTP \(status)），请重新解锁并更新 API Key"
        case .rateLimited(let retryAfter):
            if let seconds = retryAfter {
                return "服务限流，约 \(Int(ceil(seconds))) 秒后可重试"
            }
            return "服务限流，稍后自动重试"
        case .serverError(let status, let message):
            return "服务异常（HTTP \(status)）：\(message)"
        case .timeout:
            return "请求超时"
        case .networkUnavailable:
            return "网络连接不可用"
        case .decodingFailed(let detail):
            return "响应解析失败：\(detail)"
        case .unsupportedProvider(let kind):
            return "暂不支持的提供商类型：\(kind.rawValue)"
        case .cancelled:
            return "请求已取消"
        case .allMembersFailed(let count):
            return "\(count) 位成员全部请求失败"
        case .contextOverflow:
            return "上下文超出预算"
        }
    }
}
