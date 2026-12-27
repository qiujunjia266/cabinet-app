import SwiftUI

struct TurnCardView: View {
    let turn: Turn
    let isActive: Bool
    let targetName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack(spacing: Theme.spacingTight) {
                MemberAvatar(name: turn.memberName, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(turn.memberName)
                        .font(Theme.subheadline)
                    Text("R\(turn.roundIndex) · \(kindTitle)")
                        .font(Theme.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
                StatusBadge(kind: .phase(turn.phase))
                StatChip(text: "[T\(DateFormatting.shortID(turn.id))]")
            }

            if let targetName {
                Label("指向：\(targetName)", systemImage: "arrow.right.circle")
                    .font(Theme.caption2)
                    .foregroundStyle(Theme.info)
            }
            if !turn.citedTurnIDs.isEmpty {
                Label(
                    "引用：\(turn.citedTurnIDs.map { "T\(DateFormatting.shortID($0))" }.joined(separator: "、"))",
                    systemImage: "link"
                )
                .font(Theme.caption2)
                .foregroundStyle(Theme.secondaryText)
            }

            if isActive {
                HStack(spacing: Theme.spacingTight) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在生成发言…")
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.vertical, Theme.spacingTight)
            } else if turn.status == .failed {
                InfoNotice(
                    kind: .danger,
                    message: ErrorMessage.failureHint(code: turn.failure?.code, message: turn.failure?.message)
                )
            } else if turn.status == .skipped {
                InfoNotice(kind: .warning, message: "因终止而跳过")
            } else {
                Text(turn.content)
                    .font(Theme.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if turn.status == .succeeded && !isActive {
                HStack(spacing: Theme.spacing) {
                    Text("耗时 \(DateFormatting.duration(turn.latency))")
                    if let prompt = turn.promptTokens { Text("入 \(prompt) tok") }
                    if let completion = turn.completionTokens { Text("出 \(completion) tok") }
                }
                .font(Theme.caption2)
                .foregroundStyle(Theme.tertiaryText)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 0.5)
                }
            }
        }
        .padding(Theme.spacing)
        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMedium)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(accentBar)
                .frame(width: 3)
                .cornerRadius(1.5)
                .padding(.vertical, Theme.spacing)
        }
        .shadow(color: Theme.shadowColor, radius: 3, x: 0, y: 1)
    }

    private var accentBar: Color {
        switch turn.kind {
        case .analysis: return Theme.brand
        case .challenge: return Theme.gold
        case .response: return Theme.info
        case .hostSummary: return Theme.gold
        }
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
