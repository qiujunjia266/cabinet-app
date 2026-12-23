import Foundation

/// 脱敏日志：屏蔽 Authorization / x-api-key / sk-* 等敏感片段；生产构建不输出。
enum RedactedLogger {
    static func info(_ message: String, file: String = #fileID, line: Int = #line) {
        #if DEBUG
        print("[Cabinet][\(file):\(line)] \(redacted(message))")
        #endif
    }

    static func error(_ message: String, file: String = #fileID, line: Int = #line) {
        #if DEBUG
        print("[Cabinet:ERROR][\(file):\(line)] \(redacted(message))")
        #endif
    }

    static func redacted(_ raw: String) -> String {
        var text = raw
        let rules: [(pattern: String, template: String)] = [
            ("(?i)(Authorization\\s*:\\s*Bearer\\s+)[A-Za-z0-9._\\-]+", "$1***"),
            ("(?i)(x-api-key\\s*:\\s*)[A-Za-z0-9._\\-]+", "$1***"),
            ("(?i)(x-goog-api-key\\s*:\\s*)[A-Za-z0-9._\\-]+", "$1***"),
            ("(?i)(\"api[_-]?key\"\\s*:\\s*\")[^\"]+(\")", "$1***$2"),
            ("(sk-[A-Za-z0-9_-]{2,})", "sk-***")
        ]
        for rule in rules {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(
                in: text,
                range: range,
                withTemplate: rule.template
            )
        }
        return text
    }
}
