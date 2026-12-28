import Combine
import Foundation
import NetworkExtension

/// 隧道控制：NETunnelProviderManager 的加载/保存/启停，
/// 以及 sendProviderMessage 的 JSON 封装与流量轮询。
///
/// 架构约束（真机实测结论）：
/// - 主 App `com.lalve.livecontainer`，扩展 `com.lalve.livecontainer.tunnel`，
///   同一份描述文件签名，系统已认，VPN 能连通。
/// - App Group 容器不可访问，不依赖它：启动时配置经
///   `providerConfiguration` 传扩展（configYAML / name / mode /
///   selectedProxies / settings）；运行中控制经 `sendProviderMessage`
///   （命令契约见 Models.swift）。
@MainActor
final class TunnelManager: ObservableObject {
    static let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"

    /// providerConfiguration 体积风险线：VPN 偏好设置对配置体积有上限，
    /// 超过警告线在状态区明说，超过硬上限直接拒绝开启并说明原因，
    /// 不让系统保存静默失败。数值待真机实测校准。
    static let configWarnBytes = 1_000_000
    static let configMaxBytes = 8_000_000

    @Published private(set) var status: NEVPNStatus = .invalid
    /// 最近一次操作的人话说明/错误，界面直接展示。
    @Published private(set) var detailText: String = "正在读取 VPN 配置…"
    @Published private(set) var isBusy = false
    @Published private(set) var traffic: TrafficSnapshot = .zero
    /// 流量曲线采样（最近 60 秒）。
    @Published private(set) var trafficHistory: [TrafficSample] = []
    @Published private(set) var proxyGroups: [ProxyGroup] = []
    @Published private(set) var connections: [ConnectionInfo] = []
    @Published private(set) var logs: [LogEntry] = []
    @Published private(set) var coreStatus: CoreStatus?
    /// 核心实际模式（mode 命令回读）；未连接时为 nil，界面用预选值。
    @Published private(set) var liveMode: ProxyMode?
    /// 当前 VPN 配置里装的是哪份配置（providerConfiguration 里的 name）。
    @Published private(set) var activeProfileName: String?

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?
    private var pollGeneration = 0
    private var sampleCounter = 0

