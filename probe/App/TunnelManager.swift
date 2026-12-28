import Foundation
import NetworkExtension
import Combine

/// Packet Tunnel 权限探针：只验证签名/权限链路。
/// 主 App Bundle ID 必须与描述文件显式 App ID 一致（com.lalve.livecontainer），
/// 扩展为子 Bundle ID（com.lalve.livecontainer.tunnel），无自己的描述文件。
@MainActor
final class TunnelManager: ObservableObject {
    static let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"
    static let appGroupIdentifier = "group.com.lalve.livecontainer"

    @Published private(set) var statusText: String = "未知"
    @Published private(set) var detailText: String = "尚未读取 VPN 配置"
    @Published private(set) var groupContainerText: String = "未检查"
    @Published private(set) var extensionMarkerText: String = "未检查"
    @Published private(set) var isBusy: Bool = false

    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatus()
            }
        }
        checkGroupContainer()
        Task { await loadManager() }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func checkGroupContainer() {
        if let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) {
            groupContainerText = "可访问：\(url.lastPathComponent)"
            let marker = url.appendingPathComponent("probe-status.txt")
            if let text = try? String(contentsOf: marker, encoding: .utf8) {
                extensionMarkerText = text
            } else {
                extensionMarkerText = "暂无扩展写入的标记（隧道未成功启动过，或扩展无 App Group 权限）"
            }
        } else {
            groupContainerText = "不可访问（App Group 权限未生效）"
            extensionMarkerText = "无法读取"
        }
    }

    func loadManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                    .providerBundleIdentifier == Self.providerBundleIdentifier
            }) {
                manager = existing
                detailText = "已找到现有 VPN 配置"
            } else {
                detailText = "尚无 VPN 配置，点「开启隧道」时创建（系统应弹添加 VPN 配置确认）"
            }
            refreshStatus()
        } catch {
            detailText = "读取 VPN 配置失败：\(error.localizedDescription)"
            statusText = "读取失败"
        }
    }

    func start() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = try await ensureManager()
            try manager.connection.startVPNTunnel()
            detailText = "已发出开启请求，等待状态变化…"
            refreshStatus()
        } catch {
            detailText = "开启失败：\(error.localizedDescription)"
            refreshStatus()
        }
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
        detailText = "已发出关闭请求"
        refreshStatus()
    }

    func refresh() {
        checkGroupContainer()
        Task { await loadManager() }
    }

    private func ensureManager() async throws -> NETunnelProviderManager {
        if let manager {
            return manager
        }
        let manager = NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.providerBundleIdentifier
        proto.serverAddress = "FlClash Probe"
        manager.protocolConfiguration = proto
        manager.localizedDescription = "FlClash 探针"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        self.manager = manager
        return manager
    }

    private func refreshStatus() {
        guard let manager else {
            statusText = "未配置"
            return
        }
        switch manager.connection.status {
        case .invalid:
            statusText = "无效（invalid）"
        case .disconnected:
            statusText = "已断开（disconnected）"
        case .connecting:
            statusText = "连接中（connecting）"
        case .connected:
            statusText = "已连接（connected）"
        case .reasserting:
            statusText = "重连中（reasserting）"
        case .disconnecting:
            statusText = "断开中（disconnecting）"
        @unknown default:
            statusText = "未知状态"
        }
        checkGroupContainer()
    }
}
