import SwiftUI

struct StructuredResultView: View {
    let result: StructuredResult
    let onReparse: (StructuredResult) -> Void
    var onFollowUp: (() -> Void)? = nil
    @State private var showRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            HStack {
                Text("结构化结论").font(Theme.title)
                Spacer()
                StatusBadge(kind: .parseStrategy(result.parseStrategy))
            }

            if result.parseStrategy == .sectionFallback || result.parseStrategy == .plainTextFallback {
                Text("主持人输出不完整或格式异常，已启用降级；原文完整保留，可本地重新解析。")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.warning)
                Button("本地重新解析原文") {
                    onReparse(StructuredResultParser.parse(result.rawText))
                }
                .buttonStyle(.bordered)
            }

            section("最终结论", text: result.finalConclusion)
            section("主要共识", items: result.consensus)
            section("关键分歧", items: result.keyDisagreements)
            section("推理依据", items: result.reasoningBasis)
            section("风险与待确认事项", items: result.risksAndOpenQuestions)

            if let confidence = result.confidence {
                Text("置信度：\(String(format: "%.2f", confidence))")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
            }

            DisclosureGroup("查看原始输出", isExpanded: $showRaw) {
                Text(result.rawText)
                    .font(Theme.mono)
                    .textSelection(.enabled)
            }
            .font(Theme.caption)

            if let onFollowUp {
                Button {
                    onFollowUp()
                } label: {
                    HStack {
                        Image(systemName: "plus.bubble")
                        Text("对结论继续追问 / 指定角色二次辩论")
                            .font(Theme.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
    }

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.sectionTitle)
            Text(text).font(Theme.body).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.sectionTitle)
            if items.isEmpty {
                Text("（无）").font(Theme.body).foregroundStyle(Theme.secondaryText)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top) {
                        Text("•")
                        Text(item).font(Theme.body).textSelection(.enabled)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
