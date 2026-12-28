import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var profiles: ProfileStore
    @State private var errorText: String?

    var body: some View {
        PageScaffold(title: "FlClash") {
            statusCard
            trafficCard
            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - 状态与开关

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(tunnel.statusText)
                        .font(.system(.title, design: .serif).bold())
                    Spacer()
                    if tunnel.isTransitioning || tunnel.isBusy {
                        ProgressView()
                    }
                }

                if let profile = profiles.selected {
                    LabeledContent("当前配置", value: profile.name)
                    if tunnel.isConnected,
                       let active = tunnel.activeProfileName,
                       active != profile.name {
                        Text("隧道里跑的是「\(active)」，切到当前配置需要重新开启。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("还没有配置。先去「配置」页导入订阅或粘贴 YAML。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if let core = tunnel.coreStatus, tunnel.isConnected {
                    let parts = [
                        core.running ? "核心运行中" : "核心未运行",
                        core.mode.map { "模式 \($0)" },
                        core.version.map { "版本 \($0)" },
                    ].compactMap { $0 }
                    Text(parts.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Text(tunnel.detailText)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                toggleButton
            }
        }
    }

    @ViewBuilder
    private var toggleButton: some View {
        if tunnel.isConnected || tunnel.status == .connecting || tunnel.status == .reasserting {
            Button(role: .destructive) {
                tunnel.stop()
            } label: {
                Text("停止")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(tunnel.status == .disconnecting)
        } else {
            Button {
                start()
            } label: {
                Text("开启")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(profiles.selected == nil || tunnel.isBusy
                      || tunnel.status == .disconnecting)
        }
    }

    private func start() {
        guard let profile = profiles.selected else {
            errorText = TunnelError.noProfile.localizedDescription
            return
        }
        errorText = nil
        Task {
            do {
                let yaml = try profiles.yaml(for: profile)
                await tunnel.start(profileName: profile.name, yaml: yaml)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    // MARK: - 流量

    private var trafficCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("流量")
                    .font(.headline)
                if tunnel.isConnected {
                    LazyVGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())],
                        alignment: .leading, spacing: 12
                    ) {
                        metric("上行速率", Format.rate(tunnel.traffic.upRate))
                        metric("下行速率", Format.rate(tunnel.traffic.downRate))
                        metric("上行总量", Format.bytes(tunnel.traffic.upTotal))
                        metric("下行总量", Format.bytes(tunnel.traffic.downTotal))
                    }
                } else {
                    Text("连接后这里显示实时上下行速率与本次总量。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
        }
    }
}
