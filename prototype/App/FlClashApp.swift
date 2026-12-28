import SwiftUI

/// FlClash iOS 主 App：SwiftUI 复刻原版 Material 界面语言
/// （首页/代理/配置/工具），核心在隧道扩展里经 Concord 运行。
@main
struct FlClashApp: App {
    @StateObject private var tunnel = TunnelManager()
    @StateObject private var profiles = ProfileStore()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tunnel)
                .environmentObject(profiles)
                .environmentObject(settings)
                .tint(Theme.primary)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
    }
}
