import CoreFoundation
import Darwin
import Foundation
import Network
import NetworkExtension
import os

/// FlClash iOS Packet Tunnel 扩展。
///
/// 架构约定（与主 App 对齐）：
/// - 主 App com.lalve.livecontainer，扩展 com.lalve.livecontainer.tunnel。
/// - 不依赖 App Group（签名后未生效）：配置经
///   NETunnelProviderProtocol.providerConfiguration 下发，键：
///   yaml(String)、name(String)、mode(String? rule|global|direct)、
///   selectedProxies([String:String]? 组名→节点名)、settings([String:Any]?，
///   与 handleAppMessage 的 settings 命令同口径)。
///   startTunnel options 同键兜底（selectedProxies/settings 需 plist 类型）。
/// - 控制/状态/流量/日志/切节点/模式/连接/测速/设置经 sendProviderMessage
///   的 JSON 协议（见 handleAppMessage 契约表）。
/// - 流量面：setTunnelNetworkSettings 建 utun，dup 出 fd 交 Concord 核心
///   concord_adopt_fd，再以 tun.start {"kind":"inherited"} 让核心用户态栈接管。
/// - 扩展内存约 50MB 上限：核心 options 用文档默认（2 worker / 44MiB 看门狗 /
///   6MiB 余量），宿主侧所有缓存（日志/连接/流量/状态）都设上限。
/// - 启动可观测：每阶段打点（StartStage）+ 落盘面包屑 startup-state.json，
///   失败编码进 NSError（domain/code/描述含 attempt 与 stage），主 App 即使
///   拿不到扩展日志也能从系统错误与 status 看到卡在哪一步、为什么。
/// - 配置容错：订阅 YAML 先经 ConfigSanitizer 一级清洗；config.apply 三级
///   降级（带 selection → 无 selection → aggressive 清洗），仍失败则
///   fallback 空配置保活隧道（错误全文进 status.lastError/warnings 明示，
///   不再整隧道立即停止且原因不可见）。注意 fallback 空配置下流量按核心
///   默认规则走，用户须从 lastError 知晓代理未生效。
final class PacketTunnelProvider: NEPacketTunnelProvider {
    // MARK: 与核心 TUN 栈对齐的网络参数
    //
    // 地址口径与 FlClash 安卓端一致（核心 vpn_options 的测试即以此为准）：
    // IPv4 172.19.0.1/30、DNS 172.19.0.2、IPv6 fdfe:dcba:9876::1/126、DNS ::2。
    // tun.start 的 address/dns 必须与这里下发给系统的完全一致，核心据此做
    // dns_hijack（172.19.0.2:53 / [fdfe:…::2]:53）与栈内地址绑定。
    // fake-ip 段 198.18.0.1/16 不与隧道地址冲突，靠默认路由进隧道。
    private enum TunnelNet {
        static let ipv4Address = "172.19.0.1"
        static let ipv4Mask = "255.255.255.252" // /30
        static let ipv4CIDR = "172.19.0.1/30"
        static let ipv4DNS = "172.19.0.2"
        static let ipv6Address = "fdfe:dcba:9876::1"
        static let ipv6PrefixLength = 126
        static let ipv6CIDR = "fdfe:dcba:9876::1/126"
        static let ipv6DNS = "fdfe:dcba:9876::2"
        /// 核心默认 MTU 9000（桌面/安卓 TUN），iOS utun + 蜂窝路径下取 1280：
        /// IPv6 最小 MTU，保证不分片；代价是小包开销略增。NE 设置与 tun.start 同值。
        static let mtu = 1280
    }

    /// 缓存上限（扩展约 50MB，核心看门狗 44MiB，宿主缓存必须小）。
    private enum CacheLimit {
        static let connections = 512
        static let connectionsInResponse = 256
        static let warnings = 20
        static let delayMembers = 256
        static let delayConcurrency = 4
    }

    private enum StreamKind: String, CaseIterable {
        case log, traffic, engine, connection
    }

    /// 启动阶段（打点/面包屑/失败编码共用）。code 为 NSError code，勿重排。
    private enum StartStage: String {
        case readConfig
        case prepareHome
        case coreStart
        case openSession
        case coreInit
        case subscribeStreams
        case configApply
        case startupPatch
        case networkSettings
        case tunnelFD
        case tunStart
        case running

        var title: String {
            switch self {
            case .readConfig: return "读取配置"
            case .prepareHome: return "准备核心目录"
            case .coreStart: return "启动核心"
            case .openSession: return "打开核心会话"
            case .coreInit: return "初始化核心"
            case .subscribeStreams: return "订阅核心日志"
            case .configApply: return "应用配置"
            case .startupPatch: return "应用启动设置"
            case .networkSettings: return "下发网络设置"
            case .tunnelFD: return "获取隧道文件描述符"
            case .tunStart: return "启动 TUN"
            case .running: return "运行中"
            }
        }

        var code: Int {
            switch self {
            case .readConfig: return 1
            case .prepareHome: return 2
            case .coreStart: return 3
            case .openSession: return 4
            case .coreInit: return 5
            case .subscribeStreams: return 6
            case .configApply: return 7
            case .startupPatch: return 8
            case .networkSettings: return 9
            case .tunnelFD: return 10
            case .tunStart: return 11
            case .running: return 12
            }
        }
    }

    private let logger = Logger(subsystem: "com.lalve.livecontainer.tunnel", category: "provider")
    private let core = ConcordCore.shared
    private let stateLock = NSLock()

    private var profileName = ""
    private var startedAt: Date?
    private var tunRunning = false
    /// 每次 start/stop 自增，旧一代的流回调/重订任务据此自我作废。
    private var generation: UInt64 = 0
    /// engine.state 订阅缓存的最新 EngineStatus（原始 JSON 对象）。
    private var engineStatus: [String: Any]?
    /// traffic.watch 缓存的最新 Traffic（只留 up/down/totalUp/totalDown）。
    private var latestTraffic: [String: Any]?
    /// 当前模式缓存（启动参数/YAML/mode 命令/config.general 同步）。
    private var currentMode: String?
    /// 当前设置缓存（settings 命令响应口径：ipv6/lan/logLevel/…）。
    private var currentSettings: [String: Any] = [:]
    /// 当前选节点缓存（启动 selectedProxies/select 命令/config.general 同步）。
    private var selectedProxies: [String: String] = [:]
    /// 启动期非致命问题（patch 失败、订阅失败等），status 里如实带出。
    private var startupWarnings: [String] = []
    /// connection.watch 维护的连接表：id 字符串键 → 连接对象，order 为插入序。
    private var connectionsByID: [String: [String: Any]] = [:]
    private var connectionOrder: [String] = []
    private var connectionTotals: [String: Any] = [:]
    /// 已订阅流的请求 id（取消/去重用），键为 StreamKind.rawValue。
    private var streamRequestIDs: [String: UInt64] = [:]
    /// 正在订阅中的流（防 connections 命令与 resync 重订并发重复订阅）。
    private var streamSubscribing: Set<String> = []

    // MARK: 启动打点状态（cleanup/stop 不清 lastError/startupLines，
    // 失败后主 App 仍能经 status/logs 读到原因；下一代 beginGeneration 才清）
    private var currentStage: StartStage?
    private var stageStartedAt: Date?
    private var attemptID: String = ""
    private var lastError: String?
    private var lastErrorStage: String?
    private var startupLines: [String] = []
    /// 上一次启动的面包屑（beginGeneration 时从 startup-state.json 读入）。
    private var previousAttempt: [String: Any]?
    /// 实际生效配置的清洗报告与级别（1 一级 / 2 无 selection / 3 aggressive / 0 fallback）。
    private var appliedReport: ConfigReport?
    private var appliedLevel: Int?

    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var pathMonitor: NWPathMonitor?
    private var lastPathSignature: String?
    private var pathWasUnsatisfied = false
    private var pathNotifyWork: DispatchWorkItem?

