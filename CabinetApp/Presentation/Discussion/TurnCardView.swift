import SwiftUI

struct TurnCardView: View {
    let turn: Turn
    let isActive: Bool
    let targetName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack {
                Text(turn.memberName)
                    .font(.subheadline.weight(.semibold))
                StatusBadge(kind: .phase(turn.phase))
                Text("R\(turn.roundIndex) · \(kindTitle)")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                StatusBadge(kind: .plain(
                    "[T\(DateFormatting.shortID(turn.id))]",
                    Theme.secondaryText
                ))
            }

            if let targetName {
                Text("指向：\(targetName)")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.info)
            }
            if !turn.citedTurnIDs.isEmpty {
                Text("引用：\(turn.citedTurnIDs.map { "T\(DateFormatting.shortID($0))" }.joined(separator: "、"))")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
            }

            if isActive {
                HStack(spacing: 6) {
                    ProgressView()
                    Text("正在生成发言…")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.vertical, 8)
            } else if turn.status == .failed {
                Text(ErrorMessage.failureHint(code: turn.failure?.code, message: turn.failure?.message))
                    .font(Theme.caption)
                    .foregroundStyle(Theme.danger)
            } else if turn.status == .skipped {
                Text("因终止而跳过").font(Theme.caption).foregroundStyle(Theme.secondaryText)
            } else {
                Text(turn.content)
                    .font(Theme.body)
                    .textSelection(.enabled)
            }

            if turn.status == .succeeded && !isActive {
                HStack(spacing: 12) {
                    Text("耗时 \(DateFormatting.duration(turn.latency))")
                    if let prompt = turn.promptTokens { Text("入 \(prompt) tok") }
                    if let completion = turn.completionTokens { Text("出 \(completion) tok") }
                }
                .font(Theme.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
    }

    private var kindTitle: String {
        switch turn.kind {
        case .analysis: return "独立分析"
        case .challenge: return "质询"
        case .response: return "回应"
        case .hostSummary: return "主持人汇总"
        }
    }
}
