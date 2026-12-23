import Foundation

struct OpenAICompatibleClient: LLMClient, Sendable {
    private let baseURLString: String
    private let apiKey: String
    private let http: URLSessionHTTPClient

    init(baseURLString: String, apiKey: String, http: URLSessionHTTPClient = URLSessionHTTPClient()) {
        self.baseURLString = baseURLString
        self.apiKey = apiKey
        self.http = http
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let url = try URLSessionHTTPClient.buildURL(baseURLString: baseURLString, path: "/chat/completions")
        var payload: [String: Any] = [
            "model": request.model,
            "stream": false,
            "messages": [
                ["role": "system", "content": request.systemPrompt]
            ] + request.messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        ]
        if let temperature = request.temperature { payload["temperature"] = temperature }
        if let topP = request.topP { payload["top_p"] = topP }
        if let maxTokens = request.maxTokens { payload["max_tokens"] = maxTokens }
        if request.expectsJSON { payload["response_format"] = ["type": "json_object"] }

        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let headers = [
            "Authorization": "Bearer \(apiKey)",
            "Content-Type": "application/json"
        ]
        let startedAt = Date()
        let (data, _) = try await http.send(to: url, headers: headers, body: body, timeout: request.timeout)
        let latency = Date().timeIntervalSince(startedAt)
        let envelope = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
        if let apiError = envelope.error, !apiError.message.isEmpty {
            throw NetworkError.serverError(status: 500, message: apiError.message)
        }
        guard let text = envelope.choices?.first?.message?.content, !text.isEmpty else {
            throw NetworkError.decodingFailed("OpenAI 兼容响应缺少 choices[0].message.content")
        }
        return LLMResponse(
            text: text,
            promptTokens: envelope.usage?.promptTokens,
            completionTokens: envelope.usage?.completionTokens,
            latency: latency
        )
    }

    private struct ResponseEnvelope: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
        struct APIError: Decodable { let message: String }
        let choices: [Choice]?
        let usage: Usage?
        let error: APIError?
    }
}
