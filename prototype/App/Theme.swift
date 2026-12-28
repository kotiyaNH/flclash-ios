import SwiftUI
import UIKit

/// 橙线风格点缀：陶土橙 + 奶油纸 / 暖黑底，深浅色自动适配。
/// 克制使用：橙色只作强调线、选中态与主按钮，不铺背景。
enum Theme {
    /// 陶土橙 #D97757
    static let accent = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)

    /// 页面底：浅色奶油纸 #FAF9F5，深色暖黑 #1C1917
    static let background = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0x1C / 255, green: 0x19 / 255, blue: 0x17 / 255, alpha: 1)
            : UIColor(red: 0xFA / 255, green: 0xF9 / 255, blue: 0xF5 / 255, alpha: 1)
    })

    /// 卡片底：浅色纯白，深色暖灰 #292524
    static let card = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0x29 / 255, green: 0x25 / 255, blue: 0x24 / 255, alpha: 1)
            : UIColor.white
    })

    /// 卡片描边：浅色 #E7E2DA，深色 #3A3532
    static let border = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0x3A / 255, green: 0x35 / 255, blue: 0x32 / 255, alpha: 1)
            : UIColor(red: 0xE7 / 255, green: 0xE2 / 255, blue: 0xDA / 255, alpha: 1)
    })
}

/// 标题下的一根橙线（克制点缀，不铺内容页背景）。
struct AccentLine: View {
    var body: some View {
        Capsule()
            .fill(Theme.accent)
            .frame(width: 56, height: 3)
    }
}

/// 统一卡片容器。
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }
}
