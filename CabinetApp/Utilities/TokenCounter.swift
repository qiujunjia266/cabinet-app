import Foundation

/// 无 usage 字段时的粗略 token 估算：CJK 字符按 1 token，其余按 4 字符 1 token。
enum TokenCounter {
    static func estimate(_ text: String) -> Int {
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0x4E00...0x9FFF).contains(value)
                || (0x3400...0x4DBF).contains(value)
                || (0x3000...0x303F).contains(value)
                || (0xFF00...0xFFEF).contains(value) {
                cjk += 1
            } else {
                other += 1
            }
        }
        return cjk + Int(ceil(Double(other) / 4.0))
    }
}
