import Foundation

/// 内置可编辑 Provider 预设；密钥本体永不进入此文件，仅由 Keychain 持有。
enum PresetProviderCatalog {
    static let all: [ProviderConfig] = [
        deepSeek, openAI, qwen, moonshot, openRouter
    ]

    static let defaultProviderID: UUID = UUID(uuidString: "B0000000-0000-4000-8000-000000000001")!

    private static func make(
        _ index: Int,
        name: String,
        baseURL: String,
        defaultModel: String,
        models: [String]
    ) -> ProviderConfig {
        let id = UUID(uuidString: String(format: "B0000000-0000-4000-8000-%012d", index))!
        return ProviderConfig(
            id: id,
            name: name,
            kind: .openAICompatible,
            baseURLString: baseURL,
            keychainAccount: "provider.\(id.uuidString)",
            defaultModel: defaultModel,
            models: models,
            isBuiltIn: true,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    static let deepSeek = make(
        1,
        name: "DeepSeek",
        baseURL: "https://api.deepseek.com/v1",
        defaultModel: "deepseek-chat",
        models: ["deepseek-chat", "deepseek-reasoner"]
    )

    static let openAI = make(
        2,
        name: "OpenAI",
        baseURL: "https://api.openai.com/v1",
        defaultModel: "gpt-4o",
        models: ["gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini"]
    )

    static let qwen = make(
        3,
        name: "通义千问",
        baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
        defaultModel: "qwen-plus",
        models: ["qwen-plus", "qwen-max", "qwen-turbo", "qwen-long"]
    )

    static let moonshot = make(
        4,
        name: "Moonshot (Kimi)",
        baseURL: "https://api.moonshot.cn/v1",
        defaultModel: "moonshot-v1-8k",
        models: ["moonshot-v1-8k", "moonshot-v1-32k", "moonshot-v1-128k"]
    )

    static let openRouter = make(
        5,
        name: "OpenRouter",
        baseURL: "https://openrouter.ai/api/v1",
        defaultModel: "openai/gpt-4o",
        models: ["openai/gpt-4o", "anthropic/claude-3.7-sonnet", "google/gemini-2.5-pro", "deepseek/deepseek-chat"]
    )
}
