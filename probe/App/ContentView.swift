import SwiftUI

struct ContentView: View {
    @StateObject private var tunnel = TunnelManager()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("FlClash 探针")
                    .font(.largeTitle.bold())
                Text("Packet Tunnel 权限验证包：只建空隧道，不转发真实流量。")
                    .foregroundStyle(.secondary)

                GroupBox("隧道状态") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tunnel.statusText)
                            .font(.title3.bold())
                        Text(tunnel.detailText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 12) {
                    Button("开启隧道") {
                        Task { await tunnel.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tunnel.isBusy)

                    Button("关闭隧道") {
                        tunnel.stop()
                    }
                    .buttonStyle(.bordered)

                    Button("刷新") {
                        tunnel.refresh()
                    }
                    .buttonStyle(.bordered)
                }

                GroupBox("权限回读") {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("主 App Bundle ID", value: Bundle.main.bundleIdentifier ?? "未知")
                        LabeledContent("扩展 Bundle ID", value: TunnelManager.providerBundleIdentifier)
                        LabeledContent("App Group", value: TunnelManager.appGroupIdentifier)
                        Text("Group 容器：\(tunnel.groupContainerText)")
                            .font(.callout)
                        Text("扩展标记：\(tunnel.extensionMarkerText)")
                            .font(.callout)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Text("警告：本包与 LiveContainer 同 Bundle ID（com.lalve.livecontainer），直接安装会覆盖替换容器 App，容器内应用和数据可能受影响。安装前必须先备份/导出。")
                    .font(.callout.bold())
                    .foregroundStyle(.red)
            }
            .padding(24)
        }
    }
}
