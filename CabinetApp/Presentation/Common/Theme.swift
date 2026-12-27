import SwiftUI
import UIKit

// MARK: - 设计系统 Token
/// 「个人内阁」品牌视觉体系：深靛蓝（理性 / 决策）+ 香槟金（智库 / 主持人）。
/// 所有颜色均通过 UIColor 动态色提供浅色 / 深色两套实现，正文与语义色满足 WCAG AA。
enum Theme {
    // MARK: 8pt 基准网格
    static let unit: CGFloat = 4
    static let spacingTight: CGFloat = 8
    static let spacing: CGFloat = 16
    static let spacingLoose: CGFloat = 24
    static let spacingSection: CGFloat = 32

    // MARK: 圆角体系
    static let radiusSmall: CGFloat = 8
    static let radiusMedium: CGFloat = 14
    static let radiusLarge: CGFloat = 20
    static let radiusPill: CGFloat = 999

    // MARK: 品牌色（浅 / 深色自适应）
    /// 品牌文字与图标色：浅色深靛蓝，深色亮蓝。
    static let brand = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.56, green: 0.70, blue: 0.96, alpha: 1) // #8FB3F5
            : UIColor(red: 0.106, green: 0.165, blue: 0.290, alpha: 1) // #1B2A4A
    })

    /// 兼容旧调用的强调色别名。
    static let accent = brand

    /// 主操作按钮填充色（与 onBrand 成对使用，保证 4.5:1 以上对比度）。
    static let brandFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.56, green: 0.70, blue: 0.96, alpha: 1) // #8FB3F5
            : UIColor(red: 0.106, green: 0.165, blue: 0.290, alpha: 1) // #1B2A4A
    })

    /// 主操作按钮前景色。
    static let onBrand = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.055, green: 0.094, blue: 0.188, alpha: 1) // #0E1830
            : .white
    })

    /// 品牌浅底（弱化强调、选中态、标签底）。
    static let brandTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.56, green: 0.70, blue: 0.96, alpha: 0.16)
            : UIColor(red: 0.106, green: 0.165, blue: 0.290, alpha: 0.08)
    })

    /// 香槟金：主持人、最终结论、品牌徽章点缀。
    static let gold = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.89, green: 0.76, blue: 0.48, alpha: 1) // #E3C27A
            : UIColor(red: 0.60, green: 0.45, blue: 0.17, alpha: 1) // #99732B
    })

    static let goldTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.89, green: 0.76, blue: 0.48, alpha: 0.16)
            : UIColor(red: 0.69, green: 0.54, blue: 0.24, alpha: 0.11)
    })

    // MARK: 表面与文字
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let elevatedCard = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.125, green: 0.130, blue: 0.145, alpha: 1)
            : .white
    })
    static let separator = Color(uiColor: .separator)
    static let secondaryText = Color(uiColor: .secondaryLabel)
    static let tertiaryText = Color(uiColor: .tertiaryLabel)

    static let hairline = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.06)
    })

    static let shadowColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.28)
            : UIColor(red: 0.11, green: 0.16, blue: 0.29, alpha: 0.06)
    })

    // MARK: 语义色（前景色满足 WCAG AA 4.5:1）
    static let success = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.37, green: 0.83, blue: 0.63, alpha: 1) // #5FD3A0
            : UIColor(red: 0.13, green: 0.48, blue: 0.33, alpha: 1) // #217A54
    })
    static let warning = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.94, green: 0.70, blue: 0.36, alpha: 1) // #F0B35C
            : UIColor(red: 0.66, green: 0.40, blue: 0.06, alpha: 1) // #A86510
    })
    static let danger = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.48, blue: 0.43, alpha: 1) // #FF7A6E
            : UIColor(red: 0.72, green: 0.20, blue: 0.15, alpha: 1) // #B83227
    })
    static let info = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.49, green: 0.69, blue: 1.0, alpha: 1) // #7DB0FF
            : UIColor(red: 0.16, green: 0.37, blue: 0.66, alpha: 1) // #295FA8
    })

    // MARK: 字体层级（全部使用语义字体，自动响应 Dynamic Type）
    static let display = Font.system(.largeTitle, weight: .bold, design: .rounded)
    static let title = Font.system(.title2, weight: .semibold, design: .rounded)
    static let sectionTitle = Font.system(.headline, weight: .semibold, design: .rounded)
    static let body = Font.system(.body)
    static let subheadline = Font.system(.subheadline, weight: .medium)
    static let caption = Font.footnote
    static let caption2 = Font.caption
    static let mono = Font.system(.footnote, design: .monospaced)

    // MARK: 成员头像色板（品牌色系，非彩虹色）
    static let avatarPalette: [Color] = [
        brand, gold, info, success, Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.78, green: 0.62, blue: 0.92, alpha: 1)
                : UIColor(red: 0.44, green: 0.32, blue: 0.60, alpha: 1)
        })
    ]
}

