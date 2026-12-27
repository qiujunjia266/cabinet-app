import Foundation

enum ParseStrategy: String, Codable, Sendable, Equatable {
    case strictJSON
    case fencedJSON
    case balancedBraceJSON
    case repairedJSON
    case sectionFallback
    case plainTextFallback
    case localDeterministic
}

/// 严格 5 项结构化结论（按交付总监裁定，固定字段集合）
struct StructuredResult: Codable, Sendable, Equatable {
    var finalConclusion: String
    var consensus: [String]
    var keyDisagreements: [String]
    var reasoningBasis: [String]
    var risksAndOpenQuestions: [String]
    var confidence: Double?
    var rawText: String
    var parseStrategy: ParseStrategy
}
