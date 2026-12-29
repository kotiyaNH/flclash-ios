import SwiftUI
import UIKit

/// 首页（原版仪表盘）：大开关卡、流量曲线、模式切换、
/// 当前节点/代理组概览、连接数。
struct HomeView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var settings: AppSettings
    @Binding var selectedTab: Int
    @State private var errorText: String?
    @State private var modeBusy = false

    var body: some View {
        PageScaffold(title: "FlClash") {
            switchCard
            if let failure = tunnel.lastFailure,
               !tunnel.isConnected || failure.source == "fallback" {
                failureCard(failure)
            }
            trafficCard
            modeCard
            overviewCard
            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
            }
        }
    }

    // MARK: - 大开关卡

    private var switchCard: some View {
        Card {
            VStack(spacing: 12) {
                Button {
                    toggle()
                } label: {
                    ZStack {
                        Circle()
                            .fill(tunnel.isConnected
                                  ? Theme.primaryContainer
                                  : Theme.cardInner)
                            .frame(width: 112, height: 112)
                        if tunnel.isTransitioning || tunnel.isBusy {
                            ProgressView()
                                .controlSize(.large)
                        } else {
                            Image(systemName: "power")
                                .font(.system(size: 44, weight: .medium))
                                .foregroundStyle(tunnel.isConnected
                                                 ? Theme.onPrimaryContainer
                                                 : Color.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(tunnel.status == .disconnecting
                          || (!tunnel.isConnected && profiles.selected == nil))
                .accessibilityLabel(tunnel.isConnected ? "停止" : "开启")

                Text(tunnel.statusText)
                    .font(.title2.bold())
                Text(switchSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(tunnel.detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                if tunnel.status == .connecting
                    || tunnel.status == .reasserting {
                    // 探针问到的扩展当前阶段，连上之前也看得见进展。
                    Text(tunnel.probeStageText ?? "等待扩展启动…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.primary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 失败卡（未连接且有定版失败记录时）

    private func failureCard(_ failure: TunnelFailure) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.error)
                    Text(failure.stageTitle)
                        .font(.headline)
                        .foregroundStyle(Theme.error)
                    Spacer()
                    Button {
                        UIPasteboard.general.string =
                            failure.copyText + startupLogCopySuffix
                    } label: {
                        Label("复制详情", systemImage: "doc.on.doc")
                            .font(.callout)
                    }
                }
                Text(failure.message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("发生时间：\(Format.dateTime(failure.at))"
                     + (failure.stage.map { " · 阶段 \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("去工具页看启动日志") { selectedTab = 3 }
                    .font(.callout)
            }
        }
    }

    /// 复制详情时附带启动日志尾巴，方便整段发出去排查。
    private var startupLogCopySuffix: String {
        guard !tunnel.startupLogs.isEmpty else { return "" }
        return "\n\n\(tunnel.startupLogsTitle)：\n"
            + tunnel.startupLogs.suffix(50).joined(separator: "\n")
    }

    private var switchSubtitle: String {
        if let profile = profiles.selected {
            if tunnel.isConnected,
               let active = tunnel.activeProfileName,
               active != profile.name {
                return "隧道里跑的是「\(active)」，当前选的是「\(profile.name)」，重新开启后切换"
            }
            return "当前配置：\(profile.name)"
        }
        return "还没有配置，先去「配置」页导入订阅或粘贴 YAML"
    }

    private func toggle() {
        errorText = nil
        if tunnel.isConnected || tunnel.status == .connecting
            || tunnel.status == .reasserting {
            tunnel.stop()
            return
        }
        guard let profile = profiles.selected else {
            errorText = TunnelError.noProfile.localizedDescription
            selectedTab = 2
            return
        }
        Task {
            do {
                let prepared = try profiles.sanitizedYAML(for: profile)
                let selections = settings.selectedProxies.filter {
                    prepared.usableNames.isEmpty
                        || prepared.usableNames.contains($0.value)
                }
                await tunnel.start(
                    profileName: profile.name, yaml: prepared.yaml,
                    mode: settings.mode,
                    selectedProxies: selections,
                    settings: settings.coreSettingsPayload,
                    onDemand: settings.onDemand
                )
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    // MARK: - 流量曲线

    private var trafficCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("流量")
                        .font(.headline)
                    Spacer()
                    if tunnel.isConnected {
                        Text("连接 \(tunnel.connectionCount)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.primary)
                    }
                }
                TrafficChart(samples: tunnel.trafficHistory)
                    .frame(height: 96)
                HStack(spacing: 16) {
                    metric(
                        icon: "arrow.up",
                        label: "上行",
                        value: Format.rate(tunnel.traffic.upRate),
                        sub: "总量 \(Format.bytes(tunnel.traffic.upTotal))"
                    )
                    metric(
                        icon: "arrow.down",
                        label: "下行",
                        value: Format.rate(tunnel.traffic.downRate),
                        sub: "总量 \(Format.bytes(tunnel.traffic.downTotal))"
                    )
                }
                if !tunnel.isConnected {
                    Text("连接后这里显示实时上下行曲线与本次总量。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func metric(icon: String, label: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.bold().monospacedDigit())
            Text(sub)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 模式切换

    private var modeCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("出站模式")
                    .font(.headline)
                HStack(spacing: 8) {
                    ForEach(ProxyMode.allCases) { mode in
                        modeButton(mode)
                    }
                }
                Text(tunnel.isConnected
                     ? "切换立即热生效。"
                     : "隧道未运行，先预选，开启时带入核心。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var displayedMode: ProxyMode {
        tunnel.liveMode ?? settings.mode
    }

    private func modeButton(_ mode: ProxyMode) -> some View {
        let selected = displayedMode == mode
        return Button {
            changeMode(mode)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: mode.icon)
                    .font(.title3)
                Text(mode.title)
                    .font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .foregroundStyle(selected ? Theme.onPrimaryContainer : Color.primary)
            .background(selected ? Theme.primaryContainer : Theme.cardInner)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(modeBusy)
    }

    private func changeMode(_ mode: ProxyMode) {
        errorText = nil
        guard tunnel.isConnected else {
            settings.mode = mode
            return
        }
        modeBusy = true
        Task {
            do {
                try await tunnel.setMode(mode)
                settings.mode = mode
            } catch {
                errorText = "切换模式失败：\(error.localizedDescription)"
            }
            modeBusy = false
        }
    }

    // MARK: - 当前节点 / 代理组概览

    private var overviewCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("代理概览")
                        .font(.headline)
                    Spacer()
                    Button("全部代理") { selectedTab = 1 }
                        .font(.callout)
                }
                if tunnel.isConnected, !tunnel.proxyGroups.isEmpty {
                    ForEach(Array(tunnel.proxyGroups.prefix(6))) { group in
                        HStack(spacing: 8) {
                            Text(group.name)
                                .font(.callout)
                                .lineLimit(1)
                            if let type = group.type {
                                TagChip(text: type)
                            }
                            Spacer()
                            Text(group.now ?? "—")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Theme.primary)
                                .lineLimit(1)
                        }
                    }
                    if tunnel.proxyGroups.count > 6 {
                        Text("还有 \(tunnel.proxyGroups.count - 6) 组，去代理页查看。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !settings.selectedProxies.isEmpty {
                    Text("已预选节点，开启后生效：")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ForEach(settings.selectedProxies.keys.sorted(), id: \.self) { group in
                        HStack(spacing: 8) {
                            Text(group).font(.callout).lineLimit(1)
                            Spacer()
                            Text(settings.selectedProxies[group] ?? "—")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Theme.primary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text(tunnel.isConnected
                         ? "正在读取代理组…"
                         : "开启后这里显示各代理组当前节点。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let core = tunnel.coreStatus, tunnel.isConnected {
                    let parts = [
                        core.running ? "核心运行中" : "核心未运行",
                        core.version.map { "版本 \($0)" },
                    ].compactMap { $0 }
                    Text(parts.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 实时流量曲线：下行 primary 实线+淡填充，上行 secondary 色线。
/// Canvas 手绘，不依赖 Charts 的泛型推断。
struct TrafficChart: View {
    var samples: [TrafficSample]

    var body: some View {
        Canvas { context, size in
            let baseline = Path { path in
                path.move(to: CGPoint(x: 0, y: size.height - 1))
                path.addLine(to: CGPoint(x: size.width, y: size.height - 1))
            }
            context.stroke(baseline, with: .color(Theme.outlineVariant), lineWidth: 1)
            guard samples.count >= 2 else { return }
            let maxRate = max(
                samples.map { max($0.upRate, $0.downRate) }.max() ?? 1, 1
            )
            func points(_ keyPath: KeyPath<TrafficSample, Int64>) -> [CGPoint] {
                samples.enumerated().map { index, sample in
                    let x = size.width * CGFloat(index) / CGFloat(samples.count - 1)
                    let ratio = CGFloat(sample[keyPath: keyPath]) / CGFloat(maxRate)
                    let y = size.height - 2 - ratio * (size.height - 8)
                    return CGPoint(x: x, y: y)
                }
            }
            let downPoints = points(\.downRate)
            var fill = Path()
            fill.move(to: CGPoint(x: 0, y: size.height))
            for point in downPoints { fill.addLine(to: point) }
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(Theme.primary.opacity(0.18)))
            strokeLine(points(\.downRate), color: Theme.primary, in: &context)
            strokeLine(points(\.upRate), color: Color.secondary, in: &context)
        }
        .background(Theme.cardInner.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func strokeLine(_ linePoints: [CGPoint], color: Color,
                            in context: inout GraphicsContext) {
        guard let first = linePoints.first else { return }
        var line = Path()
        line.move(to: first)
        for point in linePoints.dropFirst() { line.addLine(to: point) }
        context.stroke(
            line,
            with: .color(color),
            style: StrokeStyle(lineWidth: 2, lineJoin: .round)
        )
    }
}
