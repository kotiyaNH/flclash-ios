import SwiftUI

/// 工具页（原版）：连接、日志、设置、关于入口列表。
struct ToolsView: View {
    @EnvironmentObject private var tunnel: TunnelManager

    var body: some View {
        PageScaffold(title: "工具") {
            Card(padding: 8) {
                VStack(spacing: 0) {
                    toolLink(
                        icon: "arrow.left.arrow.right",
                        title: "连接",
                        subtitle: tunnel.isConnected
                            ? "当前 \(tunnel.connectionCount) 条活动连接"
                            : "隧道未连接"
                    ) { ConnectionsView() }
                    Divider().padding(.leading, 52)
                    toolLink(
                        icon: "list.bullet.rectangle",
                        title: "日志",
                        subtitle: "核心运行日志"
                    ) { LogsView() }
                    Divider().padding(.leading, 52)
                    toolLink(
                        icon: "gearshape",
                        title: "设置",
                        subtitle: "外观、核心、按需连接"
                    ) { SettingsView() }
                    Divider().padding(.leading, 52)
                    toolLink(
                        icon: "info.circle",
                        title: "关于",
                        subtitle: "版本与核心信息"
                    ) { AboutView() }
                }
            }
        }
    }

    private func toolLink<Destination: View>(
        icon: String,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(Theme.primary)
                    .frame(width: 32, height: 32)
                    .background(Theme.secondaryContainer)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 关于：App 版本、核心版本与当前状态，如实展示，不编造。
struct AboutView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var profiles: ProfileStore

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.primary)
                    Text("FlClash")
                        .font(.title2.bold())
                    Text("基于 mihomo 核心的代理客户端")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Section("版本") {
                LabeledContent("App 版本", value: appVersion)
                LabeledContent(
                    "核心版本",
                    value: tunnel.coreStatus?.version ?? "未连接时不可读"
                )
                LabeledContent("隧道状态", value: tunnel.statusText)
                LabeledContent(
                    "当前配置",
                    value: profiles.selected?.name ?? "未选择"
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}
