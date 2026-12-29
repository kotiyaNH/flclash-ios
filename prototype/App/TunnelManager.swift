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
///   selectedProxies / settings / attemptID / sanitized）；运行中控制经
///   `sendProviderMessage`（命令契约见 Models.swift）。
/// - 失败必须可见：connecting 期间每秒探针问扩展当前阶段；断开后用
///   `fetchLastDisconnectError` + 探针证据分类定版 `lastFailure`，
///   与启动日志一起落盘，首页失败卡/日志页直接展示，不再只剩「已停止」。
@MainActor
final class TunnelManager: ObservableObject {
    static let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"
    /// 扩展启动失败 error 的 domain（扩展 ID + ".start"），
    /// code 为阶段序号，描述带 "[attempt:<id> stage:<raw>]" 前缀。
    static let startErrorDomain = providerBundleIdentifier + ".start"
    /// 上次尝试（失败记录 + 启动日志）落盘键。
    static let lastAttemptDefaultsKey = "flclash.lastAttempt"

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
    /// 最近一次开启失败的定版记录；用户主动停止不生成，成功连上且
    /// 配置被核心接受后清除。落盘，App 重启后读回。
    @Published private(set) var lastFailure: TunnelFailure?
    /// 扩展启动日志（探针 startupLogTail / logs 的 startupLogs），落盘。
    @Published private(set) var startupLogs: [String] = []
    /// connecting 探针问到的当前阶段文案；未探到为 nil。
    @Published private(set) var probeStageText: String?

    /// 日志页启动日志段标题：本次尝试的叫「本次」，落盘读回的叫「上次」。
    var startupLogsTitle: String {
        startupLogsFromPreviousSession ? "上次启动日志" : "本次启动日志"
    }

    private var manager: NETunnelProviderManager?
    private var statusObserver: NSObjectProtocol?
    private var pollTask: Task<Void, Never>?
    private var pollGeneration = 0
    private var sampleCounter = 0
    private var probeTask: Task<Void, Never>?
    private var probeGeneration = 0

