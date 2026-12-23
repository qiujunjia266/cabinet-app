import Foundation

struct LLMClientFactoryImpl: LLMClientFactory, Sendable {
    private let vault: SecretVaultProviding
    private let http: URLSessionHTTPClient

    init(vault: SecretVaultProviding, http: URLSessionHTTPClient = URLSessionHTTPClient()) {
        self.vault = vault
        self.http = http
    }

    func makeClient(for provider: ProviderConfig) throws -> any LLMClient {
        let apiKey = try vault.secret(for: provider)
        switch provider.kind {
        case .openAICompatible:
            return OpenAICompatibleClient(baseURLString: provider.baseURLString, apiKey: apiKey, http: http)
        case .anthropicMessages:
            return AnthropicMessagesClient(baseURLString: provider.baseURLString, apiKey: apiKey, http: http)
        case .googleGemini:
            return GoogleGeminiClient(baseURLString: provider.baseURLString, apiKey: apiKey, http: http)
        }
    }
}
