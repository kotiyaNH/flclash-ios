import SwiftUI

/// FlClash iOS 第一阶段：SwiftUI 最小可用主 App。
/// 第二阶段再上 Flutter 全量对齐原版界面；本阶段先把
/// 「导入配置 → 开隧道 → 看流量/切节点/看日志」这条链走通。
@main
struct FlClashApp: App {
    @StateObject private var tunnel = TunnelManager()
    @StateObject private var profiles = ProfileStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tunnel)
                .environmentObject(profiles)
                .tint(Theme.accent)
        }
    }
}
