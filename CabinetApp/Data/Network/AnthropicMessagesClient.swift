import Foundation

/// Anthropic Messages API 扩展点：POST {baseURL}/v1/messages
struct AnthropicMessagesClient: LLMClient, Sendable {
    private let baseURLString: String
    private let apiKey: String
    private let http: URLSessionHTTPClient

    init(baseURLString: String, apiKey: String, http: URLSessionHTTPClient = URLSessionHTTPClient()) {
        self.baseURLString = baseURLString
        self.apiKey = apiKey
        self.http = http
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let url = try URLSessionHTTPClient.buildURL(baseURLString: baseURLString, path: "/v1/messages")
        let turns: [[String: String]] = request.messages
            .filter { $0.role == .user || $0.role == .assistant }
            .map { ["role": $0.role.rawValue, "content": $0.content] }
        var payload: [String: Any] = [
            "model": request.model,
            "max_tokens": request.maxTokens ?? 2048,
            "system": request.systemPrompt,
            "messages": turns
        ]
        if let temperature = request.temperature { payload["temperature"] = temperature }
        if let topP = request.topP { payload["top_p"] = topP }
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let headers = [
            "x-api-key": apiKey,
            "anthropic-version": "2023-06-01",
            "Content-Type": "application/json"
        ]
        let startedAt = Date()
        let (data, _) = try await http.send(to: url, headers: headers, body: body, timeout: request.timeout)
        let latency = Date().timeIntervalSince(startedAt)
        let envelope = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
        let text = envelope.content?.compactMap { $0.text }.joined(separator: "\n") ?? ""
        guard !text.isEmpty else {
            throw NetworkError.decodingFailed("Anthropic 响应缺少文本内容")
        }
        return LLMResponse(
            text: text,
            promptTokens: envelope.usage?.inputTokens,
            completionTokens: envelope.usage?.outputTokens,
            latency: latency
        )
    }

    private struct ResponseEnvelope: Decodable {
        struct ContentBlock: Decodable { let text: String? }
        struct Usage: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case outputTokens = "output_tokens"
            }
        }
        struct APIError: Decodable { let message: String? }
        let content: [ContentBlock]?
        let usage: Usage?
        let error: APIError?
    }
}