    // 本次尝试的证据链（分类断开原因用）。
    private var currentAttemptID: String?
    private var attemptStartedAt: Date?
    private var userRequestedStop = false
    private var everConnectedThisAttempt = false
    private var probeEverResponded = false
    private var lastSeenStage: String?
    private var lastSeenStageTitle: String?
    /// status 里 previousAttempt 带的上一次错误（防御性解析，作旁证）。
    private var previousAttemptError: String?
    private var statusHistory: [(status: NEVPNStatus, at: Date)] = []
    /// 已定版分类的尝试 ID，防 disconnected 重复通知重复定版。
    private var classifiedAttemptID: String?
    private var startupLogsFromPreviousSession = false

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
        restoreLastAttempt()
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
        probeTask?.cancel()
    }

    // MARK: - 上次尝试落盘（失败记录 + 启动日志）

    private struct PersistedAttempt: Codable {
        var failure: TunnelFailure?
        var startupLogs: [String]
        var attemptID: String?
        var savedAt: Date
    }

    private func restoreLastAttempt() {
        guard let data = UserDefaults.standard
                .data(forKey: Self.lastAttemptDefaultsKey),
              let saved = try? JSONDecoder().decode(
                PersistedAttempt.self, from: data)
        else { return }
        lastFailure = saved.failure
        startupLogs = saved.startupLogs
        startupLogsFromPreviousSession = !saved.startupLogs.isEmpty
    }

    private func persistLastAttempt() {
        let saved = PersistedAttempt(
            failure: lastFailure,
            startupLogs: Array(startupLogs.suffix(300)),
            attemptID: currentAttemptID ?? lastFailure?.attemptID,
            savedAt: Date()
        )
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(
                data, forKey: Self.lastAttemptDefaultsKey)
        }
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
        onDemand: Bool,
        attemptID: String,
        sanitized: Bool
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
            // attemptID 让扩展在 status/失败 error 里回带对账；
            // sanitized 表示 YAML 已在主 App 侧清理过。
            "attemptID": attemptID,
            "sanitized": sanitized,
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
        onDemand: Bool,
        sanitized: Bool = true
    ) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        // 新尝试：生成 attemptID 并重置证据链；旧失败卡先撤下，
        // 本次结果出来后重新定版（落盘同步清，防中途杀 App 串账）。
        let attemptID = UUID().uuidString
        currentAttemptID = attemptID
        attemptStartedAt = Date()
        userRequestedStop = false
        everConnectedThisAttempt = false
        probeEverResponded = false
        lastSeenStage = nil
        lastSeenStageTitle = nil
        previousAttemptError = nil
        statusHistory = []
        probeStageText = nil
        lastFailure = nil
        startupLogs = []
        startupLogsFromPreviousSession = false
        persistLastAttempt()
        do {
            let manager = try await saveManager(
                profileName: profileName, yaml: yaml, mode: mode,
                selectedProxies: selectedProxies, settings: settings,
                onDemand: onDemand, attemptID: attemptID,
                sanitized: sanitized
            )
            try manager.connection.startVPNTunnel()
            if detailText.isEmpty || !detailText.hasPrefix("配置较大") {
                detailText = "已发出开启请求，等待扩展启动…"
            }
            refreshStatus()
            // 状态可能还没切到 connecting，探针先起，循环内自判。
            startProbe()
        } catch {
            let failure = TunnelFailure(
                stage: "startRequest",
                stageTitle: "保存配置或发出开启请求失败",
                message: error.localizedDescription,
                at: Date(),
                source: "startRequest",
                attemptID: attemptID
            )
            lastFailure = failure
            detailText = "开启失败：\(failure.stageTitle)"
            // 本次已定版，后续 disconnected 通知不再二次分类覆盖。
            classifiedAttemptID = attemptID
            currentAttemptID = nil
            persistLastAttempt()
            refreshStatus()
        }
    }

    func stop() {
        // 标记用户主动停：断开分类时不生成失败卡。
        userRequestedStop = true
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
        onDemand: Bool,
        sanitized: Bool = true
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
            onDemand: onDemand, sanitized: sanitized
        )
    }

    private func refreshStatus() {
        let previous = status
        status = manager?.connection.status ?? .invalid
        if status != previous {
            statusHistory.append((status: status, at: Date()))
            if statusHistory.count > 32 {
                statusHistory.removeFirst(statusHistory.count - 32)
            }
        }
        if status == .connected, previous != .connected {
            everConnectedThisAttempt = true
            stopProbe()
            probeStageText = nil
            // 先按正常连上说；核心若拒绝配置，refreshCoreStatus
            // 读到 lastError 后会改成 fallback 保活文案。
            detailText = "隧道已连接，流量经核心转发"
            Task {
                await refreshCoreStatus()
                try? await refreshMode()
                try? await refreshProxies()
                try? await refreshConnections()
            }
        } else if status == .connecting, previous != .connecting {
            if probeStageText == nil {
                detailText = "已发出开启请求，等待扩展启动…"
            }
            startProbe()
        } else if status == .disconnected, previous != .disconnected {
            stopProbe()
            probeStageText = nil
            if previous == .connecting || previous == .reasserting {
                // 没连上就停：先明说正在确认原因，分类定版后换成具体阶段。
                detailText = userRequestedStop
                    ? "隧道已停止"
                    : "连接失败，正在确认原因…"
            } else if previous == .disconnecting {
                detailText = "隧道已停止"
            } else if previous == .connected {
                detailText = userRequestedStop
                    ? "隧道已停止"
                    : "隧道已断开，正在确认原因…"
            }
            classifyDisconnectIfNeeded()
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
                // lastFailure / startupLogs / logs 是失败证据，不清。
            }
        }
    }

    // MARK: - connecting 探针（每秒问扩展当前阶段）

    private func startProbe() {
        guard probeTask == nil else { return }
        probeGeneration += 1
        let generation = probeGeneration
        probeTask = Task { [weak self] in
            // 最多探 3 分钟防泄漏；disconnected/invalid 不自退——
            // start 后状态可能还没切到 connecting，终态由
            // refreshStatus 的 stopProbe 负责停，避免竞速丢探针。
            for _ in 0..<180 {
                if Task.isCancelled { break }
                guard let self else { break }
                if self.status == .connected { break }
                if self.status == .connecting
                    || self.status == .reasserting {
                    await self.probeOnce()
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if let self, self.probeGeneration == generation {
                self.probeTask = nil
            }
        }
    }

    private func stopProbe() {
        probeGeneration += 1
        probeTask?.cancel()
        probeTask = nil
    }

    private func probeOnce() async {
        do {
            let dict = try await send(
                .status, timeoutSeconds: 2, allowConnecting: true)
            probeEverResponded = true
            ingestStatusDict(dict)
            if status == .connecting || status == .reasserting {
                if let title = lastSeenStageTitle {
                    probeStageText = title
                    detailText = "连接中：\(title)"
                } else {
                    probeStageText = "扩展已响应，等待核心就绪"
                    detailText = "连接中：扩展已响应，等待核心就绪"
                }
            }
        } catch {
            // 扩展还没起来时探针必然失败，不刷错误文案；
            // 「从未响应」本身就是断开分类的证据（probeEverResponded）。
            if !probeEverResponded,
               status == .connecting || status == .reasserting {
                probeStageText = "等待扩展启动…"
            }
        }
    }

    /// status 响应统一入口：阶段、启动日志尾巴、previousAttempt 旁证、
    /// fallback 保活判定都在这里收口（探针与 connected 轮询共用）。
    private func ingestStatusDict(_ dict: [String: Any]) {
        let parsed = ProviderResponse.coreStatus(from: dict)
        if let stage = parsed.stage {
            lastSeenStage = stage
        }
        if let title = parsed.stageTitle {
            lastSeenStageTitle = title
        }
        if let previous = dict["previousAttempt"] as? [String: Any],
           let message = (previous["lastError"] as? String)
            ?? (previous["message"] as? String),
           !message.isEmpty,
           (previous["attemptID"] as? String) != currentAttemptID {
            previousAttemptError = message
        }
        let tail = ProviderResponse.startupLogTail(from: dict)
        if !tail.isEmpty {
            startupLogs = Array(tail.suffix(300))
            startupLogsFromPreviousSession = false
            persistLastAttempt()
        }
        if isConnected {
            updateFallbackFailure(from: parsed)
        }
    }

    /// connected 但 status 带 lastError：扩展用 fallback 空配置保活，
    /// 隧道通、核心无配置，必须明说，不能显示成正常已连接。
    private func updateFallbackFailure(from parsed: CoreStatus) {
        if let message = parsed.lastError {
            let failure = TunnelFailure(
                stage: parsed.lastErrorStage ?? parsed.stage,
                stageTitle: "隧道已连接但配置被核心拒绝",
                message: message
                    + "\n核心现在以空配置保活，流量不会按所选配置转发；"
                    + "修正配置后重新开启。",
                at: Date(),
                source: "fallback",
                attemptID: parsed.attemptID ?? currentAttemptID
            )
            if lastFailure?.source != "fallback"
                || lastFailure?.message != failure.message {
                lastFailure = failure
                persistLastAttempt()
            }
            detailText = "隧道已连接但配置被核心拒绝，核心以空配置保活"
        } else if lastFailure?.source == "fallback" {
            lastFailure = nil
            persistLastAttempt()
            detailText = "隧道已连接，流量经核心转发"
        } else if lastFailure != nil, everConnectedThisAttempt {
            // 本次已成功连上且核心无报错，旧失败记录撤下。
            lastFailure = nil
            persistLastAttempt()
        }
    }

    // MARK: - 断开分类（fetchLastDisconnectError + 探针证据）

    private func classifyDisconnectIfNeeded() {
        guard let attemptID = currentAttemptID,
              classifiedAttemptID != attemptID else { return }
        classifiedAttemptID = attemptID
        let wasUserStop = userRequestedStop
        let wasConnected = everConnectedThisAttempt
        let probeResponded = probeEverResponded
        let seenStage = lastSeenStage
        let seenTitle = lastSeenStageTitle
        let startedAt = attemptStartedAt
        let previousError = previousAttemptError
        guard let connection = manager?.connection else {
            finishClassification(
                attemptID: attemptID, wasUserStop: wasUserStop,
                wasConnected: wasConnected, probeResponded: probeResponded,
                seenStage: seenStage, seenTitle: seenTitle,
                startedAt: startedAt, previousError: previousError,
                disconnectError: nil)
            return
        }
        connection.fetchLastDisconnectError { [weak self] error in
            Task { @MainActor in
                self?.finishClassification(
                    attemptID: attemptID, wasUserStop: wasUserStop,
                    wasConnected: wasConnected,
                    probeResponded: probeResponded,
                    seenStage: seenStage, seenTitle: seenTitle,
                    startedAt: startedAt, previousError: previousError,
                    disconnectError: error)
            }
        }
    }

    private func finishClassification(
        attemptID: String,
        wasUserStop: Bool,
        wasConnected: Bool,
        probeResponded: Bool,
        seenStage: String?,
        seenTitle: String?,
        startedAt: Date?,
        previousError: String?,
        disconnectError: Error?
    ) {
        // 回调回来时已是下一次尝试（restart 竞速），旧账不串新账。
        guard currentAttemptID == attemptID else { return }
        currentAttemptID = nil
        if wasUserStop {
            detailText = "隧道已停止"
            // fallback 卡说的是「已连接但…」，停掉后不再成立，撤下。
            if lastFailure?.source == "fallback" {
                lastFailure = nil
                persistLastAttempt()
            }
            return
        }
        let elapsed = startedAt.map {
            max(0, Int(Date().timeIntervalSince($0).rounded()))
        }
        let elapsedText = elapsed.map { "（本次尝试持续约 \($0) 秒）" } ?? ""
        var failure: TunnelFailure?

        if let disconnectError,
           (disconnectError as NSError).domain == Self.startErrorDomain {
            let nsError = disconnectError as NSError
            let parsed = Self.parseStartErrorPrefix(
                nsError.localizedDescription)
            if parsed.attemptID == nil || parsed.attemptID == attemptID {
                // 干净失败：扩展自己报错停下，attempt 对上，证据最硬。
                let stage = parsed.stage ?? seenStage
                let title = (stage != nil && stage == seenStage)
                    ? (seenTitle ?? "启动失败")
                    : "启动失败"
                failure = TunnelFailure(
                    stage: stage,
                    stageTitle: stage.map { "\(title)（阶段 \($0)）" }
                        ?? title,
                    message: parsed.message + elapsedText,
                    at: Date(),
                    source: "disconnectError",
                    attemptID: attemptID
                )
            }
            // attempt 对不上：系统留的是上一次的错误，本次按探针证据分类，
            // 并在原因里注明，不拿旧错误冒充本次原因。
            if failure == nil {
                failure = evidenceFailure(
                    attemptID: attemptID, wasConnected: wasConnected,
                    probeResponded: probeResponded, seenStage: seenStage,
                    seenTitle: seenTitle, elapsedText: elapsedText,
                    extra: "系统记录的断开错误属于上一次尝试"
                        + "（\(parsed.message)），不是本次原因。")
            }
        } else if let disconnectError {
            let nsError = disconnectError as NSError
            let systemText = "系统断开错误 \(nsError.domain) "
                + "code \(nsError.code)：\(nsError.localizedDescription)"
            if wasConnected {
                failure = TunnelFailure(
                    stage: seenStage,
                    stageTitle: "连上后掉线",
                    message: systemText + elapsedText,
                    at: Date(), source: "dropped", attemptID: attemptID)
            } else if probeResponded {
                failure = TunnelFailure(
                    stage: seenStage,
                    stageTitle: "扩展中途停止（崩溃或被系统回收）",
                    message: "扩展曾响应探针"
                        + (seenTitle.map { "，最后阶段「\($0)」" } ?? "")
                        + "，随后停止且未给出启动错误。\(systemText)"
                        + elapsedText,
                    at: Date(), source: "crash", attemptID: attemptID)
            } else {
                failure = TunnelFailure(
                    stage: seenStage,
                    stageTitle: "扩展没起来",
                    message: "扩展从未响应探针，隧道随即停止。"
                        + systemText + elapsedText,
                    at: Date(), source: "notStarted", attemptID: attemptID)
            }
        } else {
            failure = evidenceFailure(
                attemptID: attemptID, wasConnected: wasConnected,
                probeResponded: probeResponded, seenStage: seenStage,
                seenTitle: seenTitle, elapsedText: elapsedText,
                extra: previousError.map {
                    "扩展记录的上一次尝试错误：\($0)"
                })
        }

        if let failure {
            lastFailure = failure
            detailText = "开启失败：\(failure.stageTitle)"
            persistLastAttempt()
        }
    }

    /// 无可用 disconnect error 时按探针证据分类。
    private func evidenceFailure(
        attemptID: String,
        wasConnected: Bool,
        probeResponded: Bool,
        seenStage: String?,
        seenTitle: String?,
        elapsedText: String,
        extra: String?
    ) -> TunnelFailure {
        let suffix = (extra.map { "\n\($0)" } ?? "") + elapsedText
        if wasConnected {
            return TunnelFailure(
                stage: seenStage,
                stageTitle: "连上后掉线",
                message: "隧道曾连接成功随后断开，系统未给出断开原因。"
                    + suffix,
                at: Date(), source: "dropped", attemptID: attemptID)
        }
        if probeResponded {
            return TunnelFailure(
                stage: seenStage,
                stageTitle: "扩展中途停止（崩溃或被系统回收）",
                message: "扩展曾响应探针"
                    + (seenTitle.map { "，最后阶段「\($0)」" } ?? "")
                    + "，随后停止且未给出启动错误，"
                    + "多为扩展崩溃或被系统回收。" + suffix,
                at: Date(), source: "crash", attemptID: attemptID)
        }
        return TunnelFailure(
            stage: seenStage,
            stageTitle: "扩展没起来",
            message: "扩展从未响应探针，隧道随即停止，"
                + "系统也未给出断开原因。" + suffix,
            at: Date(), source: "notStarted", attemptID: attemptID)
    }

    /// 解析 "[attempt:<id> stage:<raw>] 原因" 前缀；无前缀原样返回。
    private static func parseStartErrorPrefix(
        _ description: String
    ) -> (attemptID: String?, stage: String?, message: String) {
        guard description.hasPrefix("[attempt:"),
              let close = description.firstIndex(of: "]") else {
            return (nil, nil, description)
        }
        let head = description[description.index(
            after: description.startIndex)..<close]
        var attemptID: String?
        var stage: String?
        for token in head.split(separator: " ") {
            if token.hasPrefix("attempt:") {
                attemptID = String(token.dropFirst("attempt:".count))
            } else if token.hasPrefix("stage:") {
                stage = String(token.dropFirst("stage:".count))
            }
        }
        let rest = description[description.index(after: close)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (attemptID, stage, rest.isEmpty ? description : rest)
    }

    // MARK: - sendProviderMessage 封装

    /// 发一条 JSON 命令给扩展并等响应。隧道未运行时直接抛错，
    /// 不假装成功。默认 5 秒无响应按超时处理（测速放宽）。
    /// allowConnecting 只放行 status/logs：connecting 探针与启动日志
    /// 要在连上之前就能问，其余命令仍须 connected。
    @discardableResult
    func send(
        _ command: TunnelCommand,
        parameters: [String: Any] = [:],
        timeoutSeconds: Double = 5,
        allowConnecting: Bool = false
    ) async throws -> [String: Any] {
        let connectingProbe = allowConnecting
            && (command == .status || command == .logs)
            && (status == .connecting || status == .reasserting)
        guard let session = manager?.connection as? NETunnelProviderSession,
              status == .connected || status == .reasserting
                || connectingProbe else {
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
            // 阶段/启动日志/fallback 保活判定统一收口。
            ingestStatusDict(dict)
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
        // connecting 期间也允许拉：启动日志正是失败时最需要的证据。
        let dict = try await send(.logs, allowConnecting: true)
        let entries = ProviderResponse.logs(from: dict)
        // 只留最近 500 行，防长日志拖慢界面。
        logs = Array(entries.suffix(500))
        let startup = ProviderResponse.startupLogs(from: dict)
        if !startup.isEmpty {
            startupLogs = Array(startup.suffix(300))
            startupLogsFromPreviousSession = false
            persistLastAttempt()
        }
    }

    func clearLogsLocally() {
        logs = []
        startupLogs = []
        startupLogsFromPreviousSession = false
        persistLastAttempt()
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
