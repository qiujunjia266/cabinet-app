import SwiftUI

struct MemberPresetSectionView: View {
    let member: Member
    let onDuplicate: (Member) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            SectionHeader("角色定位", systemImage: "person.text.rectangle")
            Text(member.roleDefinition)
                .font(Theme.body)
                .lineSpacing(3)

            if let fusion = member.fusionLogic, !fusion.isEmpty {
                divider
                section("融合逻辑", lines: [fusion], icon: "arrow.triangle.merge")
            }
            if !member.mentalModels.isEmpty {
                divider
                section("核心心智模型", lines: member.mentalModels.enumerated().map { "\($0.offset + 1). \($0.element)" },
                        icon: "brain")
            }
            if !member.decisionHeuristics.isEmpty {
                divider
                section("决策启发式", lines: member.decisionHeuristics.enumerated().map { "\($0.offset + 1). \($0.element)" },
                        icon: "bolt")
            }
            if !member.scenarios.isEmpty {
                divider
                section("适用场景", lines: member.scenarios, icon: "target")
            }
            if !member.usageWarnings.isEmpty {
                divider
                VStack(alignment: .leading, spacing: Theme.spacingTight) {
                    SectionHeader("使用警告", systemImage: "exclamationmark.triangle", tint: Theme.warning)
                    ForEach(Array(member.usageWarnings.enumerated()), id: \.offset) { _, line in
                        InfoNotice(kind: .warning, message: line)
                    }
                }
            }
            if !member.triggerWords.isEmpty {
                divider
                SectionHeader("触发词", systemImage: "tag", tint: Theme.gold)
                FlowTags(items: member.triggerWords)
            }
            if member.isBuiltIn {
                Button {
                    var copy = member
                    copy.id = UUID()
                    copy.name = member.name + "（自定义）"
                    copy.isBuiltIn = false
                    copy.createdAt = Date()
                    copy.updatedAt = Date()
                    onDuplicate(copy)
                } label: {
                    HStack(spacing: Theme.spacingTight) {
                        Image(systemName: "doc.on.doc")
                        Text("复制为自定义成员")
                            .font(Theme.subheadline)
                    }
                    .foregroundStyle(Theme.brand)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, Theme.spacing)
                    .background(Theme.brandTint, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radiusMedium)
                            .strokeBorder(Theme.brand.opacity(0.16), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .surfaceCard(radius: Theme.radiusLarge)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.75)
    }

    private func section(_ title: String, lines: [String], icon: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            SectionHeader(title, systemImage: icon, tint: Theme.brand)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(Theme.body)
                    .lineSpacing(3)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 触发词自动换行标签，避免长列表溢出。
private struct FlowTags: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacingTight) {
            ForEach(Array(items.chunked(into: 4).enumerated()), id: \.offset) { _, row in
                HStack(spacing: Theme.spacingTight) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, item in
                        Text(item)
                            .font(Theme.caption2.weight(.medium))
                            .foregroundStyle(Theme.brand)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.brandTint, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