// MARK: - 表面卡片样式
struct SurfaceStyle: ViewModifier {
    var padding: CGFloat = Theme.spacing
    var radius: CGFloat = Theme.radiusMedium
    var elevated: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(elevated ? Theme.elevatedCard : Theme.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )
            .shadow(color: Theme.shadowColor, radius: elevated ? 8 : 3, x: 0, y: elevated ? 3 : 1)
    }
}

extension View {
    func surfaceCard(padding: CGFloat = Theme.spacing,
                     radius: CGFloat = Theme.radiusMedium,
                     elevated: Bool = false) -> some View {
        modifier(SurfaceStyle(padding: padding, radius: radius, elevated: elevated))
    }

    /// 大屏阅读宽度约束：避免 iPhone 竖屏过窄或 iPad 横屏行宽失控。
    func readableWidth(maxWidth: CGFloat = 720) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - 品牌徽章
struct BrandMark: View {
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.brandFill)
            Circle()
                .strokeBorder(Theme.gold.opacity(0.65), lineWidth: 1.5)
                .padding(3)
            Image(systemName: "building.columns")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(Theme.onBrand)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.brandFill.opacity(0.18), radius: 10, x: 0, y: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - 主操作按钮（统一 50pt 触控高度、按压与禁用态）
struct PrimaryActionButton: View {
    let title: String
    var systemImage: String? = nil
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacingTight) {
                if isLoading {
                    ProgressView()
                        .tint(Theme.onBrand)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(Theme.sectionTitle)
            }
            .foregroundStyle(Theme.onBrand)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Theme.brandFill, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusMedium)
                    .strokeBorder(Theme.gold.opacity(0.18), lineWidth: 0.75)
            )
            .shadow(color: Theme.brandFill.opacity(isDisabled ? 0 : 0.16), radius: 8, x: 0, y: 3)
            .scaleEffect(isPressed ? 0.985 : 1)
            .opacity(isDisabled || isLoading ? 0.55 : 1)
            .animation(.easeOut(duration: 0.15), value: isPressed)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
    }
}

// MARK: - 区块标题（图标 + 标题 + 可选副标题）
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var tint: Color = Theme.brand

    init(_ title: String, subtitle: String? = nil, systemImage: String? = nil, tint: Color = Theme.brand) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacingTight) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.sectionTitle)
                if let subtitle {
                    Text(subtitle).font(Theme.caption2).foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 统一状态提示条
struct InfoNotice: View {
    enum Kind {
        case info, success, warning, danger, closure

        var tint: Color {
            switch self {
            case .info: return Theme.info
            case .success: return Theme.success
            case .warning: return Theme.warning
            case .danger: return Theme.danger
            case .closure: return Theme.gold
            }
        }

        var icon: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .danger: return "exclamationmark.octagon.fill"
            case .closure: return "sparkles"
            }
        }
    }

    let kind: Kind
    var title: String? = nil
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spacingTight) {
            Rectangle()
                .fill(kind.tint)
                .frame(width: 3)
                .cornerRadius(1.5)
            Image(systemName: kind.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(kind.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                }
                Text(message)
                    .font(Theme.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(kind.tint)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, Theme.spacing)
        .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusMedium)
                .strokeBorder(kind.tint.opacity(0.22), lineWidth: 0.75)
        )
    }
}

// MARK: - 成员头像（按姓名稳定选色 + 主持人金环）
struct MemberAvatar: View {
    let name: String
    var size: CGFloat = 36
    var isHost: Bool = false

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    private var tint: Color {
        let hash = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Theme.avatarPalette[Int(hash.magnitude % UInt(Theme.avatarPalette.count))]
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.14))
            Text(initial)
                .font(.system(size: size * 0.42, design: .rounded, weight: .semibold))
                .foregroundStyle(tint)
            if isHost {
                Circle()
                    .strokeBorder(Theme.gold, lineWidth: 2)
            } else {
                Circle()
                    .strokeBorder(tint.opacity(0.20), lineWidth: 0.75)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - 表单多行输入框（统一透明系统底 + 细描边）
struct FormTextEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 90
    var placeholder: String? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .font(Theme.body)
                .frame(minHeight: minHeight)
                .padding(Theme.spacingTight)
                .background(Theme.elevatedCard, in: RoundedRectangle(cornerRadius: Theme.radiusMedium))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusMedium)
                        .strokeBorder(Theme.hairline, lineWidth: 0.75)
                )
            if let placeholder, text.isEmpty {
                Text(placeholder)
                    .font(Theme.body)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 16)
                    .padding(.leading, 20)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - 数据指标胶囊
struct StatChip: View {
    let text: String
    var tint: Color = Theme.secondaryText

    var body: some View {
        Text(text)
            .font(Theme.caption2)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.brandTint, in: Capsule())
    }
}
