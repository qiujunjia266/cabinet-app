import SwiftUI

struct MemberPresetSectionView: View {
    let member: Member
    let onDuplicate: (Member) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            Text("角色定位")
                .font(Theme.sectionTitle)
            Text(member.roleDefinition)
                .font(Theme.body)

            if let fusion = member.fusionLogic, !fusion.isEmpty {
                section("融合逻辑", lines: [fusion])
            }
            if !member.mentalModels.isEmpty {
                section("核心心智模型", lines: member.mentalModels.enumerated().map { "\($0.offset + 1). \($0.element)" })
            }
            if !member.decisionHeuristics.isEmpty {
                section("决策启发式", lines: member.decisionHeuristics.enumerated().map { "\($0.offset + 1). \($0.element)" })
            }
            if !member.scenarios.isEmpty {
                section("适用场景", lines: member.scenarios)
            }
            if !member.usageWarnings.isEmpty {
                section("使用警告", lines: member.usageWarnings, isWarning: true)
            }
            if !member.triggerWords.isEmpty {
                section("触发词", lines: member.triggerWords)
            }
            if member.isBuiltIn {
                Button("复制为自定义成员") {
                    var copy = member
                    copy.id = UUID()
                    copy.name = member.name + "（自定义）"
                    copy.isBuiltIn = false
                    copy.createdAt = Date()
                    copy.updatedAt = Date()
                    onDuplicate(copy)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
    }

    private func section(_ title: String, lines: [String], isWarning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.sectionTitle)
                .foregroundStyle(isWarning ? Theme.warning : .primary)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(Theme.body)
                    .foregroundStyle(isWarning ? Theme.warning : .primary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