    // MARK: 启动

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        Task {
            do {
                try await start(options: options)
                completionHandler(nil)
            } catch {
                // 失败编码进 NSError：主 App 从系统错误即可看到 attempt/stage/原因，
                // 不依赖扩展日志是否可达。cleanup 不清 lastError/startupLines。
                let failure = recordFailure(error)
                cleanupAfterFailedStart()
                completionHandler(failure)
            }
        }
    }

    private func start(options: [String: NSObject]?) async throws {
        // 0. 入口先取 attemptID（providerConfiguration 下发，options 兜底），
        //    再开始新一代：作废旧流回调，取消旧订阅，清空上一轮缓存
        //    （扩展进程被系统复用时核心与会话都还在，不能假设冷启动）。
        //    beginGeneration 先把旧面包屑读进 previousAttempt 再清状态。
        let providerConfig = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        func configValue(_ key: String) -> Any? {
            providerConfig?[key] ?? options?[key]
        }
        let incomingAttemptID = (configValue("attemptID") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        let gen = beginGeneration(attemptID: incomingAttemptID)

        // 1. 读配置：providerConfiguration 为主，startTunnel options 兜底（同键名）。
        let yaml = (configValue("configYAML") ?? configValue("yaml")) as? String
        let providerKeys = (providerConfig?.keys.sorted() ?? []).joined(separator: ",")
        mark(.readConfig, "attempt=\(incomingAttemptID) yaml=\(yaml?.utf8.count ?? 0) 字节"
            + " providerConfig 键=[\(providerKeys)]")
        let name = (configValue("name") as? String) ?? "FlClash"
        guard let yaml, !yaml.isEmpty else {
            throw TunnelError.missingConfig
        }
        let startupMode = (configValue("mode") as? String)?.lowercased()
        if let startupMode, !Self.validModes.contains(startupMode) {
            throw TunnelError.invalidMode(startupMode)
        }
        let startupSelection = Self.stringDictionary(
            configValue("selectedProxies") ?? configValue("selections") ?? configValue("selected")
        )
        let startupSettings = Self.jsonDictionary(configValue("settings")) ?? [:]

        // 一级清洗：删冲突段/端口归零/重名去重/PROCESS 规则等，节点不按类型过滤。
        let sanitized = ConfigSanitizer.process(yaml)
        stateLock.lock()
        profileName = name
        currentMode = startupMode ?? Self.modeFromYAML(yaml)
        selectedProxies = startupSelection
        appliedReport = sanitized.report
        stateLock.unlock()
        appendStartupLine("配置清洗（一级）：\(sanitized.report.summary)")
        appendStartupLine(sanitized.report.diagnosticText)
        if sanitized.report.skippedCount > 0 {
            addWarning("配置中有 \(sanitized.report.skippedCount) 个节点不可用"
                + "（重名 \(sanitized.report.duplicateProxyCount)，"
                + "未知类型 \(sanitized.report.unsupportedTypes.values.reduce(0, +))），"
                + "其余 \(sanitized.report.usableProxyCount) 个照常使用")
        }

        // 2. 写扩展沙盒 home：核心 core.init 要 home 目录，config.apply 以
        //    whole 源读 profile 文件。geo/规则集/provider 缓存也都落在这里。
        mark(.prepareHome)
        let home = try prepareHome()
        let profileFile = home.appendingPathComponent("profile.yaml")
        try sanitized.yaml.write(to: profileFile, atomically: true, encoding: .utf8)
        core.appendLog("配置「\(name)」清洗后已写入 \(profileFile.path)"
            + "（\(sanitized.yaml.utf8.count) 字节，原文 \(yaml.utf8.count) 字节）")

        // 3. 启动核心 + 会话握手。options 显式写文档默认（2 worker、
        //    44MiB 看门狗、6MiB 余量；扩展约 50MB 杀线，不要往上贴）。
        //    concord_start 进程内只真正启动一次，复用时靠 init/apply 刷新。
        mark(.coreStart)
        try core.startCore(options: ConcordIosOptions(
            workerThreads: 2,
            memoryLimit: 44 * 1024 * 1024,
            memorySafetyMargin: 6 * 1024 * 1024
        ))
        mark(.openSession)
        let hello = try await core.openSession(clientName: "FlClash iOS Tunnel", clientVersion: "0.2.0")
        if let engine = hello["engine"] as? [String: Any] {
            cacheEngineStatus(engine)
        }
        core.appendLog("core.hello 完成：\(hello["server"] ?? [:])")

        // 4. 初始化 home。apply 前只订 log/engine 两条流（apply 期日志不丢、
        //    状态可见）；traffic/connection 等 tun 起后再订，避免 apply 失败/
        //    降级期间无谓占用核心与扩展内存。订阅失败不拦启动。
        mark(.coreInit)
        _ = try await core.call(method: "core.init", params: ["home": home.path], timeout: 30)
        await logCoreCapabilitiesAndValidate(profileFile: profileFile)
        mark(.subscribeStreams)
        await subscribeStream(.log, generation: gen)
        await subscribeStream(.engine, generation: gen)

        // 5. 应用配置（三级降级 + fallback 保活，永不因 apply 失败停隧道）：
        //    ①一级清洗 + selection ②无 selection ③aggressive 清洗
        //    仍失败 → fallback 空配置，错误全文进 lastError/warnings，
        //    继续下发网络设置与 tun.start，status 如实带出。
        mark(.configApply)
        await applyConfigWithFallback(
            home: home, profileFile: profileFile,
            originalYAML: yaml, levelOne: sanitized, selection: startupSelection
        )

        // 6. 启动期 mode/settings 热应用，逐项应用：未知键（如
        //    unifiedDelay/tcpConcurrent 核心不支持时）跳过记 warning，
        //    不整批失败。先读 config.general 探明核心实际字段再拼 patch。
        mark(.startupPatch)
        let general = await fetchGeneral()
        var patchItems: [(key: String, patch: [String: Any])] = []
        if let startupMode {
            patchItems.append((key: "mode", patch: ["mode": startupMode]))
        }
        if !startupSettings.isEmpty {
            let built = Self.buildSettingsPatchItems(startupSettings, general: general)
            patchItems.append(contentsOf: built.items)
            for skipped in built.skipped {
                addWarning("启动 settings 跳过：\(skipped)")
            }
        }
        for item in patchItems {
            do {
                _ = try await core.call(method: "config.patch", params: item.patch, timeout: 15)
                core.appendLog("启动设置已应用：\(item.key)")
            } catch {
                addWarning("启动设置 \(item.key) 应用失败：\(error.localizedDescription)")
            }
        }
        if !patchItems.isEmpty {
            _ = await fetchGeneral()
        }

        // 7. 下发系统网络设置（默认路由 + DNS 全匹配 + MTU，IPv4/IPv6 双栈）。
        mark(.networkSettings)
        try await setTunnelNetworkSettings(makeNetworkSettings())
        core.appendLog("setTunnelNetworkSettings 完成")

        // 8. 拿 utun fd：packetFlow 的 socket.fileDescriptor 是业界通行做法
        //    （WireGuard/sing-box 同款 KVC）。fd 所有权归 packetFlow，必须 dup
        //    一份再交核心——concord_adopt_fd 接管并负责关闭交过去的那份。
        mark(.tunnelFD)
        let rawFD = try await acquireTunnelFD()
        let dupFD = dup(rawFD)
        guard dupFD >= 0 else {
            throw TunnelError.duplicateFDFailed(errno: errno)
        }
        let handle = core.adoptFD(dupFD)
        guard handle != 0 else {
            // 核心未启动时 fd 已被核心关闭，无需再 close。
            throw TunnelError.adoptFDFailed
        }

        // 9. 核心接管 TUN。tun.start 成功即引擎进入 running（核心内部连带
        //    reconcile listeners），无需再 engine.start。mtu/address/dns
        //    必须与 NE 设置完全一致（核心不传 mtu 默认 9000，会对不上）。
        mark(.tunStart)
        _ = try await core.call(
            method: "tun.start",
            params: [
                "source": ["kind": "inherited", "handle": NSNumber(value: handle)],
                "mtu": TunnelNet.mtu,
                "address": [TunnelNet.ipv4CIDR, TunnelNet.ipv6CIDR],
                "dns": [TunnelNet.ipv4DNS, TunnelNet.ipv6DNS],
            ],
            timeout: 30
        )

        stateLock.lock()
        tunRunning = true
        startedAt = Date()
        let level = appliedLevel
        let failure = lastError
        stateLock.unlock()
        mark(.running, "配置级别 \(level.map { String($0) } ?? "?")"
            + (failure == nil ? "" : "（带错误保活，见 lastError）"))
        // tun 起后再订 traffic/connection（log/engine 已订，重复订自动跳过）。
        await subscribeAllStreams(generation: gen)
        startMemoryPressureMonitor()
        startPathMonitor()
        core.appendLog("隧道已启动（配置「\(name)」，模式 \(currentModeSnapshot() ?? "rule")，MTU \(TunnelNet.mtu)，双栈默认路由）")
    }

    /// core.init 后记录核心能力与配置校验结果（非致命，失败只记 warning）。
    /// capabilities 能确认核心实际支持的代理类型（anytls 等），validate 的
    /// issues 能在 apply 前就定位坏配置，两者都进启动日志供真机排查。
    private func logCoreCapabilitiesAndValidate(profileFile: URL) async {
        do {
            let data = try await core.call(method: "core.capabilities", params: [:], timeout: 10)
            let text = String(data: data, encoding: .utf8) ?? "{}"
            appendStartupLine("core.capabilities：\(String(text.prefix(800)))")
        } catch {
            addWarning("core.capabilities 读取失败（非致命）：\(error.localizedDescription)")
        }
        do {
            let data = try await core.call(
                method: "config.validate",
                params: ["profile": ["path": profileFile.path]],
                timeout: 30
            )
            let text = String(data: data, encoding: .utf8) ?? "{}"
            appendStartupLine("config.validate：\(String(text.prefix(800)))")
        } catch {
            addWarning("config.validate 失败（非致命，apply 时再判）：\(error.localizedDescription)")
        }
    }

    /// config.apply 三级降级 + fallback 保活。永不抛错：
    /// 任一级成功即返回；全失败则 fallback 空配置并把错误全文存
    /// lastError/startupWarnings，调用方继续建隧道。
    /// 超时特殊处理：超时已发 $/cancel，但 serial 队列可能仍被占，
    /// 不再排队后续 whole apply，直接走 fallback，避免队列堵死。
    private func applyConfigWithFallback(
        home: URL, profileFile: URL,
        originalYAML: String, levelOne: SanitizedConfig,
        selection: [String: String]
    ) async {
        var applyErrors: [String] = []

        func attempt(path: String, withSelection: [String: String]) async throws {
            var whole: [String: Any] = ["path": path]
            if !withSelection.isEmpty {
                whole["selection"] = withSelection
            }
            let applied = try await core.call(
                method: "config.apply",
                params: ["source": ["whole": whole]],
                timeout: 60
            )
            let text = String(data: applied, encoding: .utf8) ?? "{}"
            core.appendLog("config.apply 完成：\(String(text.prefix(500)))")
            if let object = Self.jsonDictionary(from: applied),
               let warnings = object["warnings"] as? [Any] {
                for warning in warnings.prefix(CacheLimit.warnings) {
                    addWarning("config.apply warning：\(warning)")
                }
            }
        }

        func noteFailure(level: Int, error: Error) {
            // 中间级失败只进启动日志/warnings，不写 lastError：
            // lastError 专表 fallback 空配置保活，主 App 据此判定
            // 「已连接但配置被拒绝」，降级成功时不能误报。
            let text = "第 \(level) 级 config.apply 失败：\(error.localizedDescription)"
            applyErrors.append(text)
            appendStartupLine(text)
        }

        func restoreSelection(_ wanted: [String: String]) async {
            for (group, proxy) in wanted.sorted(by: { $0.key < $1.key }) {
                do {
                    _ = try await core.call(
                        method: "proxy.select",
                        params: ["group": group, "proxy": proxy],
                        timeout: 10
                    )
                } catch {
                    addWarning("恢复选节点 \(group)→\(proxy) 失败：\(error.localizedDescription)")
                }
            }
        }

        // ① 一级清洗 + selection
        do {
            try await attempt(path: profileFile.path, withSelection: selection)
            stateLock.lock()
            appliedLevel = 1
            appliedReport = levelOne.report
            stateLock.unlock()
            return
        } catch {
            noteFailure(level: 1, error: error)
            if let concordError = error as? ConcordError, concordError.isTimeout {
                await applyFallback(applyErrors: applyErrors)
                return
            }
        }

        // ② 无 selection（selection 指向已不存在的组/节点是常见整份拒绝原因）
        if !selection.isEmpty {
            do {
                try await attempt(path: profileFile.path, withSelection: [:])
                stateLock.lock()
                appliedLevel = 2
                appliedReport = levelOne.report
                stateLock.unlock()
                addWarning("带选节点的配置应用失败，已无选节点应用并逐组恢复选择")
                await restoreSelection(selection)
                return
            } catch {
                noteFailure(level: 2, error: error)
                if let concordError = error as? ConcordError, concordError.isTimeout {
                    await applyFallback(applyErrors: applyErrors)
                    return
                }
            }
        }

        // ③ aggressive 清洗（删 providers/RULE-SET/未知类型节点/use 组）
        let aggressive = ConfigSanitizer.process(originalYAML, aggressive: true)
        appendStartupLine("配置清洗（aggressive）：\(aggressive.report.summary)")
        appendStartupLine(aggressive.report.diagnosticText)
        let aggressiveFile = home.appendingPathComponent("profile-aggressive.yaml")
        do {
            try aggressive.yaml.write(to: aggressiveFile, atomically: true, encoding: .utf8)
            try await attempt(path: aggressiveFile.path, withSelection: [:])
            stateLock.lock()
            appliedLevel = 3
            appliedReport = aggressive.report
            stateLock.unlock()
            addWarning("配置已降级应用（aggressive 清洗：删 providers/未知节点等），"
                + "部分节点或规则可能缺失，原因见启动日志")
            // 只恢复仍可用的选择，避免逐组 select 刷屏失败。
            let usableSelection = selection.filter { entry in
                aggressive.usableNames.contains(entry.value)
                    || entry.value == "DIRECT" || entry.value == "REJECT"
            }
            await restoreSelection(usableSelection)
            return
        } catch {
            noteFailure(level: 3, error: error)
        }

        // 仍失败：fallback 空配置保活。
        await applyFallback(applyErrors: applyErrors)
    }

    /// fallback 空配置保活：隧道照常建立，错误全文留 lastError/warnings。
    /// fallback 本身失败/超时也不抛错——继续 tun.start 由其成败定生死，
    /// 避免 serial 队列里再叠一层等待。
    private func applyFallback(applyErrors: [String]) async {
        let reason = String(applyErrors.joined(separator: "；").prefix(500))
        do {
            let applied = try await core.call(
                method: "config.apply",
                params: ["source": ["fallback": ["reason": reason]]],
                timeout: 20
            )
            let text = String(data: applied, encoding: .utf8) ?? "{}"
            core.appendLog("config.apply fallback 空配置完成：\(String(text.prefix(500)))")
        } catch {
            appendStartupLine("config.apply fallback 也失败（继续建隧道）：\(error.localizedDescription)")
        }
        stateLock.lock()
        appliedLevel = 0
        lastError = applyErrors.joined(separator: "\n")
        lastErrorStage = StartStage.configApply.rawValue
        stateLock.unlock()
        addWarning("订阅配置未能应用，隧道已以空配置保活（代理未生效）："
            + applyErrors.joined(separator: "；"))
        persistBreadcrumb(failed: false)
    }

    private func makeNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelNet.ipv4Address)

        let ipv4 = NEIPv4Settings(addresses: [TunnelNet.ipv4Address], subnetMasks: [TunnelNet.ipv4Mask])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // 不设 excludedRoutes：局域网流量也进隧道，由规则 DIRECT 放行，
        // 避免私网段排除与隧道 /30、fake-ip 段的路由优先级纠缠（见 README）。
        settings.ipv4Settings = ipv4

        // IPv6 能开则开：核心栈支持 inet6 地址，配置 ipv6 关闭时核心不回 AAAA，
        // 但系统侧仍需 v6 默认路由，否则 v6 流量绕过隧道泄漏。
        let ipv6 = NEIPv6Settings(
            addresses: [TunnelNet.ipv6Address],
            networkPrefixLengths: [NSNumber(value: TunnelNet.ipv6PrefixLength)]
        )
        ipv6.includedRoutes = [NEIPv6Route.default()]
        settings.ipv6Settings = ipv6

        let dns = NEDNSSettings(servers: [TunnelNet.ipv4DNS, TunnelNet.ipv6DNS])
        dns.matchDomains = [""] // 全域名走隧道 DNS，核心 dns_hijack 接管
        settings.dnsSettings = dns

        settings.mtu = NSNumber(value: TunnelNet.mtu)
        return settings
    }

    /// 拿 utun fd：KVC 优先，失败全量扫描打开的 fd 找 utun 接口。
    /// 真机二测（iOS 26）KVC socket.fileDescriptor 返回不可用，故扫描兜底：
    /// getsockopt(SYSPROTO_CONTROL, UTUN_OPT_IFNAME) 命中 utun* 即隧道 fd
    /// （sing-box/WireGuard 同款）。settings 刚生效 fd 可能未就绪，重试 10 次。
    private func acquireTunnelFD() async throws -> Int32 {
        var diagnostics: [String] = []
        for attempt in 1...10 {
            if let value = packetFlow.value(forKeyPath: "socket.fileDescriptor") as? NSNumber,
               value.int32Value >= 0 {
                core.appendLog("utun fd 经 KVC 取得：\(value.int32Value)（第 \(attempt) 次）")
                return value.int32Value
            }
            let scan = Self.scanUTunFDs()
            if let hit = scan.hits.first {
                core.appendLog("utun fd 经扫描取得：fd=\(hit.fd) 接口=\(hit.name)"
                    + "（第 \(attempt) 次，打开 fd 共 \(scan.openCount) 个，utun 候选 \(scan.hits.count) 个）")
                return hit.fd
            }
            diagnostics = ["KVC 不可用",
                           "扫描打开 fd \(scan.openCount) 个、utun 候选 0 个"]
            if attempt < 10 {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        throw TunnelError.tunnelFDUnavailable(detail: diagnostics.joined(separator: "；")
            + "；重试 10 次仍无 utun fd")
    }

    private static func scanUTunFDs() -> (openCount: Int, hits: [(fd: Int32, name: String)]) {
        // Darwin 常量：SYSPROTO_CONTROL=2，UTUN_OPT_IFNAME=2。
        var openCount = 0
        var hits: [(fd: Int32, name: String)] = []
        for fd in Int32(0)...Int32(1023) {
            if fcntl(fd, F_GETFD) == -1 { continue }
            openCount += 1
            var buffer = [CChar](repeating: 0, count: 64)
            var length = socklen_t(buffer.count)
            let rc = getsockopt(fd, 2, 2, &buffer, &length)
            guard rc == 0, length > 1 else { continue }
            let name = String(cString: buffer)
            if name.hasPrefix("utun") {
                hits.append((fd: fd, name: name))
            }
        }
        return (openCount, hits)
    }

    private func prepareHome() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let home = base.appendingPathComponent("concord-home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // geo 种子：CI 把 Country.mmdb / GeoSite.dat 平铺进 appex 根，
        // 首启拷进 home（核心从 home 根读），已存在且非空不覆盖（保留核心
        // 自更新的）；0 字节残留（上次拷贝被杀）必须重拷，否则核心读到空文件。
        // 拷贝走临时文件 + move，失败记 warning 不静默（geo 缺失会让
        // GEOIP/GEOSITE 规则整片失效，必须可见）。
        for seed in ["Country.mmdb", "GeoSite.dat", "ASN.mmdb", "geoip.metadb"] {
            let dest = home.appendingPathComponent(seed)
            if let size = (try? FileManager.default.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber,
               size.int64Value > 0 {
                continue
            }
            let name = (seed as NSString).deletingPathExtension
            let ext = (seed as NSString).pathExtension
            guard let src = Bundle.main.url(forResource: name, withExtension: ext) else {
                if FileManager.default.fileExists(atPath: dest.path) {
                    addWarning("geo 种子 \(seed) 为 0 字节且包内无种子可重拷，相关规则可能失效")
                }
                continue
            }
            let temp = home.appendingPathComponent(seed + ".tmp-" + UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: src, to: temp)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.moveItem(at: temp, to: dest)
                core.appendLog("geo 种子 \(seed) 已拷入 home")
            } catch {
                try? FileManager.default.removeItem(at: temp)
                addWarning("geo 种子 \(seed) 拷贝失败：\(error.localizedDescription)")
            }
        }
        return home
    }

    // MARK: 代际与缓存清理

    /// 开始新一代启动：先读旧面包屑存 previousAttempt，再取消旧订阅、
    /// 清缓存（含上一代 lastError/startupLines），返回代际号。
    private func beginGeneration(attemptID newAttemptID: String) -> UInt64 {
        let previous = Self.readBreadcrumb()
        stateLock.lock()
        generation += 1
        let gen = generation
        let oldStreams = Array(streamRequestIDs.values)
        streamRequestIDs.removeAll()
        streamSubscribing.removeAll()
        tunRunning = false
        startedAt = nil
        engineStatus = nil
        latestTraffic = nil
        currentMode = nil
        currentSettings = [:]
        selectedProxies = [:]
        startupWarnings = []
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = [:]
        lastPathSignature = nil
        pathWasUnsatisfied = false
        previousAttempt = previous
        attemptID = newAttemptID
        currentStage = nil
        stageStartedAt = nil
        lastError = nil
        lastErrorStage = nil
        startupLines = []
        appliedReport = nil
        appliedLevel = nil
        stateLock.unlock()
        for requestID in oldStreams {
            core.cancelStream(requestID: requestID)
        }
        if let previous = previous {
            core.appendLog("上一次启动面包屑：attempt=\(previous["attemptID"] ?? "?")"
                + " stage=\(previous["stage"] ?? "?") failed=\(previous["failed"] ?? "?")"
                + " lastError=\(previous["lastError"] ?? "无")")
        }
        return gen
    }

    // MARK: 启动打点与面包屑

    /// 记录进入某启动阶段：startupLines（上限 100）+ 核心日志 + 落盘面包屑。
    private func mark(_ stage: StartStage, _ note: String? = nil) {
        var line = "[\(stage.rawValue)] \(stage.title)"
        if let note = note, !note.isEmpty {
            line += "：\(note)"
        }
        stateLock.lock()
        currentStage = stage
        stageStartedAt = Date()
        startupLines.append(line)
        if startupLines.count > 100 {
            startupLines.removeFirst(startupLines.count - 100)
        }
        stateLock.unlock()
        core.appendLog(line)
        persistBreadcrumb(failed: false)
    }

    /// 往 startupLines 追加一行（不改变当前阶段），同步进核心日志。
    private func appendStartupLine(_ text: String) {
        stateLock.lock()
        startupLines.append(text)
        if startupLines.count > 100 {
            startupLines.removeFirst(startupLines.count - 100)
        }
        stateLock.unlock()
        core.appendLog(text)
    }

    private func startupLinesSnapshot() -> [String] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return startupLines
    }

    /// 面包屑文件：扩展 ApplicationSupport/startup-state.json。
    /// 扩展被系统杀掉/重启后，下一代 beginGeneration 读它还原上次卡点；
    /// 主 App 无 App Group 读不到此文件，靠 status.previousAttempt 转达。
    private static func breadcrumbURL() -> URL? {
        guard let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("startup-state.json")
    }

    private static func readBreadcrumb() -> [String: Any]? {
        guard let url = breadcrumbURL(),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private func persistBreadcrumb(failed: Bool) {
        guard let url = Self.breadcrumbURL() else { return }
        stateLock.lock()
        var object: [String: Any] = [
            "attemptID": attemptID,
            "stage": currentStage?.rawValue ?? "",
            "stageTitle": currentStage?.title ?? "",
            "failed": failed,
            "lines": startupLines,
            "updatedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let lastError = lastError {
            object["lastError"] = lastError
        }
        if let lastErrorStage = lastErrorStage {
            object["lastErrorStage"] = lastErrorStage
        }
        if let appliedLevel = appliedLevel {
            object["appliedLevel"] = appliedLevel
        }
        stateLock.unlock()
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys]) else {
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic])
    }

    /// startTunnel 失败编码：domain com.lalve.livecontainer.tunnel.start、
    /// code=stage.code、描述 [attempt:<id> stage:<raw>] 标题失败：原因。
    /// 同时把 lastError/lastErrorStage/startupLines 落盘面包屑（failed=true）。
    private func recordFailure(_ error: Error) -> NSError {
        stateLock.lock()
        let stage = currentStage ?? .readConfig
        let attempt = attemptID.isEmpty ? "unknown" : attemptID
        lastError = error.localizedDescription
        lastErrorStage = stage.rawValue
        let line = "[\(stage.rawValue)] \(stage.title)失败：\(error.localizedDescription)"
        startupLines.append(line)
        if startupLines.count > 100 {
            startupLines.removeFirst(startupLines.count - 100)
        }
        stateLock.unlock()
        core.appendLog("隧道启动失败：\(line)")
        persistBreadcrumb(failed: true)
        return NSError(
            domain: "com.lalve.livecontainer.tunnel.start",
            code: stage.code,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "[attempt:\(attempt) stage:\(stage.rawValue)] "
                    + "\(stage.title)失败：\(error.localizedDescription)"
            ]
        )
    }

    private func isCurrentGeneration(_ gen: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return gen == generation
    }

    private func cleanupAfterFailedStart() {
        // 不清 lastError/startupLines/currentStage：失败原因须留给 status/logs。
        stopMonitors()
        stateLock.lock()
        generation += 1 // 作废流回调与待重订任务，失败后不再自动重订
        tunRunning = false
        startedAt = nil
        let streams = Array(streamRequestIDs.values)
        streamRequestIDs.removeAll()
        streamSubscribing.removeAll()
        stateLock.unlock()
        for requestID in streams {
            core.cancelStream(requestID: requestID)
        }
    }

    private func addWarning(_ text: String) {
        core.appendLog(text)
        stateLock.lock()
        startupWarnings.append(text)
        if startupWarnings.count > CacheLimit.warnings {
            startupWarnings.removeFirst(startupWarnings.count - CacheLimit.warnings)
        }
        startupLines.append("警告：\(text)")
        if startupLines.count > 100 {
            startupLines.removeFirst(startupLines.count - 100)
        }
        stateLock.unlock()
    }

    private func currentModeSnapshot() -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentMode
    }

    // MARK: 流订阅（log/traffic/engine/connection，带 resync 重订）

    private func subscribeAllStreams(generation gen: UInt64) async {
        for kind in StreamKind.allCases {
            await subscribeStream(kind, generation: gen)
        }
    }

    private func subscribeStream(_ kind: StreamKind, generation gen: UInt64) async {
        stateLock.lock()
        let already = streamRequestIDs[kind.rawValue] != nil
            || streamSubscribing.contains(kind.rawValue)
        if !already { streamSubscribing.insert(kind.rawValue) }
        stateLock.unlock()
        guard !already, isCurrentGeneration(gen) else {
            if !already {
                stateLock.lock()
                streamSubscribing.remove(kind.rawValue)
                stateLock.unlock()
            }
            return
        }
        defer {
            self.stateLock.lock()
            self.streamSubscribing.remove(kind.rawValue)
            self.stateLock.unlock()
        }

        let method: String
        let params: [String: Any]
        switch kind {
        case .log:
            method = "log.watch"
            // 攒批 250ms + 小批上限，少唤醒、省内存；credit 滑动窗口 8 批。
            params = ["level": "info", "credit": 8, "maxBatchMs": 250, "maxBatchBytes": 16384]
        case .traffic:
            method = "traffic.watch"
            params = ["intervalMs": 1000, "credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 4096]
        case .engine:
            method = "engine.state"
            params = ["credit": 8, "maxBatchMs": 250, "maxBatchBytes": 8192]
        case .connection:
            method = "connection.watch"
            params = ["credit": 8, "maxBatchMs": 250, "maxBatchBytes": 32768]
        }

        do {
            let stream = try await core.callStream(
                method: method,
                params: params,
                timeout: 10,
                onResync: { [weak self] in
                    self?.handleStreamResync(kind, generation: gen)
                }
            ) { [weak self] events in
                self?.handleStreamEvents(kind, generation: gen, events: events)
            }
            guard isCurrentGeneration(gen) else {
                core.cancelStream(requestID: stream.requestID)
                return
            }
            stateLock.lock()
            streamRequestIDs[kind.rawValue] = stream.requestID
            stateLock.unlock()
            if let snapshot = stream.snapshot {
                handleStreamSnapshot(kind, generation: gen, snapshot: snapshot)
            }
        } catch {
            // 订阅失败不拦隧道；connection 流会在 connections 命令时再补订。
            core.appendLog("\(method) 订阅失败：\(error.localizedDescription)")
        }
    }

    private func handleStreamResync(_ kind: StreamKind, generation gen: UInt64) {
        stateLock.lock()
        streamRequestIDs.removeValue(forKey: kind.rawValue)
        if kind == .connection {
            connectionsByID = [:]
            connectionOrder = []
            connectionTotals = [:]
        }
        stateLock.unlock()
        // 延迟 1 秒重订拿新快照；代际已变（stop/重启）则放弃。
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, self.isCurrentGeneration(gen) else { return }
            await self.subscribeStream(kind, generation: gen)
        }
    }

    private func handleStreamSnapshot(_ kind: StreamKind, generation gen: UInt64, snapshot: Data) {
        guard isCurrentGeneration(gen) else { return }
        switch kind {
        case .traffic:
            if let object = Self.jsonDictionary(from: snapshot) { cacheTraffic(object) }
        case .engine:
            if let object = Self.jsonDictionary(from: snapshot) { cacheEngineStatus(object) }
        case .connection:
            applyConnectionSnapshot(snapshot)
        case .log:
            break
        }
    }

    private func handleStreamEvents(_ kind: StreamKind, generation gen: UInt64, events: [Data]) {
        guard isCurrentGeneration(gen) else { return }
        switch kind {
        case .log:
            for event in events {
                guard let object = Self.jsonDictionary(from: event),
                      let text = object["text"] as? String else { continue }
                let level = object["level"] as? String ?? "info"
                core.appendLog("[\(level)] \(text)")
            }
        case .traffic:
            if let last = events.last, let object = Self.jsonDictionary(from: last) {
                cacheTraffic(object)
            }
        case .engine:
            if let last = events.last, let object = Self.jsonDictionary(from: last) {
                cacheEngineStatus(object)
            }
        case .connection:
            for event in events {
                applyConnectionEvent(event)
            }
        }
    }

    // MARK: 连接表缓存（connection.watch 快照 + 增量，形状容错）

    /// 快照可能是 {connections:[…], uploadTotal, downloadTotal}、纯数组，
    /// 或 {connections:{id:对象}}；三种都收，认不出的不猜。
    private func applyConnectionSnapshot(_ data: Data) {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return }
        var list: [[String: Any]] = []
        var totals: [String: Any] = [:]
        if let array = raw as? [Any] {
            list = array.compactMap { $0 as? [String: Any] }
        } else if let object = raw as? [String: Any] {
            if let array = object["connections"] as? [Any] {
                list = array.compactMap { $0 as? [String: Any] }
            } else if let dict = object["connections"] as? [String: Any] {
                list = dict.values.compactMap { $0 as? [String: Any] }
            }
            for key in ["uploadTotal", "downloadTotal", "totalUp", "totalDown"] {
                if let value = object[key] as? NSNumber { totals[key] = value }
            }
        }
        stateLock.lock()
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = totals
        stateLock.unlock()
        for connection in list {
            upsertConnection(connection)
        }
    }

    /// 增量事件形状容错：{type|kind|event:"opened|closed|counters|ended|…",
    /// connection:{…}|id|ids:[…], upload/download…}，或事件本身就是连接对象。
    private func applyConnectionEvent(_ data: Data) {
        guard let event = Self.jsonDictionary(from: data) else { return }
        let type = ((event["type"] as? String) ?? (event["kind"] as? String)
            ?? (event["event"] as? String) ?? "").lowercased()
        let nested = (event["connection"] as? [String: Any]) ?? (event["conn"] as? [String: Any])

        if type.contains("close") || type.contains("end") || type.contains("remove") {
            var ids: [String] = []
            if let rawIDs = event["ids"] as? [Any] {
                ids = rawIDs.compactMap { Self.idString($0) }
            }
            if let id = Self.idString(event["id"] ?? event["connectionId"]) { ids.append(id) }
            if let nested, let id = Self.connectionID(nested) { ids.append(id) }
            for id in ids { removeConnection(id: id) }
            return
        }
        if let nested {
            upsertConnection(nested)
            return
        }
        if type.contains("counter") || type.contains("traffic") || type.contains("update") {
            guard let id = Self.idString(event["id"] ?? event["connectionId"]) else { return }
            stateLock.lock()
            if var existing = connectionsByID[id] {
                for key in ["upload", "download", "up", "down", "uploadTotal", "downloadTotal"] {
                    if let value = event[key] as? NSNumber { existing[key] = value }
                }
                connectionsByID[id] = existing
            }
            stateLock.unlock()
            return
        }
        // 无 type 但带 id 的对象按连接本身处理（opened 的另一种形状）。
        if Self.connectionID(event) != nil {
            upsertConnection(event)
        }
    }

    private func upsertConnection(_ connection: [String: Any]) {
        guard let id = Self.connectionID(connection) else { return }
        stateLock.lock()
        if connectionsByID[id] == nil {
            connectionOrder.append(id)
        }
        connectionsByID[id] = connection
        // 上限 512：超了淘汰最旧的（连接表只是 UI 缓存，核心才是真相）。
        while connectionOrder.count > CacheLimit.connections {
            let oldest = connectionOrder.removeFirst()
            connectionsByID.removeValue(forKey: oldest)
        }
        stateLock.unlock()
    }

    private func removeConnection(id: String) {
        stateLock.lock()
        connectionsByID.removeValue(forKey: id)
        connectionOrder.removeAll { $0 == id }
        stateLock.unlock()
    }

    private func trimConnections(keep: Int) {
        stateLock.lock()
        while connectionOrder.count > keep {
            let oldest = connectionOrder.removeFirst()
            connectionsByID.removeValue(forKey: oldest)
        }
        stateLock.unlock()
    }

    // MARK: 停止与生命周期

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        core.appendLog("stopTunnel（reason rawValue=\(reason.rawValue)）")
        stopMonitors()
        stateLock.lock()
        generation += 1 // 作废一切流回调与待重订任务
        tunRunning = false
        startedAt = nil
        let streams = Array(streamRequestIDs.values)
        streamRequestIDs.removeAll()
        streamSubscribing.removeAll()
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = [:]
        latestTraffic = nil
        stateLock.unlock()
        // 不清 lastError/startupLines；面包屑记为非失败停机，下一代可分辨。
        persistBreadcrumb(failed: false)
        for requestID in streams {
            core.cancelStream(requestID: requestID)
        }
        Task {
            // 尽力而为、短超时：系统给 stop 的时间有限，卡住会被强杀。
            // tun.stop 清 adopted fd 并关 TUN；engine.stop 再停 listeners。
            // 核心进程无停止 API，靠系统回收扩展进程。
            _ = try? await core.call(method: "tun.stop", params: [:], timeout: 2)
            _ = try? await core.call(method: "engine.stop", params: [:], timeout: 2)
            core.closeSession()
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        // 睡前主动释放可回收内存并瘦身日志，降低被系统回收的概率；不等结果。
        core.trimLogs(keep: 200)
        Task { _ = try? await core.call(method: "core.releaseMemory", params: [:], timeout: 2) }
        completionHandler()
    }

    override func wake() {
        core.appendLog("wake")
        stateLock.lock()
        let running = tunRunning
        stateLock.unlock()
        guard running else { return }
        // 醒来后解析器连接多半已失效，重置一次；接口变化另有 NWPathMonitor。
        Task {
            _ = try? await core.call(method: "network.reset", params: [:], timeout: 3)
        }
    }

    // MARK: 内存压力与网络变化

    private func startMemoryPressureMonitor() {
        stopMemoryPressureMonitor()
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            guard let self, let event = self.memoryPressureSource?.data else { return }
            // 三档与 concord_memory_pressure 口径对齐：0 无、2 warning、3 critical。
            // 核心对 warning/critical 会收缩缓冲池并保持压力 60 秒自动降级，
            // 宿主不用自己发恢复信号。
            let level: Int32 = event.contains(.critical) ? 3 : (event.contains(.warning) ? 2 : 0)
            self.core.setMemoryPressure(level: level)
            if level == 2 {
                self.core.trimLogs(keep: 200)
                self.core.appendLog("内存压力 warning，已通知核心收缩并瘦身日志")
            } else if level == 3 {
                self.core.trimLogs(keep: 50)
                self.trimConnections(keep: 128)
                self.core.appendLog("内存压力 critical，已通知核心收缩并瘦身缓存")
                Task {
                    _ = try? await self.core.call(
                        method: "core.releaseMemory", params: [:], timeout: 2
                    )
                }
            }
        }
        memoryPressureSource = source
        source.resume()
    }

    private func stopMemoryPressureMonitor() {
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
    }

    private func startPathMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handlePathUpdate(path)
        }
        pathMonitor = monitor
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    private func handlePathUpdate(_ path: Network.NWPath) {
        // 签名 = 接口集合（名+类型）+ 状态 + 双栈/计量属性，变化才通知核心。
        let interfaces = path.availableInterfaces
            .map { "\($0.name):\($0.type)" }
            .sorted()
            .joined(separator: ",")
        let signature = "\(interfaces)|\(path.status)|v4=\(path.supportsIPv4)"
            + "|v6=\(path.supportsIPv6)|exp=\(path.isExpensive)"
        stateLock.lock()
        let running = tunRunning
        let previous = lastPathSignature
        let wasUnsatisfied = pathWasUnsatisfied
        if path.status != Network.NWPath.Status.satisfied {
            // 断网期不通知核心关连接（可能是瞬时抖动），只记状态，
            // 恢复 satisfied 时再统一通知接口已变。
            pathWasUnsatisfied = true
            stateLock.unlock()
            return
        }
        pathWasUnsatisfied = false
        lastPathSignature = signature
        let changed = previous != nil && (previous != signature || wasUnsatisfied)
        stateLock.unlock()
        guard changed, running else { return }

        // 去抖 800ms：Wi-Fi/蜂窝切换时路径会连跳几次，合并成一次通知。
        pathNotifyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let stillRunning = self.tunRunning
            self.stateLock.unlock()
            guard stillRunning else { return }
            self.core.appendLog("物理网络变化（\(signature)），通知核心 network.update")
            Task {
                // NWPath 拿不到物理网络 DNS 服务器（系统只给隧道 DNS），
                // 故不传 dnsServers（传空数组会清掉核心解析器配置）；
                // interfaceChanged=true 让核心关旧连接、重置解析器连接。
                _ = try? await self.core.call(
                    method: "network.update",
                    params: ["interfaceChanged": true],
                    timeout: 5
                )
            }
        }
        pathNotifyWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func stopMonitors() {
        stopMemoryPressureMonitor()
        pathNotifyWork?.cancel()
        pathNotifyWork = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        stateLock.lock()
        lastPathSignature = nil
        pathWasUnsatisfied = false
        stateLock.unlock()
    }

    // MARK: 主 App 消息协议（契约，命令名定死）
    //
    // 请求 JSON（字段平铺）：
    //   {"cmd":"status"}                                  状态（含 mode/settings/selectedProxies/
    //                                                     stage/attemptID/lastError/previousAttempt/
    //                                                     startupLogTail/configReport/configLevel）
    //   {"cmd":"traffic"}                                 {up,down,totalUp,totalDown}
    //   {"cmd":"logs","limit":200}                        {logs:[String],startupLogs:[String]}
    //   {"cmd":"proxies"}                                 归一化 {groups:[{name,type,now,all:[{name,type}]}]}
    //                                                     （核心 {order,groups,nodes} 数组/字典双容错）
    //   {"cmd":"select","group":"…","name":"…"}           {changed,seq,group,name}（name 空串=清除）
    //   {"cmd":"mode"} / {"cmd":"mode","mode":"rule"}     {mode,seq?}（rule|global|direct 热切换）
    //   {"cmd":"connections"}                             {connections:[…],total,truncated,…}
    //   {"cmd":"closeConnection","id":"…"}                {closed:1,id}
    //   {"cmd":"closeAllConnections"}                     {closedAll:true}
    //   {"cmd":"delay","name":"…","url":"…","timeout":5000}
    //   {"cmd":"delay","group":"…","url":"…","timeout":5000}
    //                                                     {name?,value?,group?,results:[{name,value,error?}]}
    //                                                     value 毫秒，-1 超时，-2 失败（核心口径）
    //   {"cmd":"settings"}                                {settings:{…},seq?} 读当前
    //   {"cmd":"settings","ipv6":true,"lan":false,"sniff":true,"logLevel":"info",…}
    //                                                     逐项热应用；未知/失败项进 warnings 跳过，
    //                                                     回 {settings,confirmed,applied,warnings?}
    // 响应 JSON：字段平铺顶层 {"ok":true,…}，错误 {"ok":false,"error":"…"}。

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        Task {
            let response = await handleCommand(messageData)
            completionHandler?(response)
        }
    }

    private func handleCommand(_ messageData: Data) async -> Data {
        guard let request = Self.jsonDictionary(from: messageData),
              let cmd = request["cmd"] as? String else {
            return Self.response(ok: false, error: "请求不是含 cmd 的 JSON 对象")
        }
        do {
            switch cmd {
            case "status":
                return Self.response(ok: true, result: statusObject())
            case "traffic":
                stateLock.lock()
                let traffic = latestTraffic
                stateLock.unlock()
                return Self.response(ok: true, result: traffic ?? Self.zeroTraffic)
            case "logs":
                let limit = Self.intValue(request["limit"]) ?? 200
                return Self.response(ok: true, result: [
                    "logs": core.recentLogs(limit: limit),
                    "startupLogs": startupLinesSnapshot(),
                ])
            case "proxies":
                let data = try await core.call(method: "proxy.groups", params: [:], timeout: 10)
                return Self.response(ok: true, result: Self.normalizeProxyGroups(data))
            case "select":
                return Self.response(ok: true, result: try await selectProxy(request))
            case "mode":
                return Self.response(ok: true, result: try await handleMode(request))
            case "connections":
                return Self.response(ok: true, result: await connectionsObject())
            case "closeConnection":
                return Self.response(ok: true, result: try await closeConnection(request))
            case "closeAllConnections":
                _ = try await core.call(
                    method: "connection.close", params: ["all": true], timeout: 10
                )
                stateLock.lock()
                let count = connectionOrder.count
                connectionsByID = [:]
                connectionOrder = []
                stateLock.unlock()
                return Self.response(ok: true, result: ["closedAll": true, "closed": count])
            case "delay":
                return Self.response(ok: true, result: try await handleDelay(request))
            case "settings":
                return Self.response(ok: true, result: try await handleSettings(request))
            default:
                return Self.response(ok: false, error: "未知 cmd：\(cmd)")
            }
        } catch {
            return Self.response(ok: false, error: error.localizedDescription)
        }
    }

    // MARK: select / mode / settings

    private func selectProxy(_ request: [String: Any]) async throws -> [String: Any] {
        guard let group = request["group"] as? String, !group.isEmpty,
              let name = request["name"] as? String else {
            throw CommandError("select 需要 group 与 name（name 空串表示清除选择）")
        }
        // 核心口径：proxy.select {group, proxy}，proxy 为空串表示清除选择。
        let data = try await core.call(
            method: "proxy.select",
            params: ["group": group, "proxy": name],
            timeout: 10
        )
        var result = Self.jsonDictionary(from: data) ?? [:]
        result["group"] = group
        result["name"] = name
        stateLock.lock()
        if name.isEmpty {
            selectedProxies.removeValue(forKey: group)
        } else {
            selectedProxies[group] = name
        }
        stateLock.unlock()
        return result
    }

    private func handleMode(_ request: [String: Any]) async throws -> [String: Any] {
        guard let rawMode = request["mode"] as? String else {
            // 无参 = 查询：优先核心 config.general 真值，失败用缓存。
            if let general = await fetchGeneral(), let mode = Self.modeFromGeneral(general) {
                return ["mode": mode]
            }
            if let mode = currentModeSnapshot() {
                return ["mode": mode]
            }
            throw CommandError("当前模式未知（核心未就绪）")
        }
        let mode = rawMode.lowercased()
        guard Self.validModes.contains(mode) else {
            throw CommandError("mode 只支持 rule/global/direct，收到：\(rawMode)")
        }
        let data = try await core.call(
            method: "config.patch", params: ["mode": mode], timeout: 15
        )
        stateLock.lock()
        currentMode = mode
        stateLock.unlock()
        var result: [String: Any] = ["mode": mode]
        if let seq = Self.jsonDictionary(from: data)?["seq"] {
            result["seq"] = seq
        }
        return result
    }

    private func handleSettings(_ request: [String: Any]) async throws -> [String: Any] {
        // 字段可平铺在请求顶层，也可放在 settings 对象里。
        var fields = Self.jsonDictionary(request["settings"]) ?? request
        fields.removeValue(forKey: "cmd")
        fields.removeValue(forKey: "settings")
        if fields.isEmpty {
            // 无参 = 查询当前设置（核心真值优先）。
            if let general = await fetchGeneral() {
                return ["settings": Self.settingsFromGeneral(general)]
            }
            stateLock.lock()
            let cached = currentSettings
            stateLock.unlock()
            return ["settings": cached]
        }
        let general = await fetchGeneral()
        // 逐项应用：未知键（unifiedDelay/tcpConcurrent 等核心不支持时）
        // 与单项失败只记 warning 跳过，不整批失败、不假装全成功。
        let built = Self.buildSettingsPatchItems(fields, general: general)
        var warnings = built.skipped
        var applied: [String] = []
        var lastSeq: Any?
        for item in built.items {
            do {
                let data = try await core.call(
                    method: "config.patch", params: item.patch, timeout: 15)
                applied.append(item.key)
                if let seq = Self.jsonDictionary(from: data)?["seq"] {
                    lastSeq = seq
                }
            } catch {
                warnings.append("settings.\(item.key) 应用失败：\(error.localizedDescription)")
            }
        }
        var result: [String: Any] = ["applied": applied]
        if let lastSeq = lastSeq {
            result["seq"] = lastSeq
        }
        if !warnings.isEmpty {
            result["warnings"] = warnings
            for warning in warnings {
                addWarning(warning)
            }
        }
        // 回读核心真值确认；读不到就回请求值并标 confirmed=false，不假装已确认。
        if let refreshed = await fetchGeneral() {
            result["settings"] = Self.settingsFromGeneral(refreshed)
            result["confirmed"] = true
        } else {
            result["settings"] = fields
            result["confirmed"] = false
        }
        return result
    }

    /// settings 字段 → 逐项 config.patch 参数。只映射文档明确可控项；
    /// sniff 等字段名不明的，先探 config.general 里核心实际字段再映射。
    /// 未知键：general 顶层或 options 里确有同名字段且为标量才透传，
    /// 否则跳过并记入 skipped（unifiedDelay/tcpConcurrent 走此路，
    /// 核心不支持时不拖垮整批）。宿主自有项（externalController/secret/
    /// 内存上限）不经此通道改，同样跳过记明。
    private static func buildSettingsPatchItems(
        _ fields: [String: Any],
        general: [String: Any]?
    ) -> (items: [(key: String, patch: [String: Any])], skipped: [String]) {
        let generalDict = general.map { generalBody($0) } ?? [:]
        var items: [(key: String, patch: [String: Any])] = []
        var skipped: [String] = []
        for key in fields.keys.sorted() {
            guard let value = fields[key] else { continue }
            switch key {
            case "ipv6":
                if let flag = boolValue(value) {
                    items.append((key: key, patch: ["ipv6": flag]))
                } else {
                    skipped.append("settings.ipv6 需要布尔值，已跳过")
                }
            case "lan", "allowLan":
                if let flag = boolValue(value) {
                    // 文档口径 allowLan；核心 general 若只有 lan 则按核心字段名。
                    if generalDict["allowLan"] == nil, generalDict["lan"] != nil {
                        items.append((key: key, patch: ["lan": flag]))
                    } else {
                        items.append((key: key, patch: ["allowLan": flag]))
                    }
                } else {
                    skipped.append("settings.\(key) 需要布尔值，已跳过")
                }
            case "sniff", "sniffing":
                if let flag = boolValue(value) {
                    if boolValue(generalDict["sniffing"]) != nil {
                        items.append((key: key, patch: ["sniffing": flag]))
                    } else if generalDict["sniffer"] is [String: Any] {
                        items.append((key: key, patch: ["sniffer": ["enable": flag]]))
                    } else if boolValue(generalDict["sniff"]) != nil {
                        items.append((key: key, patch: ["sniff": flag]))
                    } else {
                        skipped.append("settings.\(key) 核心字段未知，已跳过")
                    }
                } else {
                    skipped.append("settings.\(key) 需要布尔值，已跳过")
                }
            case "mode":
                if let mode = (value as? String)?.lowercased(),
                   validModes.contains(mode) {
                    items.append((key: key, patch: ["mode": mode]))
                } else {
                    skipped.append("settings.mode 只支持 rule/global/direct，已跳过")
                }
            case "logLevel":
                if let level = (value as? String)?.lowercased(),
                   ["silent", "error", "warning", "info", "debug"].contains(level) {
                    items.append((key: key, patch: ["logLevel": level]))
                } else {
                    skipped.append("settings.logLevel 只支持 silent/error/warning/info/debug，已跳过")
                }
            case "mixedPort":
                if let port = intValue(value), (0...65535).contains(port) {
                    items.append((key: key, patch: ["mixedPort": port]))
                } else {
                    skipped.append("settings.mixedPort 需要 0–65535 的整数，已跳过")
                }
            case "geoAutoUpdate":
                if let flag = boolValue(value) {
                    items.append((key: key, patch: ["geoAutoUpdate": flag]))
                } else {
                    skipped.append("settings.geoAutoUpdate 需要布尔值，已跳过")
                }
            case "geoUpdateInterval":
                if let interval = intValue(value), interval >= 0 {
                    items.append((key: key, patch: ["geoUpdateInterval": interval]))
                } else {
                    skipped.append("settings.geoUpdateInterval 需要非负整数，已跳过")
                }
            case "geoxUrl":
                if value is [String: Any] || value is String {
                    items.append((key: key, patch: ["geoxUrl": value]))
                } else {
                    skipped.append("settings.geoxUrl 需要对象或字符串，已跳过")
                }
            case "testUrl":
                if let url = value as? String, !url.isEmpty {
                    if let options = generalDict["options"] as? [String: Any],
                       options["testUrl"] != nil {
                        items.append((key: key, patch: ["options": ["testUrl": url]]))
                    } else if generalDict["testUrl"] != nil {
                        items.append((key: key, patch: ["testUrl": url]))
                    } else {
                        skipped.append("settings.testUrl 核心字段未知，已跳过")
                    }
                } else {
                    skipped.append("settings.testUrl 需要非空字符串，已跳过")
                }
            case "externalController", "external-controller", "secret",
                 "host", "options", "memoryLimit", "memorySafetyMargin":
                skipped.append("settings.\(key) 为宿主自有项，不经此通道改，已跳过")
            default:
                // 未知字段（含 unifiedDelay/tcpConcurrent）：核心 general
                // 顶层或 options 里确有同名字段且为标量才透传，否则跳过。
                if let existing = generalDict[key],
                   isScalar(existing), isScalar(value) {
                    items.append((key: key, patch: [key: value]))
                } else if let options = generalDict["options"] as? [String: Any],
                          let existing = options[key],
                          isScalar(existing), isScalar(value) {
                    items.append((key: key, patch: ["options": [key: value]]))
                } else {
                    skipped.append("settings.\(key) 核心未知键，已跳过")
                }
            }
        }
        return (items, skipped)
    }

    // MARK: connections / close

    private func connectionsObject() async -> [String: Any] {
        // 连接流没订上（如 apply 前订阅失败）时按需补订，拿到快照再回。
        stateLock.lock()
        let subscribed = streamRequestIDs[StreamKind.connection.rawValue] != nil
        let gen = generation
        stateLock.unlock()
        if !subscribed {
            await subscribeStream(.connection, generation: gen)
        }
        stateLock.lock()
        defer { stateLock.unlock() }
        let total = connectionOrder.count
        let shownIDs = Array(connectionOrder.suffix(CacheLimit.connectionsInResponse))
        var result: [String: Any] = [
            "connections": shownIDs.compactMap { connectionsByID[$0] },
            "total": total,
            "truncated": total > shownIDs.count,
        ]
        for (key, value) in connectionTotals {
            result[key] = value
        }
        return result
    }

    private func closeConnection(_ request: [String: Any]) async throws -> [String: Any] {
        guard let rawID = request["id"], let id = Self.idString(rawID) else {
            throw CommandError("closeConnection 需要 id")
        }
        // id 原样透传核心（字符串/数字都可能），缓存键用字符串化形式。
        _ = try await core.call(
            method: "connection.close", params: ["ids": [rawID]], timeout: 10
        )
        removeConnection(id: id)
        return ["closed": 1, "id": rawID]
    }

    // MARK: delay（节点/组延迟测试）

    private struct DelayResult: Sendable {
        let index: Int
        let name: String
        let value: Int
        let error: String?
    }

    private func handleDelay(_ request: [String: Any]) async throws -> [String: Any] {
        let group = (request["group"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = (request["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard group != nil || name != nil else {
            throw CommandError("delay 需要 name（单节点）或 group（整组）")
        }
        var url = (request["url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let url, !(url.hasPrefix("http://") || url.hasPrefix("https://")) {
            throw CommandError("delay.url 只支持 http/https")
        }
        // timeout 口径毫秒（与原版一致），钳制 100–30000。
        let timeoutMs = min(max(Self.intValue(request["timeout"]) ?? 5000, 100), 30000)
        let expected = Self.intValue(request["expected"])

        var members: [String] = []
        if let name {
            members = [name]
        } else if let group {
            let data = try await core.call(method: "proxy.groups", params: [:], timeout: 10)
            guard let groupsObject = Self.jsonDictionary(from: data),
                  let found = Self.groupMembers(groupsObject, group: group) else {
                throw CommandError("找不到代理组：\(group)")
            }
            members = Array(found.members.prefix(CacheLimit.delayMembers))
            if url == nil { url = found.testUrl }
            guard !members.isEmpty else {
                throw CommandError("代理组 \(group) 没有可测节点")
            }
        }

        // 整组测速用 delay.test 逐节点并发（上限 4），不用形状未明的
        // delay.run 流参数；单节点失败记 value=-2，不拖垮整组。
        var results: [DelayResult] = []
        var cursor = 0
        while cursor < members.count {
            let batch = Array(members[cursor..<min(cursor + CacheLimit.delayConcurrency, members.count)])
            let batchStart = cursor
            let batchResults = await withTaskGroup(of: DelayResult.self) { taskGroup in
                for (offset, member) in batch.enumerated() {
                    taskGroup.addTask { [weak self] in
                        guard let self else {
                            return DelayResult(index: batchStart + offset, name: member, value: -2, error: "扩展已停止")
                        }
                        return await self.testDelay(
                            index: batchStart + offset, name: member,
                            url: url, timeoutMs: timeoutMs, expected: expected
                        )
                    }
                }
                var collected: [DelayResult] = []
                for await item in taskGroup {
                    collected.append(item)
                }
                return collected
            }
            results.append(contentsOf: batchResults)
            cursor += batch.count
        }
        results.sort { $0.index < $1.index }

        let resultObjects: [[String: Any]] = results.map { item in
            var object: [String: Any] = ["name": item.name, "value": item.value]
            if let error = item.error { object["error"] = error }
            if let url { object["url"] = url }
            return object
        }
        var result: [String: Any] = ["results": resultObjects]
        if let group { result["group"] = group }
        if let name, let first = results.first {
            result["name"] = name
            result["value"] = first.value
            if let error = first.error { result["error"] = error }
        }
        return result
    }

    private func testDelay(
        index: Int, name: String, url: String?, timeoutMs: Int, expected: Int?
    ) async -> DelayResult {
        var params: [String: Any] = ["proxy": name, "timeout": timeoutMs]
        if let url { params["url"] = url }
        if let expected { params["expected"] = expected }
        do {
            // RPC 超时比测速超时多留 5 秒，核心回 -1（超时）而非 RPC 超时。
            let data = try await core.call(
                method: "delay.test", params: params,
                timeout: TimeInterval(timeoutMs) / 1000 + 5
            )
            let object = Self.jsonDictionary(from: data) ?? [:]
            let value = Self.intValue(object["value"]) ?? -2
            return DelayResult(index: index, name: name, value: value, error: nil)
        } catch {
            return DelayResult(index: index, name: name, value: -2, error: error.localizedDescription)
        }
    }

    /// proxy.groups 核心形状 {order,groups,nodes} 归一化为
    /// {groups:[{name,type,now,all:[{name,type}]}]}：
    /// groups 数组/字典双容错，all 字符串/对象双容错，节点类型优先组内
    /// 对象自带、其次 nodes 表补齐；顺序按 order，order 外的组随后。
    /// 核心无组但有节点时合成 GLOBAL 组，避免代理列表整片空白无从排查。
    private static func normalizeProxyGroups(_ data: Data) -> [String: Any] {
        guard let object = jsonDictionary(from: data) else {
            return ["groups": [[String: Any]]()]
        }
        // nodes 表：数组 [{name,type}] 或字典 {名:{type}}。
        var nodeTypeByName: [String: String] = [:]
        var nodeNamesInOrder: [String] = []
        if let nodes = object["nodes"] as? [Any] {
            for item in nodes {
                if let node = item as? [String: Any],
                   let nodeName = node["name"] as? String, !nodeName.isEmpty {
                    nodeNamesInOrder.append(nodeName)
                    if let nodeType = node["type"] as? String {
                        nodeTypeByName[nodeName] = nodeType
                    }
                } else if let nodeName = item as? String, !nodeName.isEmpty {
                    nodeNamesInOrder.append(nodeName)
                }
            }
        } else if let nodes = object["nodes"] as? [String: Any] {
            for nodeName in nodes.keys.sorted() {
                nodeNamesInOrder.append(nodeName)
                if let node = nodes[nodeName] as? [String: Any],
                   let nodeType = node["type"] as? String {
                    nodeTypeByName[nodeName] = nodeType
                }
            }
        }

        // groups 表：数组 [组对象] 或字典 {组名:组对象}。
        var groupByName: [String: [String: Any]] = [:]
        var groupNamesInOrder: [String] = []
        if let groups = object["groups"] as? [Any] {
            for item in groups {
                guard let group = item as? [String: Any],
                      let groupName = group["name"] as? String, !groupName.isEmpty else {
                    continue
                }
                if groupByName[groupName] == nil {
                    groupNamesInOrder.append(groupName)
                }
                groupByName[groupName] = group
            }
        } else if let groups = object["groups"] as? [String: Any] {
            for groupName in groups.keys.sorted() {
                guard let group = groups[groupName] as? [String: Any] else { continue }
                groupNamesInOrder.append(groupName)
                groupByName[groupName] = group
            }
        }

        var orderedNames: [String] = []
        if let order = object["order"] as? [Any] {
            for item in order {
                if let groupName = item as? String,
                   groupByName[groupName] != nil,
                   !orderedNames.contains(groupName) {
                    orderedNames.append(groupName)
                }
            }
        }
        for groupName in groupNamesInOrder where !orderedNames.contains(groupName) {
            orderedNames.append(groupName)
        }

        var normalized: [[String: Any]] = []
        for groupName in orderedNames {
            guard let group = groupByName[groupName] else { continue }
            var members: [[String: Any]] = []
            let rawAll = (group["all"] as? [Any])
                ?? (group["proxies"] as? [Any])
                ?? (group["nodes"] as? [Any])
                ?? []
            for item in rawAll {
                if let memberName = item as? String, !memberName.isEmpty {
                    members.append([
                        "name": memberName,
                        "type": nodeTypeByName[memberName] ?? "",
                    ])
                } else if let member = item as? [String: Any],
                          let memberName = member["name"] as? String, !memberName.isEmpty {
                    var entry: [String: Any] = [
                        "name": memberName,
                        "type": (member["type"] as? String)
                            ?? nodeTypeByName[memberName] ?? "",
                    ]
                    if let delay = member["delay"] as? NSNumber {
                        entry["delay"] = delay
                    }
                    members.append(entry)
                }
            }
            var normalizedGroup: [String: Any] = [
                "name": groupName,
                "type": (group["type"] as? String) ?? "",
                "now": (group["now"] as? String)
                    ?? (group["selected"] as? String)
                    ?? (group["current"] as? String) ?? "",
                "all": members,
            ]
            if let testUrl = group["testUrl"] as? String, !testUrl.isEmpty {
                normalizedGroup["testUrl"] = testUrl
            }
            normalized.append(normalizedGroup)
        }

        if normalized.isEmpty && !nodeNamesInOrder.isEmpty {
            normalized.append([
                "name": "GLOBAL",
                "type": "select",
                "now": "DIRECT",
                "all": nodeNamesInOrder.map { nodeName in
                    return ["name": nodeName, "type": nodeTypeByName[nodeName] ?? ""]
                },
            ])
        }
        return ["groups": normalized]
    }

    /// 从 proxy.groups 结果里找组：groups 可能是 {组名:组对象} 或 [组对象]，
    /// all 可能是 [节点名] 或 [{name}]；两种形状都收。
    private static func groupMembers(
        _ object: [String: Any], group: String
    ) -> (members: [String], testUrl: String?)? {
        var groupObject: [String: Any]?
        if let dict = object["groups"] as? [String: Any] {
            groupObject = dict[group] as? [String: Any]
        } else if let array = object["groups"] as? [Any] {
            for item in array {
                if let candidate = item as? [String: Any],
                   candidate["name"] as? String == group {
                    groupObject = candidate
                    break
                }
            }
        }
        guard let groupObject else { return nil }
        var members: [String] = []
        if let all = groupObject["all"] as? [Any] {
            for item in all {
                if let memberName = item as? String {
                    members.append(memberName)
                } else if let memberObject = item as? [String: Any],
                          let memberName = memberObject["name"] as? String {
                    members.append(memberName)
                }
            }
        }
        let testUrl = (groupObject["testUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return (members, testUrl)
    }

    // MARK: config.general 同步

    /// 读核心通用设置并同步 mode/settings/selectedProxies 缓存。
    /// 失败返回 nil（调用方决定用缓存还是报错），不抛错。
    @discardableResult
    private func fetchGeneral() async -> [String: Any]? {
        guard let data = try? await core.call(
            method: "config.general", params: [:], timeout: 10
        ), let object = Self.jsonDictionary(from: data) else {
            return nil
        }
        stateLock.lock()
        if let mode = Self.modeFromGeneral(object) {
            currentMode = mode
        }
        let settings = Self.settingsFromGeneral(object)
        if !settings.isEmpty {
            currentSettings = settings
        }
        if let selections = Self.selectionsFromGeneral(object), !selections.isEmpty {
            selectedProxies = selections
        }
        stateLock.unlock()
        return object
    }

    /// config.general 形状容错：{general:{…},selections:{…},seq} 或平铺。
    private static func generalBody(_ object: [String: Any]) -> [String: Any] {
        (object["general"] as? [String: Any]) ?? object
    }

    private static func modeFromGeneral(_ object: [String: Any]) -> String? {
        (generalBody(object)["mode"] as? String)?.lowercased()
    }

    private static func selectionsFromGeneral(_ object: [String: Any]) -> [String: String]? {
        let raw = object["selections"] ?? object["selection"]
            ?? generalBody(object)["selections"] ?? generalBody(object)["selection"]
        let dict = stringDictionary(raw)
        return dict.isEmpty ? nil : dict
    }

    /// general → settings 命令响应口径（allowLan 同时以 lan 别名带出）。
    private static func settingsFromGeneral(_ object: [String: Any]) -> [String: Any] {
        let body = generalBody(object)
        var settings: [String: Any] = [:]
        for key in ["ipv6", "logLevel", "mixedPort", "geoAutoUpdate",
                    "geoUpdateInterval", "geoxUrl", "mode"] {
            if let value = body[key] { settings[key] = value }
        }
        if let allowLan = body["allowLan"] {
            settings["allowLan"] = allowLan
            settings["lan"] = allowLan
        } else if let lan = body["lan"] {
            settings["lan"] = lan
            settings["allowLan"] = lan
        }
        if let sniffing = body["sniffing"] {
            settings["sniff"] = sniffing
            settings["sniffing"] = sniffing
        } else if let sniffer = body["sniffer"] as? [String: Any],
                  let enable = sniffer["enable"] {
            settings["sniff"] = enable
        } else if let sniff = body["sniff"] {
            settings["sniff"] = sniff
        }
        return settings
    }

    // MARK: status 与缓存

    private func statusObject() -> [String: Any] {
        stateLock.lock()
        defer { stateLock.unlock() }
        var status: [String: Any] = [
            "running": tunRunning,
            "coreStarted": core.isCoreStarted,
            "name": profileName,
            "mtu": TunnelNet.mtu,
            "connections": connectionOrder.count,
        ]
        if let currentMode { status["mode"] = currentMode }
        if !currentSettings.isEmpty { status["settings"] = currentSettings }
        if !selectedProxies.isEmpty { status["selectedProxies"] = selectedProxies }
        if !startupWarnings.isEmpty { status["warnings"] = startupWarnings }
        // 启动可观测字段：卡在哪一步、哪次尝试、为什么失败、上次怎么死的。
        if let currentStage = currentStage {
            status["stage"] = currentStage.rawValue
            status["stageTitle"] = currentStage.title
        }
        if let stageStartedAt = stageStartedAt {
            status["stageElapsedMs"] = Int(Date().timeIntervalSince(stageStartedAt) * 1000)
        }
        if !attemptID.isEmpty { status["attemptID"] = attemptID }
        if let lastError = lastError { status["lastError"] = lastError }
        if let lastErrorStage = lastErrorStage { status["lastErrorStage"] = lastErrorStage }
        if var previous = previousAttempt {
            // 面包屑 lines 只带尾部 30 行，控制消息体积。
            if let lines = previous["lines"] as? [Any], lines.count > 30 {
                previous["lines"] = Array(lines.suffix(30))
            }
            status["previousAttempt"] = previous
        }
        if !startupLines.isEmpty {
            status["startupLogTail"] = Array(startupLines.suffix(30))
        }
        if let appliedLevel = appliedLevel {
            status["configLevel"] = appliedLevel
        }
        if let appliedReport = appliedReport,
           let data = try? JSONEncoder().encode(appliedReport),
           let object = Self.jsonDictionary(from: data) {
            status["configReport"] = object
            status["configSummary"] = appliedReport.summary
        }
        if let startedAt {
            status["startedAt"] = ISO8601DateFormatter().string(from: startedAt)
            status["uptimeSeconds"] = Int(Date().timeIntervalSince(startedAt))
        }
        if let engineStatus {
            status["engine"] = engineStatus
        }
        if let latestTraffic {
            status["traffic"] = latestTraffic
        }
        return status
    }

    private static let zeroTraffic: [String: Any] = [
        "up": 0, "down": 0, "totalUp": 0, "totalDown": 0,
    ]

    private func cacheEngineStatus(_ status: [String: Any]) {
        stateLock.lock()
        engineStatus = status
        stateLock.unlock()
    }

    private func cacheTraffic(_ traffic: [String: Any]) {
        // 只留四个数字字段，缓存大小恒定。
        var filtered: [String: Any] = [:]
        for key in ["up", "down", "totalUp", "totalDown"] {
            if let value = traffic[key] as? NSNumber { filtered[key] = value }
        }
        guard !filtered.isEmpty else { return }
        stateLock.lock()
        latestTraffic = filtered
        stateLock.unlock()
    }

    // MARK: JSON 小工具（类型明确，布尔与数字严格区分）

    private static let validModes: Set<String> = ["rule", "global", "direct"]

    private static func jsonDictionary(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// plist/JSON 字典 → JSON 安全字典（providerConfiguration 的 settings）。
    private static func jsonDictionary(_ value: Any?) -> [String: Any]? {
        guard let dict = value as? [String: Any] else { return nil }
        var result: [String: Any] = [:]
        for (key, item) in dict {
            if let scalar = jsonSafe(item) { result[key] = scalar }
        }
        return result
    }

    private static func jsonSafe(_ value: Any) -> Any? {
        switch value {
        case is String, is NSNumber:
            return value
        case let array as [Any]:
            return array.compactMap { jsonSafe($0) }
        case let dict as [String: Any]:
            return jsonDictionary(dict)
        default:
            return nil
        }
    }

    private static func stringDictionary(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (key, item) in dict {
            if let string = item as? String, !key.isEmpty {
                result[key] = string
            }
        }
        return result
    }

    /// JSON/plist 布尔与数字同为 NSNumber，用 CF 类型严格区分，
    /// 避免把 1 当 true 误应用设置。
    private static func boolValue(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber else { return nil }
        guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func intValue(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), abs(double) < 9_007_199_254_740_992 else {
            return nil
        }
        return number.intValue
    }

    private static func isScalar(_ value: Any) -> Bool {
        value is String || value is NSNumber
    }

    private static func idString(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.stringValue
        }
        return nil
    }

    private static func connectionID(_ connection: [String: Any]) -> String? {
        idString(connection["id"] ?? connection["connectionId"])
    }

    /// YAML 顶层 mode: 扫描（只认行首无缩进的 mode 键，上限扫 200 行）。
    private static func modeFromYAML(_ yaml: String) -> String? {
        var scanned = 0
        for line in yaml.split(separator: "\n", omittingEmptySubsequences: false) {
            scanned += 1
            if scanned > 200 { break }
            guard line.hasPrefix("mode:") else { continue }
            let value = line.dropFirst("mode:".count)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                .lowercased()
            if validModes.contains(value) { return value }
        }
        return nil
    }

    private static func response(ok: Bool, result: Any? = nil, error: String? = nil) -> Data {
        var object: [String: Any] = ["ok": ok]
        // 字段平铺顶层与主 App 约定对齐；非字典结果才放 result 键。
        if let dict = result as? [String: Any] {
            for (key, value) in dict where key != "ok" { object[key] = value }
        } else if let result {
            object["result"] = result
        }
        if let error { object["error"] = error }
        return (try? JSONSerialization.data(withJSONObject: object))
            ?? Data("{\"ok\":false,\"error\":\"响应编码失败\"}".utf8)
    }

    // MARK: setTunnelNetworkSettings 的 async 包装（不用系统 async 版，兼容性自控）

    private func setTunnelNetworkSettings(_ settings: NEPacketTunnelNetworkSettings) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setTunnelNetworkSettings(settings) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

private struct CommandError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum TunnelError: LocalizedError {
    case missingConfig
    case invalidMode(String)
    case tunnelFDUnavailable(detail: String)
    case duplicateFDFailed(errno: Int32)
    case adoptFDFailed

    var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "providerConfiguration 缺少 yaml 配置"
        case .invalidMode(let mode):
            return "providerConfiguration mode 不合法：\(mode)（只支持 rule/global/direct）"
        case .tunnelFDUnavailable(let detail):
            return "拿不到 utun fd：\(detail)"
        case .duplicateFDFailed(let code):
            return "dup utun fd 失败（errno=\(code)）"
        case .adoptFDFailed:
            return "concord_adopt_fd 返回 0（核心未启动）"
        }
    }
}
