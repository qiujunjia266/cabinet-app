import SwiftUI

struct StructuredResultView: View {
    let result: StructuredResult
    let onReparse: (StructuredResult) -> Void
    var onFollowUp: (() -> Void)? = nil
    @State private var showRaw = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            HStack {
                SectionHeader("结构化结论", systemImage: "doc.text.magnifyingglass")
                Spacer(minLength: 0)
            }

            if result.parseStrategy == .localDeterministic
                || result.parseStrategy == .sectionFallback
                || result.parseStrategy == .plainTextFallback {
                InfoNotice(
                    kind: .warning,
                    title: "离线汇总",
                    message: "主持人服务未返回内容，以下根据全部实际发言整理。",
                    actionTitle: result.parseStrategy == .localDeterministic ? nil : "本地重新解析原文"
                ) {
                    onReparse(StructuredResultParser.reparseForDisplay(result.rawText))
                }
            }

            finalConclusionCard

            VStack(alignment: .leading, spacing: Theme.spacing) {
                section("主要共识", icon: "checkmark.seal", items: result.consensus, tint: Theme.success)
                section("关键分歧", icon: "bolt", items: result.keyDisagreements, tint: Theme.gold)
                section("推理依据", icon: "books.vertical", items: result.reasoningBasis, tint: Theme.info)
                section("风险与待确认事项", icon: "shield.alert", items: result.risksAndOpenQuestions, tint: Theme.warning)
            }
            .surfaceCard()

            if let confidence = result.confidence {
                HStack {
                    Text("结论把握度")
                        .font(Theme.caption2)
                        .foregroundStyle(Theme.secondaryText)
                    Text(String(format: "%.2f", confidence))
                        .font(Theme.mono.weight(.semibold))
                        .foregroundStyle(Theme.brand)
                }
                .padding(.horizontal, 4)
            }

            DisclosureGroup(isExpanded: $showRaw) {
                Text(result.rawText)
                    .font(Theme.mono)
                    .textSelection(.enabled)
                    .padding(.top, Theme.spacingTight)
            } label: {
                HStack {
                    Text("查看原始输出")
                    Spacer(minLength: 0)
                    StatusBadge(kind: .parseStrategy(result.parseStrategy))
                }
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.secondaryText)
            .padding(Theme.spacing)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusMedium)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )

            if let onFollowUp {
                Button {
                    onFollowUp()
                } label: {
                    HStack(spacing: Theme.spacingTight) {
                        Image(systemName: "plus.bubble")
                        Text("对结论继续追问 / 指定角色二次辩论")
                            .font(Theme.subheadline)
                    }
                    .foregroundStyle(Theme.brand)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.horizontal, Theme.spacing)
                    .background(Theme.brandTint, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radiusMedium)
                            .strokeBorder(Theme.gold.opacity(0.25), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var finalConclusionCard: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack(spacing: Theme.spacingTight) {
                Image(systemName: "crown")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.gold)
                Text("最终结论")
                    .font(Theme.sectionTitle)
                    .foregroundStyle(Theme.brand)
                Spacer(minLength: 0)
            }
            Text(result.finalConclusion)
                .font(.system(.body, design: .rounded, weight: .medium))
                .lineSpacing(5)
                .textSelection(.enabled)
        }
        .padding(Theme.spacing)
        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusLarge))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusLarge)
                .strokeBorder(Theme.gold.opacity(0.35), lineWidth: 1)
        )
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [Theme.gold.opacity(0.75), Theme.gold.opacity(0.05)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 3)
            .padding(.horizontal, Theme.spacingLoose)
            .cornerRadius(1.5)
        }
        .shadow(color: Theme.gold.opacity(0.10), radius: 10, x: 0, y: 4)
    }

    private func section(_ title: String, icon: String, items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            HStack(spacing: Theme.spacingTight) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title).font(Theme.sectionTitle)
            }
            if items.isEmpty {
                Text("（无）")
                    .font(Theme.body)
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: Theme.spacingTight) {
                        Circle()
                            .fill(tint)
                            .frame(width: 5, height: 5)
                            .padding(.top, 8)
                        Text(item)
                            .font(Theme.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
