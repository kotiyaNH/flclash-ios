import Combine
import Foundation
import NetworkExtension

/// 隧道控制：NETunnelProviderManager 的加载/保存/启停，
/// 以及 sendProviderMessage 的 JSON 封装与流量轮询。
///
/// 架构约束（真机实测结论）：
/// - 主 App `com.lalve.livecontainer`，扩展 `com.lalve.livecontainer.tunnel`，
///   同一份描述文件签名，系统已认，VPN 能连通。
/// - App Group 容器不可访问，不依赖它：配置 YAML 经
///   `NETunnelProviderProtocol.providerConfiguration` 传扩展；
///   控制/状态/流量/日志/切节点经 `sendProviderMessage`（JSON，见 Models.swift）。
@MainActor
final class TunnelManager: ObservableObject {
    static let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"

    @Published private(set) var status: NEVPNStatus = .invalid
    /// 最近一次操作的人话说明/错误，界面直接展示。
    @Published private(set) var detailText: String = "正在读取 VPN 配置…"
    @Published private(set) var isBusy = false
    @Published private(set) var traffic: TrafficSnapshot = .zero
    @Published private(set) var proxyGroups: [ProxyGroup] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var coreStatus: CoreStatus?
    /// 当前 VPN 配置里装的是哪份配置（providerConfiguration 里的 name）。
    @Published private(set) var activeProfileName: String?

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?
    private var pollGeneration = 0

    var isConnected: Bool { status == .connected }
    var isTransitioning: Bool {
        status == .connecting || status == .disconnecting || status == .reasserting
    }

    /// 状态文案：准确对应系统状态，不用误导说法。
    var statusText: String {
        switch status {
        case .invalid: return "未配置"
        case .disconnected: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "已连接"
        case .reasserting: return "重连中"
        case .disconnecting: return "断开中"
        @unknown default: return "未知状态"
        }
    }

