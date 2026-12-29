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
///   与 handleAppMessage 的 settings 命令同口径)、性能/排除项（顶层优先，
///   settings 同名键兜底）：mtu(Int 1280|1400|1500，默认 1400)、
///   workerThreads(Int 0=自动按核数封顶 4，1–4 显式)、
///   excludedRoutes([String] CIDR，NE 路由排除)、
///   excludedDomains([String] 域名，注入 DOMAIN-SUFFIX,…,DIRECT 规则)、
///   dnsMode(String fake-ip|redir-host|off，默认 fake-ip；off=不覆盖
///   订阅 dns 配置，不是关 DNS，劫持照常)。
///   settings 内可带 logLevel(默认 warning)/sniffing(默认 false)。
///   mtu/workerThreads/excluded* 只在启动时生效，改后须重启隧道。
///   startTunnel options 同键兜底（selectedProxies/settings 需 plist 类型）。
/// - 控制/状态/流量/日志/切节点/模式/连接/测速/设置经 sendProviderMessage
///   的 JSON 协议（见 handleAppMessage 契约表）。
/// - 流量面：setTunnelNetworkSettings 建 utun，dup 出 fd 交 Concord 核心
///   concord_adopt_fd，再以 tun.start {"kind":"inherited"} 让核心用户态栈接管。
/// - 扩展内存约 50MB 上限：核心 worker 自动按核数封顶 4（见 resolveWorkerThreads），
///   内存看门狗仍 44MiB / 余量 6MiB 不动，宿主侧所有缓存都设上限。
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
        /// 默认 MTU 1400（核心默认 9000 是桌面/安卓 TUN 口径，iOS 必须显式传，
        /// 且 NE 设置与 tun.start 必须同值）。
        /// 分片风险评估：utun MTU 是内层 IP 包上限。1500 在 PPPoE(1492)/蜂窝
        /// CGNAT/隧道叠加路径上易触发外层 UDP 分片或 PMTU 黑洞（表现为大包
        /// 卡死、测速骤降）；1280 是 IPv6 最小 MTU、最稳，但同等流量包数比
        /// 1400 多约 9%，用户态栈逐包处理与 MSS 变小都拖吞吐。1400 给外层
        /// 封装留 100 字节余量，是 sing-box/WireGuard 类 iOS 隧道的通行折中
        /// （上游 concord-ios-api 文档示例亦为 1400）。故默认 1400，设置可调
        /// 1280（弱网/大包卡死时回退）/1400/1500（优质 Wi-Fi 自担分片风险）。
        static let defaultMTU = 1400
        static let allowedMTUs: Set<Int> = [1280, 1400, 1500]
        /// 核心 worker 上限：扩展约 50MB 杀线内，每 worker 都有栈与缓冲池，
        /// 超过 4 个边际收益低、内存与调度竞争反升，故封顶 4。
        static let maxWorkerThreads = 4
        /// 日志默认级别：info 在高连接数下逐条格式化/落环形缓冲抢转发 CPU，
        /// 默认 warning；排障时设置里改 info/debug 热生效（含重订 log.watch）。
        static let defaultLogLevel = "warning"
        static let validLogLevels: Set<String> = [
            "silent", "error", "warning", "info", "debug",
        ]
        /// excludedRoutes/excludedDomains 条数上限，防配置体积与规则膨胀。
        static let maxExcludedEntries = 256
    }

    /// 解析后的排除路由（已规范化为网络地址，bytes 为网络序）。
    private struct ExcludedRoute {
        var isIPv6: Bool
        var address: String
        var prefixLength: Int
        var bytes: [UInt8]
        var original: String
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
    /// 本次启动生效的性能参数（providerConfiguration 解析，status 回读）。
    private var currentMTU = TunnelNet.defaultMTU
    private var requestedWorkerThreads = 2
    private var currentLogLevel = TunnelNet.defaultLogLevel
    private var currentExcludedRoutes: [ExcludedRoute] = []
    private var currentExcludedDomainCount = 0
    /// 订阅 YAML 的 dns.enhanced-mode 扫描结果（fake-ip/redir-host/未知），
    /// 只作诊断：劫持路径本身无额外往返，是否 fake-ip 决定要不要等上游。
    private var dnsEnhancedMode: String?
    /// 本次启动请求的 dnsMode（fake-ip/redir-host/off，status 回读）。
    private var currentDNSMode = "fake-ip"
    private var startedAt: Date? {
        didSet {
            startedAtText = startedAt.map {
                ISO8601DateFormatter().string(from: $0)
            }
        }
    }
    private var startedAtText: String?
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
    /// 流诊断（status.streams 回读）：流量/连接为 0 时先看这里——
    /// 没事件是订阅/credit 问题，有事件但 unparsed 涨是字段形状问题，
    /// lastKeys 是最后一条事件的顶层键名样本（只记键名不记值）。
    private struct StreamDiag {
        var batches = 0
        var events = 0
        var unparsed = 0
        var failures = 0
        var lastEventAt: Date?
        var lastKeys: [String] = []
        var lastError: String?
    }
    private var streamDiag: [String: StreamDiag] = [:]
    private var streamRetryCounts: [String: Int] = [:]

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
    private var appliedReport: ConfigReport? {
        didSet { cachedConfigReportObject = nil }
    }
    /// status 轮询缓存：configReport 编码结果，避免每次 status 重编码。
    private var cachedConfigReportObject: [String: Any]?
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
        var startupSettings = Self.jsonDictionary(configValue("settings")) ?? [:]

        // 性能/排除参数（顶层键优先，settings 同名键兜底；非法值回默认并记
        // 诊断，不因一个坏参数整隧道起不来）。
        let mtuResult = Self.resolveMTU(
            configValue("mtu") ?? startupSettings["mtu"])
        let workerResult = Self.resolveWorkerThreads(
            configValue("workerThreads") ?? startupSettings["workerThreads"])
        let routesResult = Self.parseExcludedRoutes(
            configValue("excludedRoutes") ?? startupSettings["excludedRoutes"])
        let domainsResult = Self.parseExcludedDomains(
            configValue("excludedDomains") ?? startupSettings["excludedDomains"])
        let dnsModeResult = Self.resolveDNSMode(
            configValue("dnsMode") ?? startupSettings["dnsMode"])
        // logLevel/sniffing 默认值在此定版并写回 startupSettings，启动 patch
        // 统一应用：未传 logLevel 用 warning（覆盖订阅里的 info/debug 刷屏），
        // 未传 sniffing 用 false——fake-ip/redir-host 已有 IP→域名映射，
        // 嗅探只剩 DoH/直连 IP 场景，逐连接解析首包（parse-destination 还
        // 可能多一次解析往返）不值默认开；显式传 true 仍尊重。
        let logLevelResult = Self.resolveLogLevel(startupSettings["logLevel"])
        startupSettings["logLevel"] = logLevelResult.level
        var sniffingNote: String?
        if let rawSniff = startupSettings["sniffing"] ?? startupSettings["sniff"] {
            if Self.boolValue(rawSniff) == nil {
                startupSettings["sniffing"] = false
                sniffingNote = "settings.sniffing 不是布尔值，已按默认关处理"
            }
        } else {
            startupSettings["sniffing"] = false
        }
        // mtu/workerThreads/excluded* 不是核心 patch 项，从 settings 里摘掉，
        // 免得启动 patch 把它们当未知键刷 warning。
        for key in ["mtu", "workerThreads", "excludedRoutes", "excludedDomains",
                    "dnsMode"] {
            startupSettings.removeValue(forKey: key)
        }
        stateLock.lock()
        currentMTU = mtuResult.mtu
        requestedWorkerThreads = workerResult.threads
        currentLogLevel = logLevelResult.level
        currentExcludedRoutes = routesResult.routes
        currentExcludedDomainCount = domainsResult.domains.count
        currentDNSMode = dnsModeResult.mode
        stateLock.unlock()
        for note in [mtuResult.note, workerResult.note, logLevelResult.note,
                     sniffingNote, routesResult.note, domainsResult.note,
                     dnsModeResult.note]
            .compactMap({ $0 }) {
            appendStartupLine(note)
        }
        appendStartupLine("性能参数：MTU \(mtuResult.mtu)，worker 请求 "
            + "\(workerResult.threads)（\(workerResult.source)），日志 "
            + "\(logLevelResult.level)，嗅探 "
            + "\(Self.boolValue(startupSettings["sniffing"]) == true ? "开" : "关")，"
            + "排除路由 \(routesResult.routes.count) 条，排除域名 "
            + "\(domainsResult.domains.count) 条，DNS 模式 \(dnsModeResult.mode)")

        // excludedDomains 注入 DIRECT 规则（置于 rules 最前，先于订阅规则
        // 命中）。选核心规则而非 NE DNS 排除：NEDNSSettings.matchDomains
        // 只决定 DNS 问谁，改它会让这些域名走物理 DNS（泄漏+丢 fake-ip
        // 映射）且流量仍进隧道按 IP 规则走，达不到排除目的；DIRECT 规则
        // 保留 fake-ip 映射、核心直连拨号，代价是流量仍过一遍核心。
        // 注入在清洗前做，aggressive 降级重清洗时规则不丢。
        var effectiveYAML = yaml
        if !domainsResult.domains.isEmpty {
            let injected = Self.injectExcludedDomainRules(
                yaml: yaml, domains: domainsResult.domains)
            effectiveYAML = injected.yaml
            if let note = injected.note { appendStartupLine(note) }
        }
        // DNS 防泄漏改写（fake-ip/redir-host 时）：补齐/纠正 dns 段——
        // enable/enhanced-mode 定版、respect-rules 让远程 nameserver 解析
        // 跟规则走代理、direct-nameserver 分流国内、proxy-server/default
        // 只补缺失；nameserver/nameserver-policy/fake-ip-filter 等订阅已有
        // 配置一律保留不覆盖。注入字段若被核心拒绝，aggressive 降级用
        // 改写前的 fallbackYAML 重试，不整份落空配置。
        let fallbackYAML = effectiveYAML
        if dnsModeResult.mode != "off" {
            let rewritten = Self.applyDNSMode(
                yaml: effectiveYAML, mode: dnsModeResult.mode,
                ipv6Setting: Self.boolValue(startupSettings["ipv6"]))
            effectiveYAML = rewritten.yaml
            appendStartupLine(rewritten.note)
        } else {
            appendStartupLine("DNS 模式 off：不覆盖订阅 dns 配置（劫持照常，"
                + "enhanced-mode/上游以订阅为准）")
        }

        // 一级清洗：删冲突段/端口归零/重名去重/PROCESS 规则等，节点不按类型过滤。
        let sanitized = ConfigSanitizer.process(effectiveYAML)
        // DNS 诊断：劫持路径（NE DNS→utun→核心 dns_hijack）本身无额外
        // 往返；fake-ip 时核心本地即答、真实解析延后到连接时按策略走，
        // redir-host/未配 dns 时要等上游解析才回包，是首包延迟大头。
        // 只扫描记录不改写订阅 DNS（上游/策略是用户配置真相，不擅自注入）。
        let dnsMode = Self.scanDNSEnhancedMode(sanitized.yaml)
        stateLock.lock()
        profileName = name
        currentMode = startupMode ?? Self.modeFromYAML(yaml)
        selectedProxies = startupSelection
        appliedReport = sanitized.report
        dnsEnhancedMode = dnsMode
        stateLock.unlock()
        appendStartupLine("DNS enhanced-mode：\(dnsMode ?? "未声明（核心默认）")"
            + (dnsMode == "fake-ip"
               ? "，劫持本地即答，真实解析延后到连接时按规则走代理，不泄漏到物理 DNS"
               : "，非 fake-ip 时 DNS 要等上游解析，首包延迟偏高"))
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

        // 3. 启动核心 + 会话握手。worker 按设置/核数（封顶 4），内存看门狗
        //    仍 44MiB、余量 6MiB 不动（扩展约 50MB 杀线，不要往上贴；
        //    加 worker 不加内存上限，靠看门狗收缩缓冲池兜底）。
        //    concord_start 进程内只真正启动一次：进程被系统复用时本次
        //    workerThreads 不生效，实际值以 core 记录为准并明说，不假装。
        mark(.coreStart)
        try core.startCore(options: ConcordIosOptions(
            workerThreads: UInt32(workerResult.threads),
            memoryLimit: 44 * 1024 * 1024,
            memorySafetyMargin: 6 * 1024 * 1024
        ))
        if let effective = core.startedWorkerThreads,
           effective != workerResult.threads {
            addWarning("核心已在扩展进程内运行，workerThreads 本次请求 "
                + "\(workerResult.threads) 不生效，实际 \(effective)；"
                + "等扩展进程被系统回收后下次启动才按新值")
        }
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
            originalYAML: fallbackYAML, levelOne: sanitized, selection: startupSelection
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
        do {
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
        try await setTunnelNetworkSettings(makeNetworkSettings(mtu: mtuResult.mtu, excludedRoutes: routesResult.routes))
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
                "mtu": mtuResult.mtu,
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
        core.appendLog("隧道已启动（配置「\(name)」，模式 \(currentModeSnapshot() ?? "rule")，MTU \(mtuResult.mtu)，worker 实际 \(core.startedWorkerThreads ?? workerResult.threads)，双栈默认路由）")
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

    private func makeNetworkSettings(
        mtu: Int, excludedRoutes: [ExcludedRoute]
    ) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelNet.ipv4Address)

        let ipv4 = NEIPv4Settings(addresses: [TunnelNet.ipv4Address], subnetMasks: [TunnelNet.ipv4Mask])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // 默认不排除：局域网流量也进隧道，由规则 DIRECT 放行。仅当主 App
        // 经 providerConfiguration.excludedRoutes 显式下发时才设排除路由
        // （流量完全绕过隧道/核心，如局域网网段）；覆盖隧道地址/DNS/fake-ip
        // 段的条目已在解析时跳过，防把隧道自己排除掉。
        let excludedV4 = excludedRoutes.filter { !$0.isIPv6 }.map {
            NEIPv4Route(destinationAddress: $0.address,
                        subnetMask: Self.ipv4SubnetMask(prefixLength: $0.prefixLength))
        }
        if !excludedV4.isEmpty { ipv4.excludedRoutes = excludedV4 }
        settings.ipv4Settings = ipv4

        // IPv6 能开则开：核心栈支持 inet6 地址，配置 ipv6 关闭时核心不回 AAAA，
        // 但系统侧仍需 v6 默认路由，否则 v6 流量绕过隧道泄漏。
        let ipv6 = NEIPv6Settings(
            addresses: [TunnelNet.ipv6Address],
            networkPrefixLengths: [NSNumber(value: TunnelNet.ipv6PrefixLength)]
        )
        ipv6.includedRoutes = [NEIPv6Route.default()]
        let excludedV6 = excludedRoutes.filter { $0.isIPv6 }.map {
            NEIPv6Route(destinationAddress: $0.address,
                        networkPrefixLength: NSNumber(value: $0.prefixLength))
        }
        if !excludedV6.isEmpty { ipv6.excludedRoutes = excludedV6 }
        settings.ipv6Settings = ipv6

        // 双栈假 DNS + 全域名匹配：查询进 utun 被核心 dns_hijack 本地接管，
        // 无物理 DNS 往返；v4/v6 两个服务器是同核心双栈入口，不是两次上游。
        let dns = NEDNSSettings(servers: [TunnelNet.ipv4DNS, TunnelNet.ipv6DNS])
        dns.matchDomains = [""] // 全域名走隧道 DNS，核心 dns_hijack 接管
        settings.dnsSettings = dns

        settings.mtu = NSNumber(value: mtu)
        return settings
    }

    /// 拿 utun fd：KVC 优先，失败全量扫描打开的 fd 找 utun 接口。
    /// 真机二测（iOS 26）KVC socket.fileDescriptor 返回不可用，故扫描兜底：
    /// getsockopt(SYSPROTO_CONTROL, UTUN_OPT_IFNAME) 命中 utun* 即隧道 fd
    /// （sing-box/WireGuard 同款）。settings 刚生效 fd 可能未就绪，重试 10 次。
    private func acquireTunnelFD() async throws -> Int32 {
        var diagnostics: [String] = []
        for attempt in 1...10 {
            let scan = Self.scanUTunFDs()
            if let value = packetFlow.value(forKeyPath: "socket.fileDescriptor") as? NSNumber,
               value.int32Value > 2,
               scan.hits.contains(where: { $0.fd == value.int32Value }) {
                core.appendLog("utun fd 经 KVC 取得并验证：\(value.int32Value)（第 \(attempt) 次）")
                return value.int32Value
            }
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
        currentMTU = TunnelNet.defaultMTU
        requestedWorkerThreads = 2
        currentLogLevel = TunnelNet.defaultLogLevel
        currentExcludedRoutes = []
        currentExcludedDomainCount = 0
        dnsEnhancedMode = nil
        currentDNSMode = "fake-ip"
        streamDiag = [:]
        streamRetryCounts = [:]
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
            // 级别跟随当前 logLevel（默认 warning）：旧版写死 info，核心
            // 每条连接日志都进扩展逐条 JSON 解析+格式化，与转发抢 CPU。
            // 攒批 1s、小批、credit 4，日志页 2s 级刷新足够。
            stateLock.lock()
            let level = currentLogLevel
            stateLock.unlock()
            params = ["level": level, "credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 8192]
        case .traffic:
            method = "traffic.watch"
            params = ["intervalMs": 1000, "credit": 2, "maxBatchMs": 1000, "maxBatchBytes": 4096]
        case .engine:
            method = "engine.state"
            // 状态变化低频，1s 攒批足够（旧 250ms 白唤醒）。
            params = ["credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 4096]
        case .connection:
            method = "connection.watch"
            // counters 高频增量是扩展侧 JSON 解析大头：1s 攒批（旧 250ms）、
            // 批上限 16KB、credit 4，连接页秒级刷新无感，转发少被打断。
            params = ["credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 16384]
        }

        // 首订失败先用最小参数重试一次：intervalMs/level 等可选参数若被
        // 核心以 invalid_params 拒绝，旧版直接放弃且 traffic 永不补订，
        // 表现为已连接但流量恒 0。最小参数只留文档明确的 credit/攒批。
        let minimalParams: [String: Any] = [
            "credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 16384,
        ]
        var lastError: Error?
        for attemptParams in [params, minimalParams] {
            do {
                let stream = try await core.callStream(
                    method: method,
                    params: attemptParams,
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
                streamRetryCounts[kind.rawValue] = 0
                stateLock.unlock()
                if let snapshot = stream.snapshot {
                    noteStreamEvent(kind, count: 1, data: snapshot)
                    handleStreamSnapshot(kind, generation: gen, snapshot: snapshot)
                }
                return
            } catch {
                lastError = error
            }
        }
        // 两次都失败：记诊断并延迟重试（上限 5 次，代际变化即放弃）；
        // traffic/connections/status 命令时还会再补订，不再一失败恒 0。
        let message = lastError?.localizedDescription ?? "未知错误"
        core.appendLog("\(method) 订阅失败：\(message)")
        stateLock.lock()
        var diag = streamDiag[kind.rawValue] ?? StreamDiag()
        diag.failures += 1
        diag.lastError = String(message.prefix(200))
        streamDiag[kind.rawValue] = diag
        let retries = (streamRetryCounts[kind.rawValue] ?? 0) + 1
        streamRetryCounts[kind.rawValue] = retries
        stateLock.unlock()
        if retries <= 5, isCurrentGeneration(gen) {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, self.isCurrentGeneration(gen) else { return }
                await self.subscribeStream(kind, generation: gen)
            }
        }
    }

    /// 记录一条流事件诊断（计数/时间/键名样本），unparsed 由归一化失败处记。
    private func noteStreamEvent(_ kind: StreamKind, count: Int, data: Data?) {
        stateLock.lock()
        var diag = streamDiag[kind.rawValue] ?? StreamDiag()
        diag.batches += 1
        diag.events += count
        diag.lastEventAt = Date()
        if let data, let object = Self.jsonDictionary(from: data) {
            diag.lastKeys = Array(object.keys.sorted().prefix(16))
        }
        streamDiag[kind.rawValue] = diag
        stateLock.unlock()
    }

    private func noteStreamUnparsed(_ kind: StreamKind) {
        stateLock.lock()
        var diag = streamDiag[kind.rawValue] ?? StreamDiag()
        diag.unparsed += 1
        streamDiag[kind.rawValue] = diag
        stateLock.unlock()
    }

    /// 隧道运行中但某流没订上时补订（命令路径调用，防订阅失败后恒 0）。
    private func ensureStream(_ kind: StreamKind) async {
        stateLock.lock()
        let subscribed = streamRequestIDs[kind.rawValue] != nil
            || streamSubscribing.contains(kind.rawValue)
        let running = tunRunning
        let gen = generation
        stateLock.unlock()
        guard running, !subscribed else { return }
        await subscribeStream(kind, generation: gen)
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
            if let object = Self.jsonDictionary(from: snapshot),
               !cacheTraffic(object) {
                noteStreamUnparsed(.traffic)
            }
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
        noteStreamEvent(kind, count: events.count, data: events.last)
        switch kind {
        case .log:
            for event in events {
                guard let object = Self.jsonDictionary(from: event),
                      let text = object["text"] as? String else { continue }
                let level = object["level"] as? String ?? "info"
                core.appendLog("[\(level)] \(text)")
            }
        case .traffic:
            // 逐条归一化、最后一条可解析的生效；形状对不上记 unparsed，
            // 不再静默丢弃后恒显 0 且无从排查。
            var parsedAny = false
            for event in events {
                if let object = Self.jsonDictionary(from: event),
                   cacheTraffic(object) {
                    parsedAny = true
                }
            }
            if !parsedAny, !events.isEmpty { noteStreamUnparsed(.traffic) }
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

    /// 快照形状容错：纯数组 / {connections|data|items|list:[…]} /
    /// {connections:{id:对象}} / {data:{connections:[…]}}。
    /// 真机连接恒 0 时靠 status.streams.connection 的 events/unparsed/
    /// lastKeys 区分无事件与形状对不上。
    private func applyConnectionSnapshot(_ data: Data) {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            noteStreamUnparsed(.connection)
            return
        }
        var list: [[String: Any]] = []
        var totals: [String: Any] = [:]
        func extractList(_ object: [String: Any]) -> [[String: Any]]? {
            for key in ["connections", "data", "items", "list"] {
                if let array = object[key] as? [Any] {
                    return array.compactMap { $0 as? [String: Any] }
                }
                if let dict = object[key] as? [String: Any] {
                    if let nested = extractList(dict) { return nested }
                    // {id: 连接对象} 字典形：值里带 id/host 才认。
                    let values = dict.values.compactMap { $0 as? [String: Any] }
                    if !values.isEmpty,
                       values.contains(where: { Self.connectionID($0) != nil }) {
                        return values
                    }
                }
            }
            return nil
        }
        if let array = raw as? [Any] {
            list = array.compactMap { $0 as? [String: Any] }
        } else if let object = raw as? [String: Any] {
            list = extractList(object) ?? []
            for key in ["uploadTotal", "downloadTotal", "totalUp", "totalDown"] {
                if let value = Self.numberValue(object, keys: [key]) {
                    totals[key] = value
                }
            }
        }
        stateLock.lock()
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = totals
        stateLock.unlock()
        var accepted = 0
        for connection in list where upsertConnection(connection) {
            accepted += 1
        }
        if accepted == 0, !list.isEmpty { noteStreamUnparsed(.connection) }
    }

    /// 增量事件形状容错：{type|kind|event:"opened|closed|counters|ended…",
    /// connection|conn|data|item:{…} | id|ids:[…] | counters:[…]|{id:{…}} |
    /// connections:[…]}，或事件本身就是连接对象。
    private func applyConnectionEvent(_ data: Data) {
        guard let event = Self.jsonDictionary(from: data) else {
            // 事件本身是数组（整表推送）按快照处理。
            applyConnectionSnapshot(data)
            return
        }
        let type = ((event["type"] as? String) ?? (event["kind"] as? String)
            ?? (event["event"] as? String) ?? "").lowercased()
        let nested = (event["connection"] as? [String: Any])
            ?? (event["conn"] as? [String: Any])
            ?? (event["item"] as? [String: Any])
            ?? (event["data"] as? [String: Any]).flatMap {
                Self.connectionID($0) != nil ? $0 : nil
            }

        if type.contains("close") || type.contains("end")
            || type.contains("remove") {
            var ids: [String] = []
            for key in ["ids", "data", "connections"] {
                if let rawIDs = event[key] as? [Any] {
                    for item in rawIDs {
                        if let id = Self.idString(item) {
                            ids.append(id)
                        } else if let object = item as? [String: Any],
                                  let id = Self.connectionID(object) {
                            ids.append(id)
                        }
                    }
                }
            }
            if let id = Self.connectionID(event) { ids.append(id) }
            if let nested, let id = Self.connectionID(nested) { ids.append(id) }
            for id in ids { removeConnection(id: id) }
            if ids.isEmpty { noteStreamUnparsed(.connection) }
            return
        }

        // 批量形：connections/counters 数组或 counters 字典，逐条合并。
        var batch: [[String: Any]] = []
        if let array = (event["connections"] as? [Any])
            ?? (event["counters"] as? [Any]) {
            batch = array.compactMap { $0 as? [String: Any] }
        } else if let dict = event["counters"] as? [String: Any] {
            batch = dict.compactMap { entry in
                guard var object = entry.value as? [String: Any] else { return nil }
                if Self.connectionID(object) == nil { object["id"] = entry.key }
                return object
            }
        }
        if !batch.isEmpty {
            var accepted = 0
            for item in batch where upsertConnection(item, mergeOnly: true) {
                accepted += 1
            }
            if accepted == 0 { noteStreamUnparsed(.connection) }
            return
        }

        if let nested {
            if !upsertConnection(nested, mergeOnly: type.contains("counter")) {
                noteStreamUnparsed(.connection)
            }
            return
        }
        if Self.connectionID(event) != nil {
            // 带 id 的事件（opened/counters/无 type）一律 upsert 合并：
            // counters 先于 opened 到达时先占位，连接数不再恒 0，
            // opened 后到再补齐 host/chains。
            if !upsertConnection(event, mergeOnly: true) {
                noteStreamUnparsed(.connection)
            }
            return
        }
        noteStreamUnparsed(.connection)
    }

    /// 归一化并写入连接表。mergeOnly 时与已有条目合并（counters 不清掉
    /// opened 的 host/chains）；无 id 返回 false 由调用方记 unparsed。
    @discardableResult
    private func upsertConnection(
        _ connection: [String: Any], mergeOnly: Bool = false
    ) -> Bool {
        guard let normalized = Self.normalizeConnection(connection),
              let id = normalized["id"] as? String else { return false }
        stateLock.lock()
        if connectionsByID[id] == nil {
            connectionOrder.append(id)
            connectionsByID[id] = normalized
        } else if mergeOnly, var existing = connectionsByID[id] {
            for (key, value) in normalized { existing[key] = value }
            connectionsByID[id] = existing
        } else {
            connectionsByID[id] = normalized
        }
        // 上限 512：超了淘汰最旧的（连接表只是 UI 缓存，核心才是真相）。
        while connectionOrder.count > CacheLimit.connections {
            let oldest = connectionOrder.removeFirst()
            connectionsByID.removeValue(forKey: oldest)
        }
        stateLock.unlock()
        return true
    }

    /// 连接对象归一化到主 App/Flutter 期望字段：id/host/destinationPort/
    /// network/type/chains/rule/upload/download/start。原字段保留，
    /// 归一字段覆盖同名键；metadata 嵌套（mihomo 形）一并展开识别。
    private static func normalizeConnection(
        _ connection: [String: Any]
    ) -> [String: Any]? {
        guard let id = connectionID(connection) else { return nil }
        let metadata = connection["metadata"] as? [String: Any] ?? [:]
        func text(_ keys: [String]) -> String? {
            for key in keys {
                for source in [connection, metadata] {
                    if let value = source[key] as? String, !value.isEmpty {
                        return value
                    }
                    if let value = source[key] as? NSNumber,
                       CFGetTypeID(value) != CFBooleanGetTypeID() {
                        return value.stringValue
                    }
                }
            }
            return nil
        }
        var result = connection
        result["id"] = id
        if let host = text(["host", "destinationHost", "destinationIP",
                            "destination", "dst", "remoteAddress", "address"]) {
            result["host"] = host
        }
        if let port = text(["destinationPort", "dstPort", "port",
                            "remotePort"]) {
            result["destinationPort"] = port
        }
        if let network = text(["network", "protocol", "transport"]) {
            result["network"] = network
        }
        if let type = text(["type", "connType", "inboundType"]) {
            result["type"] = type
        }
        // chains：字符串数组 / 对象数组 [{name}] / 单字符串。
        if let array = connection["chains"] as? [Any] {
            result["chains"] = array.compactMap { item -> String? in
                if let name = item as? String { return name }
                if let object = item as? [String: Any] {
                    return object["name"] as? String
                }
                return nil
            }
        } else if let chain = text(["chain", "proxy", "outbound"]) {
            result["chains"] = [chain]
        }
        // rule：字符串 / {type,payload} / rulePayload 分开给。
        if let rule = connection["rule"] as? [String: Any] {
            let ruleType = rule["type"] as? String ?? ""
            let payload = (rule["payload"] as? String)
                ?? text(["rulePayload"]) ?? ""
            result["rule"] = payload.isEmpty ? ruleType
                : (ruleType.isEmpty ? payload : "\(ruleType),\(payload)")
        } else if let rule = text(["rule"]) {
            if let payload = text(["rulePayload"]), !payload.isEmpty,
               !rule.contains(payload) {
                result["rule"] = "\(rule),\(payload)"
            } else {
                result["rule"] = rule
            }
        }
        if let upload = numberValue(connection,
                                    keys: ["upload", "up", "uploadTotal",
                                           "tx", "sent"]) {
            result["upload"] = upload
        }
        if let download = numberValue(connection,
                                      keys: ["download", "down",
                                             "downloadTotal", "rx", "received"]) {
            result["download"] = download
        }
        if let start = text(["start", "startTime", "createdAt", "openedAt"]) {
            result["start"] = start
        }
        return result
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
    //   {"cmd":"settings","ipv6":true,"lan":false,"sniff":false,"logLevel":"warning",…}
    //                                                     mtu/workerThreads/excluded* 不走此通道，
    //                                                     经 providerConfiguration 启动带入（见类头）
    //                                                     逐项热应用；未知/失败项进 warnings 跳过，
    //                                                     回 {settings,confirmed,applied,warnings?}
    // 响应 JSON：字段平铺顶层 {"ok":true,…}，错误 {"ok":false,"error":"…"}。

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        // 必回非空 JSON：主 App 的「扩展返回了无法识别的数据」只在响应
        // 为空/非 JSON 对象时出现（mode 分支本身回 {ok,mode} 平铺）。
        // 这里兜底保证 completionHandler 恰好被调用一次且带合法 JSON，
        // 任何异常都转成 {ok:false,error}，不让系统回 nil 冒充坏数据。
        guard let completionHandler else {
            Task { _ = await handleCommand(messageData) }
            return
        }
        Task {
            let response = await handleCommand(messageData)
            completionHandler(response.isEmpty
                ? Self.response(ok: false, error: "扩展内部错误：空响应")
                : response)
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
                // 状态被轮询时顺带补订没订上的流（异步，不拖慢响应）。
                Task { [weak self] in
                    await self?.ensureStream(.traffic)
                    await self?.ensureStream(.connection)
                }
                return Self.response(ok: true, result: statusObject())
            case "traffic":
                // 补订异步进行，不让订阅重试拖住流量响应（主 App 5s 超时）。
                Task { [weak self] in await self?.ensureStream(.traffic) }
                stateLock.lock()
                let traffic = latestTraffic
                stateLock.unlock()
                var result = traffic ?? Self.zeroTraffic
                // 诊断随行：恒 0 时主 App/Flutter 可直接看到订阅与事件状态。
                stateLock.lock()
                let diag = streamDiag[StreamKind.traffic.rawValue] ?? StreamDiag()
                let subscribed = streamRequestIDs[StreamKind.traffic.rawValue] != nil
                stateLock.unlock()
                result["subscribed"] = subscribed
                result["events"] = diag.events
                result["unparsed"] = diag.unparsed
                return Self.response(ok: true, result: result)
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
            case "mode", "setMode", "getMode":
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

    /// mode 命令：无参查询 / 带参热切换，统一回 {ok,mode,seq?,confirmed}
    /// （ok 由 handleCommand 平铺）。请求容错：mode 可在顶层或
    /// settings.mode，大小写不敏感，rules 按 rule 收。
    private func handleMode(_ request: [String: Any]) async throws -> [String: Any] {
        let nested = Self.jsonDictionary(request["settings"])
        let rawMode = (request["mode"] as? String)
            ?? (nested?["mode"] as? String)
        guard let rawMode, !rawMode.isEmpty else {
            // 无参 = 查询：优先核心 config.general 真值，失败用缓存。
            if let general = await fetchGeneral(),
               let mode = Self.modeFromGeneral(general) {
                return ["mode": mode, "confirmed": true]
            }
            if let mode = currentModeSnapshot() {
                return ["mode": mode, "confirmed": false]
            }
            throw CommandError("当前模式未知（核心未就绪）")
        }
        var mode = rawMode.lowercased().trimmingCharacters(in: .whitespaces)
        if mode == "rules" { mode = "rule" }
        guard Self.validModes.contains(mode) else {
            throw CommandError("mode 只支持 rule/global/direct，收到：\(rawMode)")
        }
        core.appendLog("mode 切换请求：\(mode)")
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
        // 回读核心真值确认；读不到标 confirmed=false，不假装已确认，
        // 但仍回 {ok,mode}，主 App 不会再拿到无法识别的数据。
        if let general = await fetchGeneral(),
           let actual = Self.modeFromGeneral(general) {
            result["mode"] = actual
            result["confirmed"] = actual == mode
            stateLock.lock()
            currentMode = actual
            stateLock.unlock()
        } else {
            result["confirmed"] = false
        }
        core.appendLog("mode 切换完成：\(result["mode"] ?? mode)"
            + " confirmed=\(result["confirmed"] ?? false)")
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
        // logLevel 热改后重订 log.watch：订阅级别是订阅时定的，不重订则
        // 改到 warning 后扩展仍按旧级别收日志，降载落不了地。
        if applied.contains("logLevel"),
           let rawLevel = fields["logLevel"] as? String {
            let newLevel = rawLevel.lowercased()
            stateLock.lock()
            let changed = currentLogLevel != newLevel
            currentLogLevel = newLevel
            let gen = generation
            let oldLogStream = streamRequestIDs[StreamKind.log.rawValue]
            if changed { streamRequestIDs.removeValue(forKey: StreamKind.log.rawValue) }
            stateLock.unlock()
            if changed {
                if let oldLogStream { core.cancelStream(requestID: oldLogStream) }
                await subscribeStream(.log, generation: gen)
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
            case "mtu", "workerThreads", "excludedRoutes", "excludedDomains",
                 "dnsMode":
                // 启动期参数：MTU 要重下 NE 设置+tun，worker 是 concord_start
                // 参数，排除项要重建路由/规则，热改不了，明说须重启隧道。
                skipped.append("settings.\(key) 只在启动时经 providerConfiguration 生效，改后重启隧道")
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
            "mtu": currentMTU,
            "workerThreadsRequested": requestedWorkerThreads,
            "logLevel": currentLogLevel,
            "excludedRouteCount": currentExcludedRoutes.count,
            "excludedDomainCount": currentExcludedDomainCount,
            "connections": connectionOrder.count,
        ]
        // worker 实际值以核心首次启动记录为准（进程复用时与请求可不同）。
        if let effective = core.startedWorkerThreads {
            status["workerThreads"] = effective
        }
        status["dnsMode"] = currentDNSMode
        if let dnsEnhancedMode {
            status["dnsEnhancedMode"] = dnsEnhancedMode
        }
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
        if let appliedReport = appliedReport {
            // 编码结果缓存（appliedReport 变化时 didSet 清缓存），
            // status 高频轮询不再每次重编码整份报告。
            if cachedConfigReportObject == nil,
               let data = try? JSONEncoder().encode(appliedReport) {
                cachedConfigReportObject = Self.jsonDictionary(from: data)
            }
            if let object = cachedConfigReportObject {
                status["configReport"] = object
            }
            status["configSummary"] = appliedReport.summary
        }
        if let startedAt {
            if let startedAtText { status["startedAt"] = startedAtText }
            status["uptimeSeconds"] = Int(Date().timeIntervalSince(startedAt))
        }
        if let engineStatus {
            status["engine"] = engineStatus
        }
        if let latestTraffic {
            status["traffic"] = latestTraffic
        }
        // 流诊断：流量/连接恒 0 时区分订阅失败/无事件/形状对不上。
        var streams: [String: Any] = [:]
        for kind in StreamKind.allCases {
            let diag = streamDiag[kind.rawValue] ?? StreamDiag()
            var entry: [String: Any] = [
                "subscribed": streamRequestIDs[kind.rawValue] != nil,
                "batches": diag.batches,
                "events": diag.events,
                "unparsed": diag.unparsed,
                "failures": diag.failures,
                "lastKeys": diag.lastKeys,
            ]
            if let lastEventAt = diag.lastEventAt {
                entry["lastEventAt"] = ISO8601DateFormatter().string(from: lastEventAt)
                entry["lastEventAgeSeconds"] = Int(Date().timeIntervalSince(lastEventAt))
            }
            if let lastError = diag.lastError {
                entry["lastError"] = lastError
            }
            streams[kind.rawValue] = entry
        }
        status["streams"] = streams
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

    /// traffic 归一化：文档口径 {up,down,totalUp,totalDown}，但真机恒 0
    /// 说明实际形状可能有出入（嵌套 traffic/data、别名字段、数字字符串、
    /// up:{rate,total} 分方向对象），全部容错归一到四字段。返回是否解析到
    /// 任一字段；解析不到由调用方记 unparsed 诊断（status.streams）。
    @discardableResult
    private func cacheTraffic(_ traffic: [String: Any]) -> Bool {
        guard let normalized = Self.normalizeTraffic(traffic) else { return false }
        stateLock.lock()
        // 与旧缓存合并：某批只带速率或只带总量时不把另一半清零。
        var merged = latestTraffic ?? [:]
        for (key, value) in normalized { merged[key] = value }
        latestTraffic = merged
        stateLock.unlock()
        return true
    }

    private static func normalizeTraffic(
        _ object: [String: Any]
    ) -> [String: NSNumber]? {
        // 嵌套包装 {traffic:{…}} / {data:{…}} / {result:{…}} 先解一层。
        var body = object
        for key in ["traffic", "data", "result", "value"] {
            if let nested = body[key] as? [String: Any],
               numberValue(nested, keys: ["up", "down", "upload", "download",
                                          "totalUp", "totalDown"]) != nil
                   || nested["up"] is [String: Any]
                   || nested["down"] is [String: Any] {
                body = nested
                break
            }
        }
        var result: [String: NSNumber] = [:]
        if let value = numberValue(body, keys: ["up", "upRate", "upload",
                                                "uploadSpeed", "upSpeed", "tx"]) {
            result["up"] = value
        }
        if let value = numberValue(body, keys: ["down", "downRate", "download",
                                                "downloadSpeed", "downSpeed", "rx"]) {
            result["down"] = value
        }
        if let value = numberValue(body, keys: ["totalUp", "upTotal",
                                                "uploadTotal", "totalUpload",
                                                "upBytes", "uploadBytes"]) {
            result["totalUp"] = value
        }
        if let value = numberValue(body, keys: ["totalDown", "downTotal",
                                                "downloadTotal", "totalDownload",
                                                "downBytes", "downloadBytes"]) {
            result["totalDown"] = value
        }
        // 分方向对象 {up:{rate,total}, down:{rate,total}}。
        for (direction, rateKey, totalKey) in
            [("up", "up", "totalUp"), ("down", "down", "totalDown")] {
            if let nested = body[direction] as? [String: Any] {
                if result[rateKey] == nil,
                   let value = numberValue(nested, keys: ["rate", "speed", "value"]) {
                    result[rateKey] = value
                }
                if result[totalKey] == nil,
                   let value = numberValue(nested, keys: ["total", "bytes", "cumulative"]) {
                    result[totalKey] = value
                }
            }
        }
        return result.isEmpty ? nil : result
    }

    /// 数字字段容错：NSNumber 或数字字符串，非布尔。
    private static func numberValue(
        _ object: [String: Any], keys: [String]
    ) -> NSNumber? {
        for key in keys {
            guard let raw = object[key] else { continue }
            if let number = raw as? NSNumber,
               CFGetTypeID(number) != CFBooleanGetTypeID() {
                return NSNumber(value: number.int64Value)
            }
            if let text = raw as? String,
               let value = Int64(text.trimmingCharacters(in: .whitespaces)) {
                return NSNumber(value: value)
            }
        }
        return nil
    }

    // MARK: 性能/排除参数解析（providerConfiguration，非法回默认/跳过并记诊断）

    /// 整数解析：NSNumber（非布尔）或数字字符串（Flutter 侧传参容错）。
    private static func perfIntValue(_ value: Any?) -> Int? {
        if let text = value as? String {
            return Int(text.trimmingCharacters(in: .whitespaces))
        }
        return intValue(value)
    }

    private static func resolveMTU(_ raw: Any?) -> (mtu: Int, note: String?) {
        guard let raw else { return (TunnelNet.defaultMTU, nil) }
        guard let value = perfIntValue(raw) else {
            return (TunnelNet.defaultMTU,
                    "mtu 不是整数，已回默认 \(TunnelNet.defaultMTU)")
        }
        guard TunnelNet.allowedMTUs.contains(value) else {
            return (TunnelNet.defaultMTU,
                    "mtu=\(value) 不在可选 1280/1400/1500 内，已回默认 \(TunnelNet.defaultMTU)")
        }
        return (value, nil)
    }

    /// worker 解析：未传/0 = 自动（核数封顶 4、下限 2，IO 密集时单核也
    /// 需要第二线程等网络）；1–4 显式；>4 钳到 4。内存上限不随之放大，
    /// 仍 44MiB 看门狗，worker 多了靠缓冲池收缩兜底，防 50MB 杀线。
    private static func resolveWorkerThreads(
        _ raw: Any?
    ) -> (threads: Int, source: String, note: String?) {
        let auto = 2 // 核心 iOS 调优默认；显式设置仍可到上限，真机 A/B 前不自动放大
        guard let raw else { return (auto, "自动按核数封顶 \(TunnelNet.maxWorkerThreads)", nil) }
        guard let value = perfIntValue(raw) else {
            return (auto, "自动", "workerThreads 不是整数，已按自动 \(auto) 处理")
        }
        if value == 0 { return (auto, "自动按核数封顶 \(TunnelNet.maxWorkerThreads)", nil) }
        if value < 0 {
            return (auto, "自动", "workerThreads=\(value) 不合法，已按自动 \(auto) 处理")
        }
        if value > TunnelNet.maxWorkerThreads {
            return (TunnelNet.maxWorkerThreads, "显式设置钳制",
                    "workerThreads=\(value) 超上限，已钳到 \(TunnelNet.maxWorkerThreads)（扩展内存约 50MB）")
        }
        return (value, "显式设置", nil)
    }

    private static func resolveLogLevel(_ raw: Any?) -> (level: String, note: String?) {
        guard let raw else { return (TunnelNet.defaultLogLevel, nil) }
        guard let text = raw as? String,
              TunnelNet.validLogLevels.contains(text.lowercased()) else {
            return (TunnelNet.defaultLogLevel,
                    "logLevel 不合法，已回默认 \(TunnelNet.defaultLogLevel)")
        }
        return (text.lowercased(), nil)
    }

    /// 字符串数组解析：接受 [String]，单个 String 按一条处理（容错）。
    private static func stringList(
        _ raw: Any?, key: String
    ) -> (items: [String], note: String?) {
        guard let raw else { return ([], nil) }
        if let single = raw as? String { return ([single], nil) }
        guard let array = raw as? [Any] else {
            return ([], "\(key) 不是字符串数组，已忽略")
        }
        var items: [String] = []
        var invalid = 0
        for element in array {
            if let text = element as? String {
                items.append(text)
            } else {
                invalid += 1
            }
        }
        return (items, invalid > 0 ? "\(key) 有 \(invalid) 条非字符串，已跳过" : nil)
    }

    /// excludedRoutes 解析：CIDR（裸 IP 按主机路由），规范化为网络地址。
    /// 非法、超上限、覆盖隧道地址/DNS/fake-ip 段的条目跳过并汇总诊断——
    /// 把 172.19.0.0/30 或 fake-ip 段排除会让隧道/DNS 自己绕出去，必须拦。
    private static func parseExcludedRoutes(
        _ raw: Any?
    ) -> (routes: [ExcludedRoute], note: String?) {
        let listed = stringList(raw, key: "excludedRoutes")
        var notes: [String] = []
        if let note = listed.note { notes.append(note) }
        let protected: [(label: String, bytes: [UInt8], isIPv6: Bool)] = [
            ("隧道 IPv4 地址", [172, 19, 0, 1], false),
            ("隧道 IPv4 DNS", [172, 19, 0, 2], false),
            ("fake-ip 段", [198, 18, 0, 1], false),
        ] + ["fdfe:dcba:9876::1", "fdfe:dcba:9876::2"].compactMap { text in
            parseCIDR(text + "/128").map {
                (label: "隧道 IPv6 地址/DNS", bytes: $0.bytes, isIPv6: true)
            }
        }
        var routes: [ExcludedRoute] = []
        var skipped: [String] = []
        for item in listed.items {
            let text = item.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard routes.count < TunnelNet.maxExcludedEntries else {
                skipped.append("\(text)（超 \(TunnelNet.maxExcludedEntries) 条上限）")
                continue
            }
            guard let route = parseCIDR(text) else {
                skipped.append("\(text)（不是合法 CIDR）")
                continue
            }
            if let hit = protected.first(where: {
                $0.isIPv6 == route.isIPv6 && routeContains(route, bytes: $0.bytes)
            }) {
                skipped.append("\(text)（覆盖\(hit.label)，排除会断隧道/DNS）")
                continue
            }
            if !routes.contains(where: {
                $0.isIPv6 == route.isIPv6 && $0.bytes == route.bytes
                    && $0.prefixLength == route.prefixLength
            }) {
                routes.append(route)
            }
        }
        if !skipped.isEmpty {
            notes.append("excludedRoutes 跳过 \(skipped.count) 条："
                + skipped.prefix(3).joined(separator: "；")
                + (skipped.count > 3 ? "；其余略" : ""))
        }
        return (routes, notes.isEmpty ? nil : notes.joined(separator: "；"))
    }

    /// excludedDomains 解析：纯域名（可带 *. 前缀，剥掉），语义为后缀
    /// 匹配（含子域名）。IP 不收（走 excludedRoutes），非法条目跳过记诊断。
    private static func parseExcludedDomains(
        _ raw: Any?
    ) -> (domains: [String], note: String?) {
        let listed = stringList(raw, key: "excludedDomains")
        var notes: [String] = []
        if let note = listed.note { notes.append(note) }
        var domains: [String] = []
        var skipped: [String] = []
        for item in listed.items {
            var text = item.trimmingCharacters(in: .whitespaces).lowercased()
            if text.hasPrefix("*.") { text = String(text.dropFirst(2)) }
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if text.isEmpty { continue }
            guard domains.count < TunnelNet.maxExcludedEntries else {
                skipped.append("\(item)（超 \(TunnelNet.maxExcludedEntries) 条上限）")
                continue
            }
            let labels = text.split(separator: ".", omittingEmptySubsequences: false)
            let valid = text.count <= 253 && !labels.isEmpty && labels.allSatisfy { label in
                !label.isEmpty && label.count <= 63
                    && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.allSatisfy {
                        $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-")
                    }
            } && !labels.allSatisfy { $0.allSatisfy { $0.isNumber } }
            guard valid else {
                skipped.append("\(item)（不是合法域名，IP 请用 excludedRoutes）")
                continue
            }
            if !domains.contains(text) { domains.append(text) }
        }
        if !skipped.isEmpty {
            notes.append("excludedDomains 跳过 \(skipped.count) 条："
                + skipped.prefix(3).joined(separator: "；")
                + (skipped.count > 3 ? "；其余略" : ""))
        }
        return (domains, notes.isEmpty ? nil : notes.joined(separator: "；"))
    }

    /// CIDR 解析与规范化（主机位清零）。裸 IP 按 /32 或 /128。
    private static func parseCIDR(_ text: String) -> ExcludedRoute? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let addressText = String(parts[0])
        var prefix: Int?
        if parts.count == 2 {
            let prefixText = String(parts[1])
            guard !prefixText.isEmpty,
                  prefixText.allSatisfy({ $0.isNumber }),
                  let value = Int(prefixText) else { return nil }
            prefix = value
        }
        if addressText.contains(":") {
            var addr = in6_addr()
            let ok = addressText.withCString { cString in
                withUnsafeMutablePointer(to: &addr) {
                    inet_pton(AF_INET6, cString, UnsafeMutableRawPointer($0))
                }
            }
            guard ok == 1 else { return nil }
            let resolvedPrefix = prefix ?? 128
            guard (0...128).contains(resolvedPrefix) else { return nil }
            var bytes = withUnsafeBytes(of: addr) { Array($0) }
            guard bytes.count == 16 else { return nil }
            bytes = maskedBytes(bytes, prefixLength: resolvedPrefix)
            var normalized = in6_addr()
            withUnsafeMutableBytes(of: &normalized) { $0.copyBytes(from: bytes) }
            var buffer = [CChar](repeating: 0, count: 64)
            let rendered = inet_ntop(AF_INET6, &normalized, &buffer,
                                     socklen_t(buffer.count))
            guard rendered != nil else { return nil }
            return ExcludedRoute(isIPv6: true, address: String(cString: buffer),
                                 prefixLength: resolvedPrefix, bytes: bytes,
                                 original: text)
        }
        let octets = addressText.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var bytes: [UInt8] = []
        for octet in octets {
            guard !octet.isEmpty, octet.count <= 3,
                  octet.allSatisfy({ $0.isNumber }),
                  let value = UInt8(octet) else { return nil }
            bytes.append(value)
        }
        let resolvedPrefix = prefix ?? 32
        guard (0...32).contains(resolvedPrefix) else { return nil }
        bytes = maskedBytes(bytes, prefixLength: resolvedPrefix)
        return ExcludedRoute(
            isIPv6: false,
            address: bytes.map { String($0) }.joined(separator: "."),
            prefixLength: resolvedPrefix, bytes: bytes, original: text)
    }

    private static func maskedBytes(_ bytes: [UInt8], prefixLength: Int) -> [UInt8] {
        bytes.enumerated().map { index, byte in
            let bits = prefixLength - index * 8
            if bits >= 8 { return byte }
            if bits <= 0 { return 0 }
            return byte & UInt8((0xFF << (8 - bits)) & 0xFF)
        }
    }

    private static func routeContains(_ route: ExcludedRoute, bytes: [UInt8]) -> Bool {
        guard route.bytes.count == bytes.count else { return false }
        return maskedBytes(bytes, prefixLength: route.prefixLength) == route.bytes
    }

    private static func ipv4SubnetMask(prefixLength: Int) -> String {
        maskedBytes([255, 255, 255, 255], prefixLength: prefixLength)
            .map { String($0) }.joined(separator: ".")
    }

    /// 把排除域名注入为 rules 最前的 DOMAIN-SUFFIX,…,DIRECT。
    /// 块风格 rules: 后插入行；flow 风格 rules: […] 在括号内前置带引号
    /// 条目（规则内含逗号，flow 里必须引号）；无 rules 段则文末新建。
    /// rules 值是无法识别的标量时不注入并记诊断，不冒险改坏 YAML。
    private static func injectExcludedDomainRules(
        yaml: String, domains: [String]
    ) -> (yaml: String, note: String?) {
        let ruleTexts = domains.map { "DOMAIN-SUFFIX,\($0),DIRECT" }
        var lines = yaml.components(separatedBy: "\n")
        for index in lines.indices {
            let line = lines[index]
            guard line.hasPrefix("rules:") else { continue }
            let rest = line.dropFirst("rules:".count)
                .trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                lines.insert(contentsOf: ruleTexts.map { "  - \($0)" },
                             at: index + 1)
                return (lines.joined(separator: "\n"),
                        "excludedDomains 已注入 \(ruleTexts.count) 条 DIRECT 规则（rules 最前）")
            }
            if rest.hasPrefix("[") {
                let inner = rest.dropFirst().trimmingCharacters(in: .whitespaces)
                let quoted = ruleTexts.map { "'\($0)'" }.joined(separator: ", ")
                if inner == "]" {
                    lines[index] = "rules: [\(quoted)]"
                } else {
                    lines[index] = "rules: [\(quoted), " + String(rest.dropFirst())
                }
                return (lines.joined(separator: "\n"),
                        "excludedDomains 已注入 \(ruleTexts.count) 条 DIRECT 规则（flow rules 最前）")
            }
            return (yaml, "excludedDomains 未注入：rules 段写法无法识别（\(rest.prefix(40))），请改块风格 rules")
        }
        // 无 rules 段：文末新建（文档结束标记 ... 之前）。
        var insertAt = lines.count
        for index in lines.indices.reversed() {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed == "..." { insertAt = index }
            break
        }
        lines.insert(contentsOf: ["rules:"] + ruleTexts.map { "  - \($0)" },
                     at: insertAt)
        return (lines.joined(separator: "\n"),
                "excludedDomains 已注入 \(ruleTexts.count) 条 DIRECT 规则（新建 rules 段）")
    }

    /// 扫描订阅 YAML 的 dns.enhanced-mode（块/flow 两种写法），只诊断不改写。
    private static func scanDNSEnhancedMode(_ yaml: String) -> String? {
        var inDNS = false
        var dnsDisabled = false
        for line in yaml.components(separatedBy: "\n") {
            if line.hasPrefix("dns:") {
                inDNS = true
                let rest = String(line.dropFirst("dns:".count))
                if let mode = flowValue(in: rest, key: "enhanced-mode") {
                    return mode
                }
                if flowValue(in: rest, key: "enable") == "false" {
                    dnsDisabled = true
                }
                continue
            }
            guard inDNS else { continue }
            if let first = line.first, first != " ", first != "\t" {
                break // 下一个顶层段，dns 段结束
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("enhanced-mode:") {
                let value = trimmed.dropFirst("enhanced-mode:".count)
                    .split(separator: "#").first.map(String.init) ?? ""
                let mode = value.trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    .lowercased()
                return mode.isEmpty ? nil : mode
            }
            if trimmed.hasPrefix("enable:"),
               trimmed.dropFirst("enable:".count)
                   .trimmingCharacters(in: .whitespaces).lowercased() == "false" {
                dnsDisabled = true
            }
        }
        return dnsDisabled ? "disabled" : nil
    }

    /// flow 映射里取 key 的标量值（dns: {enhanced-mode: fake-ip}）。
    private static func flowValue(in text: String, key: String) -> String? {
        guard let range = text.range(of: key + ":") else { return nil }
        let tail = text[range.upperBound...]
        let value = tail.split(whereSeparator: { $0 == "," || $0 == "}" })
            .first.map(String.init) ?? ""
        let cleaned = value.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        return cleaned.isEmpty ? nil : cleaned
    }

    /// dnsMode 解析：fake-ip（默认）/ redir-host / off（不覆盖订阅）。
    private static func resolveDNSMode(_ raw: Any?) -> (mode: String, note: String?) {
        guard let raw else { return ("fake-ip", nil) }
        guard let text = raw as? String,
              ["fake-ip", "redir-host", "off"].contains(text.lowercased()) else {
            return ("fake-ip", "dnsMode 不合法，已回默认 fake-ip")
        }
        return (text.lowercased(), nil)
    }

    /// DNS 防泄漏改写（mode 为 fake-ip/redir-host 时调用，off 不进这里）。
    ///
    /// 做什么：enable/enhanced-mode 定版；respect-rules=true 让远程
    /// nameserver 的解析流量跟路由规则走（境外上游经代理组出去，不从
    /// 物理网络直连境外 DNS 暴露真实 IP/跨区）；direct-nameserver 分流
    /// 国内直连域名到国内 DoH；proxy-server-nameserver/default-nameserver
    /// 只补缺失（节点域名与 DoH 域名引导解析，必然直连国内，只暴露节点
    /// 域名本身）；fake-ip 时补 fake-ip-range/filter 缺失项。
    /// 不做什么：订阅已有的 nameserver、nameserver-policy、fake-ip-filter、
    /// fallback 等一律保留不覆盖（机场分流策略是配置真相，清洗也不删，
    /// 见 ConfigSanitizer dns 段只删 listen）。ipv6Setting 非 nil 时同步
    /// dns.ipv6：关 IPv6 时不回 AAAA 拦泄漏，但 NE 的 v6 默认路由保留，
    /// v6 字面量流量仍进隧道不绕物理网络（二选一取此，不关路由）。
    /// 注入字段若被核心拒绝，调用方以改写前 YAML 走 aggressive 降级。
    private static func applyDNSMode(
        yaml: String, mode: String, ipv6Setting: Bool?
    ) -> (yaml: String, note: String) {
        var scalars: [(key: String, value: String)] = [
            ("enable", "true"),
            ("enhanced-mode", mode),
            ("respect-rules", "true"),
        ]
        if let ipv6Setting {
            scalars.append(("ipv6", ipv6Setting ? "true" : "false"))
        }
        var fillScalars: [(key: String, value: String)] = []
        var fillLists: [(key: String, items: [String])] = [
            ("nameserver", ["https://1.1.1.1/dns-query",
                            "https://8.8.8.8/dns-query"]),
            ("direct-nameserver", ["https://dns.alidns.com/dns-query",
                                   "https://doh.pub/dns-query"]),
            ("proxy-server-nameserver", ["https://dns.alidns.com/dns-query",
                                         "https://doh.pub/dns-query"]),
            ("default-nameserver", ["223.5.5.5", "119.29.29.29"]),
        ]
        if mode == "fake-ip" {
            fillScalars.append(("fake-ip-range", "198.18.0.1/16"))
            fillLists.append(("fake-ip-filter", ["*.lan", "*.local"]))
        }

        var lines = yaml.components(separatedBy: "\n")
        guard let dnsIndex = lines.firstIndex(where: { $0.hasPrefix("dns:") }) else {
            // 无 dns 段：文末新建完整段（文档结束标记 ... 之前）。
            var block = ["dns:"]
            for field in scalars + fillScalars {
                block.append("  \(field.key): \(field.value)")
            }
            for list in fillLists {
                block.append("  \(list.key):")
                for item in list.items { block.append("    - '\(item)'") }
            }
            var insertAt = lines.count
            for index in lines.indices.reversed() {
                let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                if trimmed == "..." { insertAt = index }
                break
            }
            lines.insert(contentsOf: block, at: insertAt)
            return (lines.joined(separator: "\n"),
                    "DNS 改写（\(mode)）：订阅无 dns 段，已新建（劫持+respect-rules"
                    + "+国内分流上游）")
        }

        // dns 段范围：到下一个顶层键为止。
        var sectionEnd = lines.count
        for index in (dnsIndex + 1)..<lines.count {
            let line = lines[index]
            if let first = line.first, first != " ", first != "\t",
               !line.hasPrefix("#") {
                sectionEnd = index
                break
            }
        }
        let rest = lines[dnsIndex].dropFirst("dns:".count)
            .trimmingCharacters(in: .whitespaces)
        var changes: [String] = []
        var preserved: [String] = []

        if rest.hasPrefix("{") {
            // flow 风格 dns: {…}（单行或多行）：正则改标量、缺失字段插入。
            var sectionText = lines[dnsIndex..<sectionEnd].joined(separator: "\n")
            for key in ["nameserver", "nameserver-policy", "fake-ip-filter"]
            where flowHasKey(sectionText, key: key) {
                preserved.append(key)
            }
            var insertions: [String] = []
            for field in scalars {
                if flowHasKey(sectionText, key: field.key) {
                    let replaced = flowReplaceScalar(
                        sectionText, key: field.key, value: field.value)
                    if replaced != sectionText {
                        sectionText = replaced
                        changes.append("\(field.key)=\(field.value)")
                    }
                } else {
                    insertions.append("\(field.key): \(field.value)")
                    changes.append("补 \(field.key)")
                }
            }
            for field in fillScalars where !flowHasKey(sectionText, key: field.key) {
                insertions.append("\(field.key): \(field.value)")
                changes.append("补 \(field.key)")
            }
            for list in fillLists where !flowHasKey(sectionText, key: list.key) {
                let items = list.items.map { "'\($0)'" }.joined(separator: ", ")
                insertions.append("\(list.key): [\(items)]")
                changes.append("补 \(list.key)")
            }
            if !insertions.isEmpty {
                if let close = sectionText.lastIndex(of: "}") {
                    let inner = sectionText[..<close]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let separator = inner.hasSuffix("{") ? "" : ", "
                    sectionText.insert(
                        contentsOf: separator + insertions.joined(separator: ", "),
                        at: close)
                } else {
                    return (yaml, "DNS 改写（\(mode)）未做：dns flow 段无闭合括号，"
                        + "保留订阅原样")
                }
            }
            lines.replaceSubrange(dnsIndex..<sectionEnd,
                                  with: sectionText.components(separatedBy: "\n"))
        } else if !rest.isEmpty, !rest.hasPrefix("#") {
            // dns: *anchor 之类引用/标量：不冒险改写，明说。
            return (yaml, "DNS 改写（\(mode)）未做：dns 段是引用/标量写法"
                + "（\(rest.prefix(40))），保留订阅原样")
        } else {
            // 块风格：找直接子键（最小缩进层），改值/补缺失。
            func childKey(_ line: String) -> (indent: Int, key: String, value: String)? {
                let indent = line.prefix(while: { $0 == " " }).count
                guard indent > 0 else { return nil }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("-"), !trimmed.hasPrefix("#"),
                      let colon = trimmed.firstIndex(of: ":") else { return nil }
                let key = String(trimmed[..<colon])
                guard !key.isEmpty,
                      key.allSatisfy({ $0.isASCII
                          && ($0.isLowercase || $0.isNumber || $0 == "-") })
                else { return nil }
                let value = trimmed[trimmed.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
                return (indent, key, value)
            }
            var childIndent = 2
            for index in (dnsIndex + 1)..<sectionEnd {
                if let parsed = childKey(lines[index]) {
                    childIndent = parsed.indent
                    break
                }
            }
            var present: [String: Int] = [:]
            for index in (dnsIndex + 1)..<sectionEnd {
                if let parsed = childKey(lines[index]),
                   parsed.indent == childIndent, present[parsed.key] == nil {
                    present[parsed.key] = index
                }
            }
            for key in ["nameserver", "nameserver-policy", "fake-ip-filter"]
            where present[key] != nil {
                preserved.append(key)
            }
            let pad = String(repeating: " ", count: childIndent)
            var insertions: [String] = []
            for field in scalars {
                if let index = present[field.key] {
                    let current = childKey(lines[index])?.value
                        .split(separator: "#").first.map(String.init) ?? ""
                    let normalized = current.trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                        .lowercased()
                    if normalized != field.value {
                        lines[index] = "\(pad)\(field.key): \(field.value)"
                        changes.append("\(field.key)=\(field.value)")
                    }
                } else {
                    insertions.append("\(pad)\(field.key): \(field.value)")
                    changes.append("补 \(field.key)")
                }
            }
            for field in fillScalars where present[field.key] == nil {
                insertions.append("\(pad)\(field.key): \(field.value)")
                changes.append("补 \(field.key)")
            }
            for list in fillLists where present[list.key] == nil {
                insertions.append("\(pad)\(list.key):")
                for item in list.items {
                    insertions.append("\(pad)  - '\(item)'")
                }
                changes.append("补 \(list.key)")
            }
            if !insertions.isEmpty {
                lines.insert(contentsOf: insertions, at: dnsIndex + 1)
            }
        }

        var note = "DNS 改写（\(mode)）："
            + (changes.isEmpty ? "订阅 dns 已符合，未改动"
               : changes.joined(separator: "、"))
        if !preserved.isEmpty {
            note += "；订阅已有 \(preserved.joined(separator: "/")) 保留不覆盖"
        }
        return (lines.joined(separator: "\n"), note)
    }

    /// flow 映射里是否有 key（词边界匹配，nameserver 不误命中
    /// direct-nameserver / nameserver-policy）。
    private static func flowHasKey(_ text: String, key: String) -> Bool {
        let pattern = "(?<![A-Za-z-])" + NSRegularExpression.escapedPattern(for: key)
            + "\\s*:"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// flow 映射里把 key 的标量值替换为 value（只换第一处）。
    private static func flowReplaceScalar(
        _ text: String, key: String, value: String
    ) -> String {
        let pattern = "((?<![A-Za-z-])"
            + NSRegularExpression.escapedPattern(for: key) + "\\s*:\\s*)[^,}]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let whole = Range(match.range, in: text),
              let head = Range(match.range(at: 1), in: text) else {
            return text
        }
        return text.replacingCharacters(in: whole, with: String(text[head]) + value)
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
        for key in ["id", "connectionId", "connId", "uuid", "key"] {
            if let id = idString(connection[key]) { return id }
        }
        return nil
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
