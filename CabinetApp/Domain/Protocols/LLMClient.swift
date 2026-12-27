import Foundation

enum ChatRole: String, Codable, Sendable {
    case system
    case user
    case assistant
}

struct ChatMessage: Codable, Sendable {
    let role: ChatRole
    let content: String
}

struct LLMRequest: Sendable {
    let systemPrompt: String
    let messages: [ChatMessage]
    let model: String
    let temperature: Double?
    let topP: Double?
    let maxTokens: Int?
    let timeout: TimeInterval
    let expectsJSON: Bool
    let providerID: UUID
}

struct LLMResponse: Sendable {
    let text: String
    let promptTokens: Int?
    let completionTokens: Int?
    let latency: TimeInterval
    /// 仅当正式 content 为空、回退读取 reasoning_content 时为 true；
    /// 调用方可据此触发加宽预算重试，避免把模型思考过程误当最终答案。
    let reasoningFallback: Bool
    let finishReason: String?

    init(
        text: String,
        promptTokens: Int?,
        completionTokens: Int?,
        latency: TimeInterval,
        reasoningFallback: Bool = false,
        finishReason: String? = nil
    ) {
        self.text = text
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.latency = latency
        self.reasoningFallback = reasoningFallback
        self.finishReason = finishReason
    }
}

protocol LLMClient: Sendable {
    func complete(_ request: LLMRequest) async throws -> LLMResponse
}

protocol LLMClientFactory: Sendable {
    func makeClient(for provider: ProviderConfig) throws -> any LLMClient
}
