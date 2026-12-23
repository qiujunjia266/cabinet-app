import Foundation

/// Google Gemini generateContent 扩展点：POST {baseURL}/v1beta/models/{model}:generateContent
struct GoogleGeminiClient: LLMClient, Sendable {
    private let baseURLString: String
    private let apiKey: String
    private let http: URLSessionHTTPClient

    init(baseURLString: String, apiKey: String, http: URLSessionHTTPClient = URLSessionHTTPClient()) {
        self.baseURLString = baseURLString
        self.apiKey = apiKey
        self.http = http
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        let allowedModelCharacters = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedModel = request.model.addingPercentEncoding(withAllowedCharacters: allowedModelCharacters) ?? request.model
        let path = "/v1beta/models/\(encodedModel):generateContent"
        let url = try URLSessionHTTPClient.buildURL(baseURLString: baseURLString, path: path)
        let contents: [[String: Any]] = request.messages.map { message in
            [
                "role": message.role == .assistant ? "model" : "user",
                "parts": [["text": message.content]]
            ]
        }
        var generationConfig: [String: Any] = [:]
        if let temperature = request.temperature { generationConfig["temperature"] = temperature }
        if let topP = request.topP { generationConfig["topP"] = topP }
        if let maxTokens = request.maxTokens { generationConfig["maxOutputTokens"] = maxTokens }
        if request.expectsJSON { generationConfig["responseMimeType"] = "application/json" }

        var payload: [String: Any] = [
            "contents": contents,
            "systemInstruction": ["parts": [["text": request.systemPrompt]]]
        ]
        if !generationConfig.isEmpty { payload["generationConfig"] = generationConfig }
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let headers = [
            "x-goog-api-key": apiKey,
            "Content-Type": "application/json"
        ]
        let startedAt = Date()
        let (data, _) = try await http.send(to: url, headers: headers, body: body, timeout: request.timeout)
        let latency = Date().timeIntervalSince(startedAt)
        let envelope = try JSONDecoder().decode(ResponseEnvelope.self, from: data)
        let text = envelope.candidates?.first?.content?.parts?.compactMap { $0.text }.joined(separator: "\n") ?? ""
        guard !text.isEmpty else {
            throw NetworkError.decodingFailed("Gemini 响应缺少候选文本")
        }
        return LLMResponse(
            text: text,
            promptTokens: envelope.usageMetadata?.promptTokenCount,
            completionTokens: envelope.usageMetadata?.candidatesTokenCount,
            latency: latency
        )
    }

    private struct ResponseEnvelope: Decodable {
        struct Candidate: Decodable {
            struct Content: Decodable { let parts: [Part]? }
            let content: Content?
        }
        struct Part: Decodable { let text: String? }
        struct UsageMetadata: Decodable {
            let promptTokenCount: Int?
            let candidatesTokenCount: Int?
        }
        struct APIError: Decodable { let message: String? }
        let candidates: [Candidate]?
        let usageMetadata: UsageMetadata?
        let error: APIError?
    }
}