    init() {
        statusObserver = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatus()
            }
        }
        Task { await loadManager() }
    }

    deinit {
        if let statusObserver {
            NotificationCenter.default.removeObserver(statusObserver)
        }
        pollTask?.cancel()
    }

    // MARK: - 配置加载/保存

    /// 读取系统里已有的本 App VPN 配置（按扩展 Bundle ID 匹配）。
    func loadManager() async {
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let existing = managers.first(where: {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?
                    .providerBundleIdentifier == Self.providerBundleIdentifier
            }) {
                manager = existing
                if let proto = existing.protocolConfiguration as? NETunnelProviderProtocol {
                    activeProfileName = proto.providerConfiguration?["name"] as? String
                }
                detailText = "已找到现有 VPN 配置"
            } else {
                detailText = "尚无 VPN 配置，第一次开启时系统会请你确认添加"
            }
            refreshStatus()
        } catch {
            detailText = "读取 VPN 配置失败：\(error.localizedDescription)"
        }
    }

    /// 把所选配置写进 VPN 配置并保存。
    /// YAML 全文放 providerConfiguration["yaml"]，扩展启动时读取；
    /// serverAddress 是系统要求的占位字段，用配置名填充。
    private func saveManager(profileName: String, yaml: String) async throws -> NETunnelProviderManager {
        let manager = self.manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.providerBundleIdentifier
        proto.serverAddress = profileName.isEmpty ? "FlClash" : profileName
        proto.providerConfiguration = [
            "yaml": yaml,
            "name": profileName,
        ]
        manager.protocolConfiguration = proto
        manager.localizedDescription = "FlClash"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        // 保存后必须重新加载，否则 connection 拿到的还是旧配置。
        try await manager.loadFromPreferences()
        self.manager = manager
        activeProfileName = profileName
        return manager
    }

    // MARK: - 启停

    func start(profileName: String, yaml: String) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = try await saveManager(profileName: profileName, yaml: yaml)
            try manager.connection.startVPNTunnel()
            detailText = "已发出开启请求，等待连接…"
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

    /// 切换配置并重启隧道：先停，等系统真正断开再用新配置开启。
    func restart(profileName: String, yaml: String) async {
        if isConnected || isTransitioning {
            stop()
            // 最多等 10 秒断开；超时也继续尝试开启，系统会排队处理。
            for _ in 0..<100 where status != .disconnected && status != .invalid {
                try? await Task.sleep(nanoseconds: 100_000_000)
                refreshStatus()
            }
        }
        await start(profileName: profileName, yaml: yaml)
    }

    private func refreshStatus() {
        let previous = status
        status = manager?.connection.status ?? .invalid
        if status == .connected, previous != .connected {
            detailText = "隧道已连接，流量经核心转发"
        } else if status == .disconnected, previous == .disconnecting {
            detailText = "隧道已停止"
        }
        if isConnected {
            startPolling()
        } else {
            stopPolling()
            if status == .disconnected || status == .invalid {
                traffic = .zero
                coreStatus = nil
            }
        }
    }

    // MARK: - sendProviderMessage 封装

    /// 发一条 JSON 命令给扩展并等响应。隧道未运行时直接抛错，
    /// 不假装成功。5 秒无响应按超时处理。
    @discardableResult
    func send(
        _ command: TunnelCommand,
        group: String? = nil,
        name: String? = nil
    ) async throws -> [String: Any] {
        guard let session = manager?.connection as? NETunnelProviderSession,
              status == .connected || status == .reasserting else {
            throw TunnelError.notRunning
        }
        var payload: [String: Any] = ["cmd": command.rawValue]
        if let group { payload["group"] = group }
        if let name { payload["name"] = name }
        let data = try JSONSerialization.data(withJSONObject: payload)

        let responseData: Data? = try await withCheckedThrowingContinuation { continuation in
            let guardBox = ResumeGuard(continuation)
            do {
                try session.sendProviderMessage(data) { response in
                    guardBox.resume(returning: response)
                }
            } catch {
                guardBox.resume(throwing: error)
                return
            }
            // 超时兜底：扩展卡死时界面不能无限等。
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guardBox.resume(throwing: TunnelError.timeout)
            }
        }
        return try ProviderResponse.parse(responseData)
    }

    // MARK: - 业务命令

    func refreshTraffic() async {
        guard isConnected else { return }
        if let dict = try? await send(.traffic) {
            traffic = ProviderResponse.traffic(from: dict)
        }
        // 轮询失败不刷错误文案，避免状态区被瞬时失败污染；
        // 真断了会由 NEVPNStatusDidChange 把状态切走。
    }

    func refreshCoreStatus() async {
        guard isConnected else { return }
        if let dict = try? await send(.status) {
            coreStatus = ProviderResponse.coreStatus(from: dict)
        }
    }

    func refreshProxies() async throws {
        let dict = try await send(.proxies)
        proxyGroups = ProviderResponse.proxyGroups(from: dict)
    }

    /// 切换某代理组的当前节点；成功后回读列表，以扩展实际状态为准。
    func selectNode(group: String, name: String) async throws {
        try await send(.select, group: group, name: name)
        // 先本地更新让界面立刻有反馈，再回读校准。
        if let index = proxyGroups.firstIndex(where: { $0.name == group }) {
            proxyGroups[index].now = name
        }
        try? await refreshProxies()
    }

    func refreshLogs() async throws {
        let dict = try await send(.logs)
        let lines = ProviderResponse.logs(from: dict)
        // 只留最近 500 行，防长日志拖慢界面。
        logs = Array(lines.suffix(500))
    }

    // MARK: - 流量轮询（仅连接期间）

    private func startPolling() {
        guard pollTask == nil else { return }
        pollGeneration += 1
        let generation = pollGeneration
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self, self.isConnected else { break }
                await self.refreshTraffic()
                // 核心状态变化慢，5 秒查一次即可。
                if tick % 5 == 0 {
                    await self.refreshCoreStatus()
                }
                tick += 1
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            // 只清自己这一代，避免旧任务退出时误清新任务的引用导致双轮询。
            if let self, self.pollGeneration == generation {
                self.pollTask = nil
            }
        }
    }

    private func stopPolling() {
        pollGeneration += 1
        pollTask?.cancel()
        pollTask = nil
    }
}

/// 保证 continuation 只 resume 一次（响应与超时竞速时）。
private final class ResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data?, Error>?

    init(_ continuation: CheckedContinuation<Data?, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: Data?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(throwing: error)
    }
}
