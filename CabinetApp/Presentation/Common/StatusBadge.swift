import SwiftUI

struct StatusBadge: View {
    enum Kind {
        case status(SessionStatus)
        case phase(DiscussionPhase)
        case parseStrategy(ParseStrategy)
        case severity(DisagreementSeverity)
        case plain(String, Color)

        var title: String {
            switch self {
            case .status(let value):
                switch value {
                case .inProgress: return "进行中"
                case .paused: return "已暂停"
                case .completed: return "已完成"
                case .terminated: return "已终止"
                case .failed: return "失败"
                }
            case .phase(let value):
                switch value {
                case .initial: return "初轮分析"
                case .inquiry: return "多轮质询"
                case .summary: return "结构化汇总"
                case .followUp: return "追问/二次辩论"
                case .done: return "结束"
                }
            case .parseStrategy(let value):
                switch value {
                case .strictJSON: return "严格 JSON"
                case .fencedJSON: return "围栏 JSON"
                case .balancedBraceJSON: return "括号平衡 JSON"
                case .repairedJSON: return "修复 JSON"
                case .sectionFallback: return "章节降级"
                case .plainTextFallback: return "纯文本降级"
                case .localDeterministic: return "本地汇总"
                }
            case .severity(let value):
                switch value {
                case .high: return "高分歧"
                case .medium: return "中分歧"
                case .low: return "低分歧"
                }
            case .plain(let text, _): return text
            }
        }

        var color: Color {
            switch self {
            case .status(let value):
                switch value {
                case .inProgress: return Theme.info
                case .paused: return Theme.warning
                case .completed: return Theme.success
                case .terminated: return Theme.secondaryText
                case .failed: return Theme.danger
                }
            case .phase: return Theme.brand
            case .parseStrategy(let value):
                switch value {
                case .strictJSON, .fencedJSON, .balancedBraceJSON, .repairedJSON: return Theme.success
                case .sectionFallback, .plainTextFallback, .localDeterministic: return Theme.warning
                }
            case .severity(let value):
                switch value {
                case .high: return Theme.danger
                case .medium: return Theme.warning
                case .low: return Theme.info
                }
            case .plain(_, let color): return color
            }
        }

        var icon: String? {
            switch self {
            case .status(let value):
                switch value {
                case .inProgress: return "circle.fill"
                case .paused: return "pause.fill"
                case .completed: return "checkmark.circle.fill"
                case .terminated: return "stop.circle.fill"
                case .failed: return "xmark.octagon.fill"
                }
            case .phase: return nil
            case .parseStrategy(let value):
                switch value {
                case .localDeterministic: return "deskclock"
                default: return nil
                }
            case .severity(let value):
                switch value {
                case .high: return "exclamationmark.triangle.fill"
                case .medium, .low: return nil
                }
            case .plain: return nil
            }
        }
    }

    let kind: Kind

    var body: some View {
        HStack(spacing: 4) {
            if let icon = kind.icon {
                Image(systemName: icon)
                    .font(.system(size: 8))
                    .accessibilityHidden(true)
            }
            Text(kind.title)
                .font(.system(.caption2, design: .rounded, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(kind.color)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(kind.color.opacity(0.12), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(kind.color.opacity(0.24), lineWidth: 0.75)
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}
