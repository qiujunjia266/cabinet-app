import SwiftUI

enum Theme {
    static let accent = Color.blue
    static let background = Color(.systemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
    static let secondaryText = Color.secondary
    static let success = Color.green
    static let warning = Color.orange
    static let danger = Color.red
    static let info = Color.blue

    static let radiusSmall: CGFloat = 8
    static let radiusMedium: CGFloat = 12
    static let radiusLarge: CGFloat = 16
    static let spacingTight: CGFloat = 8
    static let spacing: CGFloat = 12
    static let spacingLoose: CGFloat = 20

    static let title = Font.title2.weight(.semibold)
    static let sectionTitle = Font.headline
    static let body = Font.body
    static let caption = Font.caption
    static let caption2 = Font.caption2
    static let mono = Font.system(.footnote, design: .monospaced)
}
