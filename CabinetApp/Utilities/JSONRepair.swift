import Foundation

enum JSONRepair {
    /// 提取 ```json ... ``` 围栏内文本
    static func fencedJSON(from text: String) -> String? {
        let regex = try? NSRegularExpression(pattern: "```(?:json|JSON)?\\s*([\\s\\S]*?)```")
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex?.firstMatch(in: text, range: range),
              let group = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[group]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从任意文本中按括号平衡扫描出第一个完整的 {...} JSON 对象
    static func balancedBraceJSON(from text: String) -> String? {
        var depth = 0
        var inString = false
        var escaped = false
        var startIndex: String.Index?
        for index in text.indices {
            let ch = text[index]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" {
                inString = true
                continue
            }
            if ch == "{" {
                if depth == 0 { startIndex = index }
                depth += 1
            } else if ch == "}" {
                guard depth > 0 else { continue }
                depth -= 1
                if depth == 0, let start = startIndex {
                    return String(text[start...index])
                }
            }
        }
        return nil
    }

    /// 去除字符串外的控制字符与尾逗号，尽量修复轻微损坏的 JSON
    static func repaired(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var inString = false
        var escaped = false

        for ch in text {
            if inString {
                if escaped {
                    output.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    output.append(ch)
                    escaped = true
                } else if ch == "\"" {
                    output.append(ch)
                    inString = false
                } else if ch == "\n" {
                    output.append("\\n")
                } else if ch == "\r" {
                    output.append("\\r")
                } else if ch == "\t" {
                    output.append("\\t")
                } else if ch < " " {
                    output.append(" ")
                } else {
                    output.append(ch)
                }
            } else {
                if ch == "\"" {
                    inString = true
                    output.append(ch)
                } else if ch == "\n" || ch == "\r" || ch == "\t" {
                    output.append(" ")
                } else if ch.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) {
                    output.append(ch)
                }
            }
        }

        if inString {
            // 末尾连续反斜杠为奇数时，先补一个反斜杠使其成对，再补闭合引号
            if oddTrailingBackslashes(output) { output.append("\\") }
            output.append("\"")
        }

        let regex = try? NSRegularExpression(pattern: ",(\\s*[}\\]])")
        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        return regex?.stringByReplacingMatches(in: output, range: range, withTemplate: "$1") ?? output
    }

    /// 补全被 maxTokens 截断的 JSON：去掉尾部未完成的字段/字符串，按栈补齐缺失的 ] 与 }。
    /// 主持人输出常在长讨论中被截断，本函数使「严格 JSON」之前多一级可解析候选，减少误报「输出未能解析」。
    static func closeTruncatedJSON(from text: String) -> String? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var body = String(text[start...])
        var stack: [Character] = []
        var inString = false
        var escaped = false
        for ch in body {
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            switch ch {
            case "\"": inString = true
            case "{": stack.append("}")
            case "[": stack.append("]")
            case "}", "]":
                guard stack.last == ch else { return nil }
                stack.removeLast()
            default: break
            }
        }
        guard !stack.isEmpty else { return repaired(body) }
        if inString {
            // 截断字符串末尾若落在奇数个反斜杠之后，直接补 " 会被当成转义引号导致修复失败
            if oddTrailingBackslashes(body) { body.append("\\") }
            body.append("\"")
        }
        while let last = body.last, last.isWhitespace { body.removeLast() }
        if body.hasSuffix(",") {
            body.removeLast()
        } else {
            let pattern = ",\\s*\"[^\"\\\\]*\"\\s*:\\s*$|\"[^\\\"\\\\]*\"\\s*:\\s*$"
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..<body.endIndex, in: body)),
               let cut = Range(match.range, in: body) {
                body = String(body[..<cut.lowerBound])
            }
        }
        for closer in stack.reversed() { body.append(closer) }
        return repaired(body)
    }

    private static func oddTrailingBackslashes(_ text: String) -> Bool {
        var count = 0
        for ch in text.reversed() {
            guard ch == "\\" else { break }
            count += 1
        }
        return count % 2 == 1
    }
}