    var isConnected: Bool { status == .connected }
    var isTransitioning: Bool {
        status == .connecting || status == .disconnecting || status == .reasserting
    }
    var connectionCount: Int {
        coreStatus?.connectionCount ?? connections.count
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

    /// 把所选配置与预选（模式/节点/核心设置）写进 VPN 配置并保存。
    /// serverAddress 是系统要求的占位字段，用配置名填充。
    private func saveManager(
        profileName: String,
        yaml: String,
        mode: ProxyMode,
        selectedProxies: [String: String],
        settings: [String: Any],
        onDemand: Bool
    ) async throws -> NETunnelProviderManager {
        let bytes = yaml.utf8.count
        guard bytes <= Self.configMaxBytes else {
            throw TunnelError.configTooLarge(bytes: bytes)
        }
        let manager = self.manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.providerBundleIdentifier
        proto.serverAddress = profileName.isEmpty ? "FlClash" : profileName
        proto.providerConfiguration = [
            "configYAML": yaml,
            "name": profileName,
            "mode": mode.rawValue,
            "selectedProxies": selectedProxies,
            "settings": settings,
        ]
        manager.protocolConfiguration = proto
        manager.localizedDescription = "FlClash"
        manager.isEnabled = true
        if onDemand {
            let rule = NEOnDemandRuleConnect()
            rule.interfaceTypeMatch = .any
            manager.onDemandRules = [rule]
            manager.isOnDemandEnabled = true
        } else {
            manager.isOnDemandEnabled = false
            manager.onDemandRules = nil
        }
        try await manager.saveToPreferences()
        // 保存后必须重新加载，否则 connection 拿到的还是旧配置。
        try await manager.loadFromPreferences()
        self.manager = manager
        activeProfileName = profileName
        if bytes > Self.configWarnBytes {
            detailText = "配置较大（\(Format.bytes(Int64(bytes)))），"
                + "若开启失败请精简规则"
        }
        return manager
    }

    /// 只改按需连接开关并保存，不重启隧道；尚无 VPN 配置时下次开启带入。
    func applyOnDemand(_ enabled: Bool) async {
        guard let manager else { return }
        if enabled {
            let rule = NEOnDemandRuleConnect()
            rule.interfaceTypeMatch = .any
            manager.onDemandRules = [rule]
            manager.isOnDemandEnabled = true
        } else {
            manager.isOnDemandEnabled = false
            manager.onDemandRules = nil
        }
        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
        } catch {
            detailText = "保存按需连接失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 启停

    func start(
        profileName: String,
        yaml: String,
        mode: ProxyMode,
        selectedProxies: [String: String],
        settings: [String: Any],
        onDemand: Bool
    ) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let manager = try await saveManager(
                profileName: profileName, yaml: yaml, mode: mode,
                selectedProxies: selectedProxies, settings: settings,
                onDemand: onDemand
            )
            try manager.connection.startVPNTunnel()
            if detailText.isEmpty || !detailText.hasPrefix("配置较大") {
                detailText = "已发出开启请求，等待连接…"
            }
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
    func restart(
        profileName: String,
        yaml: String,
        mode: ProxyMode,
        selectedProxies: [String: String],
        settings: [String: Any],
        onDemand: Bool
    ) async {
        if isConnected || isTransitioning {
            stop()
            // 最多等 10 秒断开；超时也继续尝试开启，系统会排队处理。
            for _ in 0..<100 where status != .disconnected && status != .invalid {
                try? await Task.sleep(nanoseconds: 100_000_000)
                refreshStatus()
            }
        }
        await start(
            profileName: profileName, yaml: yaml, mode: mode,
            selectedProxies: selectedProxies, settings: settings,
            onDemand: onDemand
        )
    }

    private func refreshStatus() {
        let previous = status
        status = manager?.connection.status ?? .invalid
        if status == .connected, previous != .connected {
            detailText = "隧道已连接，流量经核心转发"
            Task {
                await refreshCoreStatus()
                try? await refreshMode()
                try? await refreshProxies()
                try? await refreshConnections()
            }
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
                liveMode = nil
                connections = []
            }
        }
    }

    // MARK: - sendProviderMessage 封装

    /// 发一条 JSON 命令给扩展并等响应。隧道未运行时直接抛错，
    /// 不假装成功。默认 5 秒无响应按超时处理（测速放宽）。
    @discardableResult
    func send(
        _ command: TunnelCommand,
        parameters: [String: Any] = [:],
        timeoutSeconds: Double = 5
    ) async throws -> [String: Any] {
        guard let session = manager?.connection as? NETunnelProviderSession,
              status == .connected || status == .reasserting else {
            throw TunnelError.notRunning
        }
        var payload: [String: Any] = ["cmd": command.rawValue]
        for (key, value) in parameters {
            payload[key] = value
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let timeoutNs = UInt64(timeoutSeconds * 1_000_000_000)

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
                try? await Task.sleep(nanoseconds: timeoutNs)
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
            sampleCounter += 1
            trafficHistory.append(TrafficSample(
                id: sampleCounter,
                upRate: traffic.upRate,
                downRate: traffic.downRate
            ))
            if trafficHistory.count > 60 {
                trafficHistory.removeFirst(trafficHistory.count - 60)
            }
        }
        // 轮询失败不刷错误文案，避免状态区被瞬时失败污染；
        // 真断了会由 NEVPNStatusDidChange 把状态切走。
    }

    func refreshCoreStatus() async {
        guard isConnected else { return }
        if let dict = try? await send(.status) {
            coreStatus = ProviderResponse.coreStatus(from: dict)
            if let mode = ProviderResponse.mode(from: dict) {
                liveMode = mode
            }
        }
    }

    func refreshProxies() async throws {
        let dict = try await send(.proxies)
        var groups = ProviderResponse.proxyGroups(from: dict)
        // 回读可能不带延迟，保留本地已测结果，避免测速后刷新清掉。
        let knownDelays: [String: Int] = Dictionary(
            proxyGroups.flatMap { $0.nodes.compactMap { node in
                node.delay.map { (node.name, $0) }
            } },
            uniquingKeysWith: { first, _ in first }
        )
        for groupIndex in groups.indices {
            for nodeIndex in groups[groupIndex].nodes.indices
            where groups[groupIndex].nodes[nodeIndex].delay == nil {
                let name = groups[groupIndex].nodes[nodeIndex].name
                groups[groupIndex].nodes[nodeIndex].delay = knownDelays[name]
            }
        }
        proxyGroups = groups
    }

    /// 切换某代理组的当前节点（热生效）；成功后回读，以扩展实际状态为准。
    func selectNode(group: String, name: String) async throws {
        try await send(.select, parameters: ["group": group, "name": name])
        if let index = proxyGroups.firstIndex(where: { $0.name == group }) {
            proxyGroups[index].now = name
        }
        try? await refreshProxies()
    }

    /// 查询核心实际模式并同步 liveMode。
    @discardableResult
    func refreshMode() async throws -> ProxyMode? {
        let dict = try await send(.mode)
        if let mode = ProviderResponse.mode(from: dict) {
            liveMode = mode
        }
        return liveMode
    }

    /// 热切换模式；扩展回读确认后才更新 liveMode，失败抛错不假装。
    func setMode(_ mode: ProxyMode) async throws {
        let dict = try await send(.mode, parameters: ["mode": mode.rawValue])
        liveMode = ProviderResponse.mode(from: dict) ?? mode
    }

    func refreshConnections() async throws {
        let dict = try await send(.connections)
        connections = ProviderResponse.connections(from: dict)
    }

    func closeConnection(id: String) async throws {
        try await send(.closeConnection, parameters: ["id": id])
        connections.removeAll { $0.id == id }
        try? await refreshConnections()
    }

    func closeAllConnections() async throws {
        try await send(.closeAllConnections)
        connections = []
        try? await refreshConnections()
    }

    /// 延迟测试：group/name 都不给测全部，给 group 测整组，给 name 测单个。
    /// 结果写回 proxyGroups 节点延迟并返回。
    @discardableResult
    func testDelay(
        group: String? = nil,
        name: String? = nil,
        url: String,
        timeoutMs: Int = 5000
    ) async throws -> [String: Int] {
        var parameters: [String: Any] = ["url": url, "timeout": timeoutMs]
        if let group { parameters["group"] = group }
        if let name { parameters["name"] = name }
        // 整组/全部测速耗时长，主 App 等待放宽到 30 秒。
        let dict = try await send(.delay, parameters: parameters, timeoutSeconds: 30)
        let results = ProviderResponse.delays(from: dict)
        for groupIndex in proxyGroups.indices {
            for nodeIndex in proxyGroups[groupIndex].nodes.indices {
                let nodeName = proxyGroups[groupIndex].nodes[nodeIndex].name
                if let delay = results[nodeName] {
                    proxyGroups[groupIndex].nodes[nodeIndex].delay = delay
                }
            }
        }
        return results
    }

    /// 核心可控项热应用；扩展失败回 {error}，这里如实抛给界面。
    func applySettings(_ settings: [String: Any]) async throws {
        try await send(.settings, parameters: settings)
    }

    func refreshLogs() async throws {
        let dict = try await send(.logs)
        let entries = ProviderResponse.logs(from: dict)
        // 只留最近 500 行，防长日志拖慢界面。
        logs = Array(entries.suffix(500))
    }

    func clearLogsLocally() {
        logs = []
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
                // 核心状态与连接数变化慢，5 秒查一次即可。
                if tick % 5 == 0 {
                    await self.refreshCoreStatus()
                    try? await self.refreshConnections()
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
