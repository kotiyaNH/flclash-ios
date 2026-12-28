import SwiftUI
import UIKit

/// FlClash 原版 Material 3 界面语言的 SwiftUI 对应：
/// 种子色青蓝（原版默认主题色系），surface / surfaceContainer 分层，
/// 大圆角卡片、filled tonal 选中态。深浅色完整适配，不套橙线。
enum Theme {
    /// Material primary：浅 #00696D，深 #4FD8E0 系（取可读的 #5BD0D8）
    static let primary = dynamic(
        light: UIColor(red: 0x00 / 255, green: 0x69 / 255, blue: 0x6D / 255, alpha: 1),
        dark: UIColor(red: 0x5B / 255, green: 0xD0 / 255, blue: 0xD8 / 255, alpha: 1)
    )
    /// primaryContainer：选中态/大开关开启底
    static let primaryContainer = dynamic(
        light: UIColor(red: 0x9C / 255, green: 0xF1 / 255, blue: 0xF5 / 255, alpha: 1),
        dark: UIColor(red: 0x00 / 255, green: 0x4F / 255, blue: 0x53 / 255, alpha: 1)
    )
    static let onPrimaryContainer = dynamic(
        light: UIColor(red: 0x00 / 255, green: 0x20 / 255, blue: 0x22 / 255, alpha: 1),
        dark: UIColor(red: 0x9C / 255, green: 0xF1 / 255, blue: 0xF5 / 255, alpha: 1)
    )
    /// secondaryContainer：模式分段/标签底
    static let secondaryContainer = dynamic(
        light: UIColor(red: 0xC7 / 255, green: 0xE8 / 255, blue: 0xEA / 255, alpha: 1),
        dark: UIColor(red: 0x33 / 255, green: 0x4B / 255, blue: 0x4D / 255, alpha: 1)
    )
    /// 页面底 surface
    static let background = dynamic(
        light: UIColor(red: 0xF4 / 255, green: 0xFA / 255, blue: 0xFB / 255, alpha: 1),
        dark: UIColor(red: 0x0E / 255, green: 0x14 / 255, blue: 0x15 / 255, alpha: 1)
    )
    /// 卡片底 surfaceContainerLow
    static let card = dynamic(
        light: UIColor(red: 0xEE / 255, green: 0xF5 / 255, blue: 0xF6 / 255, alpha: 1),
        dark: UIColor(red: 0x16 / 255, green: 0x1D / 255, blue: 0x1E / 255, alpha: 1)
    )
    /// 卡片内嵌层 surfaceContainerHighest
    static let cardInner = dynamic(
        light: UIColor(red: 0xDE / 255, green: 0xE9 / 255, blue: 0xEA / 255, alpha: 1),
        dark: UIColor(red: 0x2B / 255, green: 0x33 / 255, blue: 0x34 / 255, alpha: 1)
    )
    static let outline = dynamic(
        light: UIColor(red: 0x6F / 255, green: 0x79 / 255, blue: 0x7A / 255, alpha: 1),
        dark: UIColor(red: 0x89 / 255, green: 0x93 / 255, blue: 0x94 / 255, alpha: 1)
    )
    static let outlineVariant = dynamic(
        light: UIColor(red: 0xBF / 255, green: 0xC8 / 255, blue: 0xC9 / 255, alpha: 1),
        dark: UIColor(red: 0x3F / 255, green: 0x48 / 255, blue: 0x49 / 255, alpha: 1)
    )
    static let error = dynamic(
        light: UIColor(red: 0xBA / 255, green: 0x1A / 255, blue: 0x1A / 255, alpha: 1),
        dark: UIColor(red: 0xFF / 255, green: 0xB4 / 255, blue: 0xAB / 255, alpha: 1)
    )

    /// 延迟色阶：绿 <100 / 黄 <300 / 红 >=300 / 超时失败灰。
    static func delayColor(_ delay: Int?) -> Color {
        guard let delay, delay >= 0 else { return Color.secondary }
        if delay < 100 { return Color(red: 0x1B / 255, green: 0x8A / 255, blue: 0x3C / 255) }
        if delay < 300 { return Color(red: 0xB2 / 255, green: 0x6A / 255, blue: 0x00 / 255) }
        return Color(red: 0xC0 / 255, green: 0x39 / 255, blue: 0x2B / 255)
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark ? dark : light
        })
    }
}

/// Material 卡片容器：surfaceContainerLow 底、20 圆角、无描边（原版靠色阶分层）。
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// 小标签（节点类型/模式等），secondaryContainer 底。
struct TagChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(Theme.onPrimaryContainer)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Theme.secondaryContainer)
            .clipShape(Capsule())
    }
}
