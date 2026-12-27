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
        if let apiError = envelope.error?.message, !apiError.isEmpty {
            throw NetworkError.serverError(status: 500, message: RedactedLogger.redacted(apiError))
        }
        // 部分 OpenAI 兼容网关用 HTTP 200 返回业务错误（code/msg），choices 为空；
        // 必须还原为真实错误码，否则会被误报为「缺少 choices[0].message.content」。
        if let code = envelope.code, code != 0, code != 200 {
            let message = envelope.msg ?? envelope.message ?? "服务返回错误码 \(code)"
            throw NetworkError.serverError(status: code, message: RedactedLogger.redacted(message))
        }
        if envelope.choices?.isEmpty != false, let message = envelope.msg ?? envelope.message, !message.isEmpty {
            throw NetworkError.serverError(status: 400, message: RedactedLogger.redacted(message))
        }
        let finishReason = envelope.choices?.first?.finishReason ?? "未知"
        let primaryText = envelope.choices?.compactMap { $0.message?.content }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            ?? envelope.choices?.compactMap { $0.text }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let reasoningText = envelope.choices?.compactMap { $0.message?.reasoningContent }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let text = primaryText ?? reasoningText else {
            let reason = finishReason == "length"
                ? "finish_reason=length，输出预算被推理或长度耗尽"
                : "finish_reason=\(finishReason)"
            throw NetworkError.decodingFailed("OpenAI 兼容响应内容为空（\(reason)）")
        }
        return LLMResponse(
            text: text,
            promptTokens: envelope.usage?.promptTokens,
            completionTokens: envelope.usage?.completionTokens,
            latency: latency,
            reasoningFallback: primaryText == nil,
            finishReason: finishReason
        )
    }

    private struct ResponseEnvelope: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
                let reasoningContent: String?
                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                }
            }
            let message: Message?
            let text: String?
            let finishReason: String?
            enum CodingKeys: String, CodingKey {
                case message, text
                case finishReason = "finish_reason"
            }
        }
        struct Usage: Decodable {
            let promptTokens: Int?
            let completionTokens: Int?
            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
        struct APIError: Decodable { let message: String? }
        let choices: [Choice]?
        let usage: Usage?
        let error: APIError?
        let code: Int?
        let msg: String?
        let message: String?
    }
}
