import CoreFoundation
import Darwin
import Foundation
import Network
import NetworkExtension
import os

/// FlClash iOS Packet Tunnel 扩展。
///
/// 架构约定（与主 App 对齐）：
/// - 主 App app.ursamajor7300.green9845，扩展 app.ursamajor7300.green9845.tunnel。
/// - 不依赖 App Group（签名后未生效）：配置经
///   NETunnelProviderProtocol.providerConfiguration 下发，键：
///   yaml(String)、name(String)、mode(String? rule|global|direct)、
///   selectedProxies([String:String]? 组名→节点名)、settings([String:Any]?，
///   与 handleAppMessage 的 settings 命令同口径)、性能/排除项（顶层优先，
///   settings 同名键兜底）：mtu(Int 1280|1400|1500，默认 1400)、
///   workerThreads(Int 0=自动按核数封顶 4，1–4 显式)、
///   excludedRoutes([String] CIDR，NE 路由排除，与隧道/fake-ip 段
///   重叠的条目跳过)、
///   excludedDomains([String] 域名，清洗大小写/通配前缀/URL/IDN 后
///   注入 DOMAIN-SUFFIX,…,DIRECT 规则置于 rules 最前，fake-ip 时
///   并入 fake-ip-filter 拿真实 IP；global/direct 模式不生效并警告)、
///   dnsMode(String fake-ip|redir-host|off，默认 fake-ip；off=不覆盖
///   订阅 dns 配置，不是关 DNS，劫持照常，订阅 dns 缺失/关闭时警告)、
///   includeAllNetworks(Bool，主 App 定版的 kill switch 实际状态，
///   默认开；与 excludedRoutes 系统互斥，有排除路由时主 App 抑制
///   锁定并带 killSwitchSuppressedByExcludedRoutes=true，扩展只
///   回读进 status.trafficGuard 与启动警告，不自行改协议属性)。
///   settings 内可带 logLevel(默认 warning)/sniffing(默认 false；
///   sniffing 只在启动时定版进喂核心 YAML 的 sniffer.enable——上游
///   config.patch 无此字段，热改 settings 命令明说须重启，不猜字段)。
///   mtu/workerThreads/excluded* 只在启动时生效，改后须重启隧道。
///   startTunnel options 同键兜底（selectedProxies/settings 需 plist 类型）。
/// - 控制/状态/流量/日志/切节点/模式/连接/测速/设置经 sendProviderMessage
///   的 JSON 协议（见 handleAppMessage 契约表）。
/// - 流量面：参数解析完立刻 setTunnelNetworkSettings 建 utun（默认路由
///   双栈 + DNS 全匹配先行，fail-closed guard），核心启动/config.apply
///   三级降级/patch 全在 guard 内进行，期间流量进 utun 排队/丢弃而非
///   直连泄漏；之后 dup 出 fd 交 Concord 核心 concord_adopt_fd，再以
///   tun.start {"kind":"inherited"} 让核心用户态栈接管。guard 之前
///   （读配置/解析参数）与 stop/启动失败后系统移除路由的窗口扩展侧
///   关不掉，靠主 App includeAllNetworks/on-demand 收窄，status.
///   trafficGuard 与启动日志如实记。
/// - 扩展内存约 50MB 上限：核心 worker 自动按核数封顶 4（见 resolveWorkerThreads），
///   内存看门狗仍 44MiB / 余量 6MiB 不动，宿主侧所有缓存都设上限。
/// - 启动可观测：每阶段打点（StartStage）+ 落盘面包屑 startup-state.json，
///   失败编码进 NSError（domain/code/描述含 attempt 与 stage），主 App 即使
///   拿不到扩展日志也能从系统错误与 status 看到卡在哪一步、为什么。
/// - 配置容错：订阅 YAML 先经 ConfigSanitizer 一级清洗；config.apply 三级
///   降级（带 selection → 无 selection → aggressive 清洗），仍失败则
///   fallback 保活隧道（错误全文进 status.lastError/warnings 明示，
///   不再整隧道立即停止且原因不可见）：先以 MATCH,REJECT 兜底配置
///   fail-closed 保活（流量拒绝而非直连），连它都 apply 不了才落核心
///   fallback 空配置并明示 fail-open（流量直连，status.trafficGuard
///   标 empty-fail-open）。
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
        static let delays = 512
    }

    private enum StreamKind: String, CaseIterable {
        case log, traffic, trafficProxy, engine, connection, events

        /// 需求门控流：无对应命令 30 秒自动退订（connection/log
        /// 是解析大头，没人看时不常驻；命令到达时按需补订）。
        var demandGated: Bool { self == .connection || self == .log }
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

    private let logger = Logger(subsystem: "app.ursamajor7300.green9845.tunnel", category: "provider")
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
    /// 本次启动定版的 sniffing（已落 YAML sniffer.enable，status 回读；
    /// 热改不生效，须重启，见 handleSettings）。
    private var currentSniffing = false
    /// 主 App 本次启动实际下发的 includeAllNetworks（kill switch，
    /// status.trafficGuard 回读）。扩展自己改不了它（是
    /// NETunnelProviderProtocol 的属性，主 App 保存配置时定版），
    /// 这里只如实回读：nil=主 App 未下发（旧版主 App/原型 App），
    /// 此时按系统默认关处理，泄漏窗口靠 guard 本身收窄。
    private var currentIncludeAllNetworks: Bool?
    /// kill switch 被 excludedRoutes 抑制（两者系统互斥，主 App
    /// 让显式排除路由优先），status 与启动警告明示，不静默失效。
    private var killSwitchSuppressed = false
    /// fail-closed guard 生效时刻（setTunnelNetworkSettings 完成）；
    /// 与 startedAt 之差即黑洞窗口时长，status.trafficGuard 回读。
    private var networkGuardAt: Date?
    /// fallback 保活形态：nil=未 fallback，true=MATCH,REJECT
    /// fail-closed，false=核心空配置 fail-open（流量直连）。
    private var fallbackFailClosed: Bool?
    /// geo 种子状态（文件名→existing/seeded/missing/invalid-removed/
    /// seed-invalid/copy-failed，status.geoSeeds 回读）。
    private var geoSeedStatus: [String: String] = [:]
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
    /// traffic.watch {onlyProxy:true} 缓存的最新代理流量（同四字段）。
    /// nil=尚无样本：traffic onlyProxy 命令此时回 error 而非未过滤
    /// 总量，主 App 据此走模式兜底，不把直连误记成代理（或反之）。
    private var latestProxyTraffic: [String: Any]?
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
    /// 连接缓存上限淘汰/内存瘦身丢掉的条数（本代累计，快照重订清零）：
    /// connections 响应 truncated/cacheDropped 如实带出，不让主 App
    /// 把截断后的子集当全表。
    private var connectionsDropped = 0
    /// 最近 ended 记录 {id,reason,endedAt,message?}（上限 64）：
    /// ended 只报结束原因，移除以 closed 为准（上游 ConnectionBook
    /// 同口径），connections 响应带出供主 App 显示断开原因。
    private var recentEnded: [[String: Any]] = []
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
    /// 需求门控流最近一次命令需求时刻与空闲退订定时器（键 StreamKind）。
    private var streamDemandAt: [String: Date] = [:]
    private var streamIdleWork: [String: DispatchWorkItem] = [:]
    /// events.watch delay 事件 + delay 命令结果缓存：name → 条目
    /// {name,value,url?,time}，order 为最近更新序（上限淘汰最旧）。
    private var delaysByName: [String: [String: Any]] = [:]
    private var delayOrder: [String] = []
    /// 当前生效 profile 文件路径（validate 命令无参时校验它；
    /// aggressive 成功后指向 aggressive 文件）。
    private var currentProfilePath: String?
    /// startupEntries 的 seq 计数（与核心日志环 seq 是两条独立序列，
    /// 条目 source=startup 区分，不混排去重）。
    private var startupSeq: UInt64 = 0

    // MARK: 启动打点状态（cleanup/stop 不清 lastError/startupLines，
    // 失败后主 App 仍能经 status/logs 读到原因；下一代 beginGeneration 才清）
    private var currentStage: StartStage?
    private var stageStartedAt: Date?
    private var attemptID: String = ""
    private var lastError: String?
    private var lastErrorStage: String?
    private var startupLines: [String] = []
    /// startupLines 的结构化同伴（{level,time,text,source:"startup",
    /// stage?}，与 startupLines 同序同长上限 100）：logs 命令以
    /// startupEntries 带出，主 App 不必从文本猜级别/时间。
    private var startupEntries: [[String: Any]] = []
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
            configValue("excludedRoutes") ?? startupSettings["excludedRoutes"],
            yaml: yaml)
        let domainsResult = Self.parseExcludedDomains(
            configValue("excludedDomains") ?? startupSettings["excludedDomains"])
        let dnsModeResult = Self.resolveDNSMode(
            configValue("dnsMode") ?? startupSettings["dnsMode"])
        // logLevel 默认值在此定版并写回 startupSettings，启动 patch
        // 统一应用：未传 logLevel 用 warning（覆盖订阅里的 info/debug 刷屏），
        // 未传 sniffing 用 false——fake-ip/redir-host 已有 IP→域名映射，
        // 嗅探只剩 DoH/直连 IP 场景，逐连接解析首包（parse-destination 还
        // 可能多一次解析往返）不值默认开；显式传 true 仍尊重。
        let logLevelResult = Self.resolveLogLevel(startupSettings["logLevel"])
        startupSettings["logLevel"] = logLevelResult.level
        // sniffing 在此定版为 Bool，落点是喂核心 YAML 的 sniffer.enable
        // （ConfigSanitizer.process 的 sniffing 参数，开/关都写明）；
        // 上游 config.patch 没有 sniffing/sniffer 字段，故从
        // startupSettings 摘掉，启动 patch 不再探 general 猜字段。
        var sniffingNote: String?
        let sniffingEnabled: Bool
        if let rawSniff = startupSettings["sniffing"] ?? startupSettings["sniff"] {
            if let parsed = Self.boolValue(rawSniff) {
                sniffingEnabled = parsed
            } else {
                sniffingEnabled = false
                sniffingNote = "settings.sniffing 不是布尔值，已按默认关处理"
            }
        } else {
            sniffingEnabled = false
        }
        // kill switch 实际状态由主 App 在 NETunnelProviderProtocol 上
        // 定版并经 providerConfiguration 回读（扩展改不了协议属性）：
        // 开=系统在连接中/重连/切网时丢弃隧道外流量；被
        // excludedRoutes 抑制时明说（系统在锁定开启时忽略排除路由，
        // 主 App 让显式排除优先）；未下发=旧版主 App，按关如实回读。
        // 先于下面摘键捕获 settings 兜底值。
        let includeAllNetworks = Self.boolValue(
            configValue("includeAllNetworks") ?? startupSettings["includeAllNetworks"])
        // mtu/workerThreads/excluded*/sniffing 不是核心 patch 项，从
        // settings 里摘掉，免得启动 patch 把它们当未知键刷 warning。
        for key in ["mtu", "workerThreads", "excludedRoutes", "excludedDomains",
                    "dnsMode", "sniffing", "sniff", "includeAllNetworks"] {
            startupSettings.removeValue(forKey: key)
        }
        let suppressed = Self.boolValue(
            configValue("killSwitchSuppressedByExcludedRoutes")) == true
        stateLock.lock()
        currentMTU = mtuResult.mtu
        requestedWorkerThreads = workerResult.threads
        currentLogLevel = logLevelResult.level
        currentExcludedRoutes = routesResult.routes
        currentExcludedDomainCount = domainsResult.domains.count
        currentDNSMode = dnsModeResult.mode
        currentSniffing = sniffingEnabled
        currentIncludeAllNetworks = includeAllNetworks
        killSwitchSuppressed = suppressed
        stateLock.unlock()
        if suppressed {
            addWarning("全流量锁定（kill switch）本次未生效：已设置"
                + "excludedRoutes，系统在锁定开启时忽略排除路由，"
                + "两者只能选一，本次优先排除路由；清空排除路由后"
                + "锁定自动恢复")
        } else if includeAllNetworks == true {
            appendStartupLine("全流量锁定（kill switch）已开启：连接中/"
                + "重连/切网时系统丢弃隧道外流量（局域网、推送、"
                + "蜂窝服务按系统例外直连）")
        }
        for note in [mtuResult.note, workerResult.note, logLevelResult.note,
                     sniffingNote, routesResult.note, domainsResult.note,
                     dnsModeResult.note]
            .compactMap({ $0 }) {
            appendStartupLine(note)
        }
        appendStartupLine("性能参数：MTU \(mtuResult.mtu)，worker 请求 "
            + "\(workerResult.threads)（\(workerResult.source)），日志 "
            + "\(logLevelResult.level)，嗅探 "
            + "\(sniffingEnabled ? "开" : "关")（落 YAML sniffer.enable），"
            + "排除路由 \(routesResult.routes.count) 条，排除域名 "
            + "\(domainsResult.domains.count) 条，DNS 模式 \(dnsModeResult.mode)")

        // 网络设置下发推迟到 config.apply 与 startupPatch 完成之后、
        // acquireTunnelFD() 之前（与真机已验证可连的 874c2f4 启动序一致）：
        // 启动期提前下发双栈默认路由 + 全域名 DNS 指向尚无读者的 utun，
        // 若遇核心初始化/配置应用耗时或异常，容易引发连接不稳定或超时断开。
        if startupMode == "direct" {
            addWarning("当前为 direct 模式：流量经隧道后按直连出站"
                + "（用户显式选择，非泄漏窗口），切回 rule/global 后走代理")
        }

        // excludedDomains 注入 DIRECT 规则（置于 rules 最前，先于订阅规则
        // 命中）。选核心规则而非 NE DNS 排除：NEDNSSettings.matchDomains
        // 只决定 DNS 问谁，改它会让这些域名走物理 DNS（泄漏+丢 fake-ip
        // 映射）且流量仍进隧道按 IP 规则走，达不到排除目的；DIRECT 规则
        // 保留 fake-ip 映射、核心直连拨号，代价是流量仍过一遍核心。
        // 注入在清洗前做，aggressive 降级重清洗时规则不丢。rules/dns
        // 顶层段重复先去重留最后一段，否则注入/改写落在被覆盖的那段上。
        let deduped = Self.dedupeTopLevelSections(yaml: yaml, keys: ["rules", "dns"])
        var effectiveYAML = deduped.yaml
        if let note = deduped.note { addWarning(note) }
        if !domainsResult.domains.isEmpty {
            let injected = Self.injectExcludedDomainRules(
                yaml: effectiveYAML, domains: domainsResult.domains)
            effectiveYAML = injected.yaml
            if let note = injected.note {
                if note.contains("未注入") {
                    addWarning(note)
                } else {
                    appendStartupLine(note)
                }
            }
            // global/direct 模式不求值 rules，排除域名注入了也不生效，
            // 明说而不是让用户以为已排除（切回 rule 模式即生效）。
            let effectiveMode = startupMode ?? Self.modeFromYAML(yaml)
            if let effectiveMode, effectiveMode != "rule" {
                addWarning("当前为 \(effectiveMode) 模式，规则不求值，"
                    + "excludedDomains 的 \(domainsResult.domains.count) 条"
                    + "排除暂不生效，切回 rule 模式后生效")
            }
        }
        // DNS 防泄漏改写（fake-ip/redir-host 时）：补齐/纠正 dns 段——
        // enable/enhanced-mode 定版、respect-rules 让远程 nameserver 解析
        // 跟规则走代理、direct-nameserver 分流国内、proxy-server/default
        // 补缺失/空列表、移除 system/dhcp/回环等隧道内不可用上游、
        // fake-ip-filter 只并入 lan/local（排除域名保留 fake-ip 映射，whitelist/rule 模式
        // 除外）；nameserver/nameserver-policy 等订阅已有配置保留不覆盖。
        // 注入字段若被核心拒绝，aggressive 降级用改写前的 fallbackYAML
        // 重试，不整份落空配置。
        let fallbackYAML = effectiveYAML
        if dnsModeResult.mode != "off" {
            let rewritten = Self.applyDNSMode(
                yaml: effectiveYAML, mode: dnsModeResult.mode,
                ipv6Setting: Self.boolValue(startupSettings["ipv6"]),
                excludedDomains: domainsResult.domains)
            effectiveYAML = rewritten.yaml
            if rewritten.note.contains("未做") {
                addWarning(rewritten.note)
            } else {
                appendStartupLine(rewritten.note)
            }
        } else {
            appendStartupLine("DNS 模式 off：不覆盖订阅 dns 配置（劫持照常，"
                + "enhanced-mode/上游以订阅为准）")
        }

        // 一级清洗：删冲突段/端口归零/重名去重/PROCESS 规则等，节点不按类型过滤。
        let sanitized = ConfigSanitizer.process(
            effectiveYAML, sniffing: sniffingEnabled)
        if sanitized.report.snifferAction == "unparsed-unchanged" {
            addWarning("订阅 YAML 无法切段，sniffing=\(sniffingEnabled) "
                + "未能定版进 sniffer 段，嗅探实际状态以订阅原文为准")
        }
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
        // NE 的 DNS 已指向隧道核心：订阅 dns 缺失/关闭时（多见于 dnsMode
        // off + 订阅没配 dns，或改写未做）查询无处可答，不是延迟问题而是
        // 可能全网解析失败，必须进 warnings 让主 App 看得见。
        if dnsMode == "missing" || dnsMode == "disabled" {
            addWarning("订阅 dns \(dnsMode == "missing" ? "段缺失" : "已关闭")"
                + "，但系统 DNS 已指向隧道核心，域名解析可能全部失败；"
                + "把 DNS 模式切到 fake-ip/redir-host 可自动补齐，"
                + "off 模式只适合订阅自带可用 dns 的情况")
        }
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
        // MRS rule-providers prefetched by the app (system TLS)
        // arrive base64 in providerConfiguration; the core cannot
        // pull them itself (broken TLS roots). Write them where
        // the rewritten type:file providers point (home/rules/).
        if let files = Self.jsonDictionary(configValue("providerFiles")) {
            let rulesDir = home.appendingPathComponent(
                "rules", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: rulesDir, withIntermediateDirectories: true)
            for (name, value) in files {
                guard let encoded = value as? String,
                      let data = Data(base64Encoded: encoded)
                else { continue }
                let safe = name.unicodeScalars.map {
                    CharacterSet.alphanumerics.contains($0)
                        || $0 == "." || $0 == "_" || $0 == "-"
                        ? Character($0) : "_"
                }
                let dest = rulesDir.appendingPathComponent(
                    String(safe) + ".mrs")
                try? data.write(to: dest, options: .atomic)
                appendStartupLine(
                    "MRS 规则集「\(name)」已由 App 预下载下发"
                    + "（\(data.count) 字节），核心不再拉取")
            }
        }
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
        // capabilities/validate are pure diagnostics (non-fatal,
        // log-only) but used to be awaited here with 10s+30s
        // timeouts before config.apply even started — on a slow
        // core that alone could eat the main app's whole start
        // budget and get a healthy tunnel killed as "timed out".
        // Run them after tun.start (see end of start()).
        mark(.subscribeStreams)
        // Concurrent: each subscribe can take two 10s attempts;
        // serially that was up to 40s of start latency for two
        // independent streams.
        async let logSub: Void = self.subscribeStream(.log, generation: gen)
        async let engineSub: Void = self.subscribeStream(.engine, generation: gen)
        _ = await (logSub, engineSub)

        // 5. 应用配置（三级降级 + fallback 保活，永不因 apply 失败停隧道）：
        //    ①一级清洗 + selection ②无 selection ③aggressive 清洗
        //    仍失败 → fallback 空配置，错误全文进 lastError/warnings，
        //    继续下发网络设置与 tun.start，status 如实带出。
        mark(.configApply)
        await applyConfigWithFallback(
            home: home, profileFile: profileFile,
            originalYAML: fallbackYAML, rawYAML: deduped.yaml,
            levelOne: sanitized,
            selection: startupSelection, sniffing: sniffingEnabled
        )

        // 6. 启动期 mode/settings 热应用，逐项应用：未知键（如
        //    unifiedDelay/tcpConcurrent 核心不支持时）跳过记 warning，
        //    不整批失败。先读 config.general 探明核心实际字段再拼 patch。
        mark(.startupPatch)
        let general = await fetchGeneral()
        var patchItems: [(key: String, patch: [String: Any])] = []
        stateLock.lock()
        let inFallback = fallbackFailClosed != nil
        stateLock.unlock()
        if let startupMode {
            if inFallback {
                // fallback 保活中 patch mode=direct/global 会绕过
                // MATCH,REJECT 兜底规则（或在空配置上直连），跳过并明说；
                // 配置修好重启后 mode 照常生效。
                addWarning("配置已 fallback 保活，启动 mode=\(startupMode) "
                    + "暂不应用（防绕过兜底拒绝规则直连），修好订阅重启后生效")
            } else {
                patchItems.append((key: "mode", patch: ["mode": startupMode]))
            }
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
                _ = try await core.call(method: "config.patch", params: item.patch, timeout: 6)
                core.appendLog("启动设置已应用：\(item.key)")
            } catch {
                addWarning("启动设置 \(item.key) 应用失败：\(error.localizedDescription)")
            }
        }
        if !patchItems.isEmpty {
            _ = await fetchGeneral()
        }

        // 7. 下发系统网络设置（双栈默认路由 + DNS 全匹配指向隧道），
        //    紧接在 acquireTunnelFD() / tun.start 之前，避免启动期长时间
        //    挂在无读者的 utun 上（与真机已验证可连的 874c2f4 一致）。
        mark(.networkSettings)
        try await setTunnelNetworkSettings(makeNetworkSettings(
            mtu: mtuResult.mtu, excludedRoutes: routesResult.routes))
        stateLock.lock()
        networkGuardAt = Date()
        stateLock.unlock()
        appendStartupLine("网络设置已下发：双栈默认路由 + DNS 全匹配"
            + (routesResult.routes.isEmpty ? ""
               : "；excludedRoutes 的 \(routesResult.routes.count) 条网段绕过隧道"))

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
        // 诊断（capabilities/validate）挪到隧道已起之后异步跑：
        // 只进启动日志，不再挡 startTunnel completion。
        Task { [weak self] in
            await self?.logCoreCapabilitiesOnly()
            if let stats = try? await self?.core.call(method: "core.stats", params: [:], timeout: 3),
               let obj = Self.jsonDictionary(from: stats),
               let rss = Self.intValue(obj["rss"]) {
                self?.core.appendLog("核心启动后 RSS：\(rss / (1024 * 1024)) MiB（\(rss) B）")
            }
        }
        startMemoryPressureMonitor()
        startPathMonitor()
        core.appendLog("隧道已启动（配置「\(name)」，模式 \(currentModeSnapshot() ?? "rule")，MTU \(mtuResult.mtu)，worker 实际 \(core.startedWorkerThreads ?? workerResult.threads)，双栈默认路由）")
    }

    /// core.init 后记录核心能力与配置校验结果（非致命，失败只记 warning）。
    /// capabilities 能确认核心实际支持的代理类型（anytls 等），validate 的
    /// issues 能在 apply 前就定位坏配置，两者都进启动日志供真机排查。
    private func logCoreCapabilitiesOnly() async {
        do {
            let data = try await core.call(method: "core.capabilities", params: [:], timeout: 10)
            let text = String(data: data, encoding: .utf8) ?? "{}"
            appendStartupLine("core.capabilities：\(String(text.prefix(800)))")
        } catch {
            addWarning("core.capabilities 读取失败（非致命）：\(error.localizedDescription)")
        }
    }

    /// apply 成功后重扫实际生效 YAML 的 DNS 状态：aggressive 用的是
    /// 改写前 fallbackYAML 重清洗，dns 段可能与一级（已注入
    /// fake-ip/respect-rules）完全不同，启动期扫描结果作废，
    /// 不重扫 status.dnsEnhancedMode 会报假状态。变化/缺失/关闭
    /// 一律 warning 明说（系统 DNS 已指向隧道核心）。
    private func rescanDNSAfterApply(yaml: String, label: String) {
        let mode = Self.scanDNSEnhancedMode(yaml)
        stateLock.lock()
        let previous = dnsEnhancedMode
        dnsEnhancedMode = mode
        stateLock.unlock()
        appendStartupLine("DNS enhanced-mode 重扫（\(label)）："
            + "\(mode ?? "未声明（核心默认）")")
        if mode == "missing" || mode == "disabled" {
            addWarning("\(label) 生效配置 dns "
                + "\(mode == "missing" ? "段缺失" : "已关闭")"
                + "，但系统 DNS 已指向隧道核心，域名解析可能全部失败；"
                + "修好订阅后重启隧道恢复 DNS 改写")
        } else if let previous, let mode, previous != mode {
            addWarning("\(label) 生效配置 DNS enhanced-mode 由 "
                + "\(previous) 变为 \(mode)（降级配置未含一级 DNS "
                + "改写），解析路径/首包延迟以 \(mode) 为准")
        }
    }

    /// config.apply 三级降级 + fallback 保活。永不抛错：
    /// 任一级成功即返回；全失败则 fallback 保活（先 MATCH,REJECT
    /// fail-closed，见 applyFallback）并把错误全文存
    /// lastError/startupWarnings，调用方继续建隧道。整个降级过程在
    /// fail-closed guard 内（网络设置已先行下发），重试期间流量进
    /// utun 排队/丢弃，不直连泄漏。
    /// 超时特殊处理：超时已发 $/cancel，但 serial 队列可能仍被占，
    /// 不再排队后续 whole apply，直接走 fallback，避免队列堵死。
    private func applyConfigWithFallback(
        home: URL, profileFile: URL,
        originalYAML: String, rawYAML: String, levelOne: SanitizedConfig,
        selection: [String: String], sniffing: Bool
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
            // lastError 专表 fallback 保活，主 App 据此判定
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
            currentProfilePath = profileFile.path
            appliedLevel = 1
            appliedReport = levelOne.report
            stateLock.unlock()
            return
        } catch {
            noteFailure(level: 1, error: error)
            if let concordError = error as? ConcordError, concordError.isTimeout {
                await applyFallback(home: home, applyErrors: applyErrors)
                return
            }
        }

        // ② 无 selection（selection 指向已不存在的组/节点是常见整份拒绝原因）
        if !selection.isEmpty {
            do {
                try await attempt(path: profileFile.path, withSelection: [:])
                stateLock.lock()
                currentProfilePath = profileFile.path
                appliedLevel = 2
                appliedReport = levelOne.report
                stateLock.unlock()
                addWarning("带选节点的配置应用失败，已无选节点应用并逐组恢复选择")
                await restoreSelection(selection)
                return
            } catch {
                noteFailure(level: 2, error: error)
                if let concordError = error as? ConcordError, concordError.isTimeout {
                    await applyFallback(home: home, applyErrors: applyErrors)
                    return
                }
            }
        }

        // ③ aggressive 清洗（删 providers/RULE-SET/未知类型节点/use 组）
        let aggressive = ConfigSanitizer.process(
            originalYAML, aggressive: true, sniffing: sniffing)
        appendStartupLine("配置清洗（aggressive）：\(aggressive.report.summary)")
        appendStartupLine(aggressive.report.diagnosticText)
        let aggressiveFile = home.appendingPathComponent("profile-aggressive.yaml")
        do {
            try aggressive.yaml.write(to: aggressiveFile, atomically: true, encoding: .utf8)
            try await attempt(path: aggressiveFile.path, withSelection: [:])
            stateLock.lock()
            currentProfilePath = aggressiveFile.path
            appliedLevel = 3
            appliedReport = aggressive.report
            stateLock.unlock()
            // aggressive 源是改写前 YAML，DNS 状态必须按它重扫。
            rescanDNSAfterApply(yaml: aggressive.yaml, label: "aggressive 降级")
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

        // ④ 去注入重试：originalYAML 仍含排除 DIRECT 注入，注入本身
        // 若被核心拒绝，前三级会连环失败落 MATCH,REJECT 黑洞（勾选
        // 排除后所有应用无法联网）。以注入前的 rawYAML aggressive
        // 重试：排除不生效，但其余流量正常，绝不因排除黑洞。
        if rawYAML != originalYAML {
            let bare = ConfigSanitizer.process(
                rawYAML, aggressive: true, sniffing: sniffing)
            let bareFile = home.appendingPathComponent("profile-bare.yaml")
            do {
                try bare.yaml.write(to: bareFile, atomically: true,
                                    encoding: .utf8)
                try await attempt(path: bareFile.path, withSelection: [:])
                stateLock.lock()
                currentProfilePath = bareFile.path
                appliedLevel = 4
                appliedReport = bare.report
                stateLock.unlock()
                rescanDNSAfterApply(yaml: bare.yaml, label: "去注入降级")
                addWarning("排除注入的配置被核心拒绝，已去掉排除与 DNS "
                    + "改写应用订阅原文：排除暂不生效，其余流量正常，"
                    + "原因见启动日志")
                let usableSelection = selection.filter { entry in
                    bare.usableNames.contains(entry.value)
                        || entry.value == "DIRECT" || entry.value == "REJECT"
                }
                await restoreSelection(usableSelection)
                return
            } catch {
                noteFailure(level: 4, error: error)
            }
        }

        // 仍失败：fallback 保活（fail-closed 优先）。
        await applyFallback(home: home, applyErrors: applyErrors)
    }

    /// fallback 保活：隧道照常建立，错误全文留 lastError/warnings。
    /// fail-closed 优先：先 apply 一份 MATCH,REJECT 兜底配置，流量被
    /// 拒绝而非按空配置默认直连（旧口径是核心 fallback 空配置，等于
    /// 代理未生效时全流量直连泄漏且无期限）。连兜底配置都 apply
    /// 不了（核心状态异常）才落核心 fallback 空配置，并明示
    /// fail-open。两者都失败也不抛错——继续 tun.start 由其成败定
    /// 生死，避免 serial 队列里再叠一层等待；此时核心里可能仍是
    /// 上一份配置或空配置，status.trafficGuard 按 fail-open 标。
    private func applyFallback(home: URL, applyErrors: [String]) async {
        var failClosed = false
        let rejectYAML = """
            mode: rule
            ipv6: true
            log-level: warning
            allow-lan: false
            sniffer:
              enable: false
            dns:
              enable: true
              enhanced-mode: fake-ip
              fake-ip-range: 198.18.0.1/16
            rules:
              - MATCH,REJECT
            """
        let rejectFile = home.appendingPathComponent("profile-fallback-reject.yaml")
        do {
            try rejectYAML.write(to: rejectFile, atomically: true, encoding: .utf8)
            let applied = try await core.call(
                method: "config.apply",
                params: ["source": ["whole": ["path": rejectFile.path]]],
                timeout: 20
            )
            let text = String(data: applied, encoding: .utf8) ?? "{}"
            core.appendLog("config.apply fallback MATCH,REJECT 兜底完成："
                + "\(String(text.prefix(500)))")
            failClosed = true
            stateLock.lock()
            currentProfilePath = rejectFile.path
            stateLock.unlock()
            rescanDNSAfterApply(yaml: rejectYAML, label: "fallback 兜底")
        } catch {
            appendStartupLine("fallback MATCH,REJECT 兜底 apply 失败"
                + "（\(error.localizedDescription)），落核心空配置")
            let reason = String(applyErrors.joined(separator: "；").prefix(500))
            do {
                let applied = try await core.call(
                    method: "config.apply",
                    params: ["source": ["fallback": ["reason": reason]]],
                    timeout: 20
                )
                let text = String(data: applied, encoding: .utf8) ?? "{}"
                core.appendLog("config.apply fallback 空配置完成："
                    + "\(String(text.prefix(500)))")
            } catch {
                appendStartupLine("config.apply fallback 也失败（继续建隧道）："
                    + "\(error.localizedDescription)")
            }
        }
        stateLock.lock()
        appliedLevel = 0
        fallbackFailClosed = failClosed
        lastError = applyErrors.joined(separator: "\n")
        lastErrorStage = StartStage.configApply.rawValue
        stateLock.unlock()
        if failClosed {
            addWarning("订阅配置未能应用，隧道已以 MATCH,REJECT 兜底配置"
                + "保活（fail-closed：流量被拒绝而非直连，代理未生效，"
                + "修好订阅后重启）："
                + applyErrors.joined(separator: "；"))
        } else {
            addWarning("订阅配置未能应用且兜底拒绝配置也未生效，隧道已以"
                + "空配置保活（fail-open：流量将直连泄漏，代理未生效，"
                + "请尽快修好订阅重启或手动断开）："
                + applyErrors.joined(separator: "；"))
        }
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

    /// geo 种子规格：CI 把 Country.mmdb / GeoSite.dat / ASN.mmdb
    /// （INCLUDE_ASN 控制，见 app-ios workflow）平铺进 appex 根，
    /// 首启拷进 home（核心从 home 根读，文件名口径见
    /// docs/concord-ios-api.md：ASN 只认 ASN.mmdb，MMDB 认
    /// geoip.metadb/Country.mmdb 等，GeoSite 认 GeoSite.dat）。
    private struct GeoSeed {
        var fileName: String
        var isMMDB: Bool
        /// 缺失是否进 warnings（Country/GeoSite 缺失相关规则整片
        /// 失效须可见；ASN 只服务 IP-ASN 且 CI 可关打包，缺失只记
        /// 启动行；geoip.metadb 是 Country 的替代名，缺失不报）。
        var warnWhenMissing: Bool
        var missingNote: String
    }

    private static let geoSeeds: [GeoSeed] = [
        GeoSeed(fileName: "Country.mmdb", isMMDB: true,
                warnWhenMissing: true,
                missingNote: "GEOIP 规则可能失效（核心或按 geox-url 后台自下载）"),
        GeoSeed(fileName: "GeoSite.dat", isMMDB: false,
                warnWhenMissing: true,
                missingNote: "GEOSITE 规则可能失效（核心或按 geox-url 后台自下载）"),
        // 暂不主动拷入 ASN.mmdb（约 9.1 MiB）：扩展约 50 MB 杀线吃紧，
        // 即使旧 workflow 仍将 ASN.mmdb 打进 appex 也不默认落盘载入；
        // 待真机稳定连接并确认 RSS 余量后再开启。
        GeoSeed(fileName: "geoip.metadb", isMMDB: true,
                warnWhenMissing: false,
                missingNote: "无 metadb 种子（有 Country.mmdb 时不影响 GEOIP）"),
    ]

    /// geo 文件校验：体积下限 + MMDB 元数据魔数
    /// （\xab\xcd\xefMaxMind.com，MaxMind DB 格式的 metadata 标记，
    /// 位于文件尾部 128KiB 内，只读尾部不全量载入——ASN 约 9MB，
    /// 扩展内存上限内不能整读）。GeoSite.dat 是 protobuf 无魔数，
    /// 只能验体积，截断但体积过线的损坏验不出，靠核心 apply 时报。
    /// 校验不过的文件宁可不用：核心看到损坏文件可能整份拒配置，
    /// 缺失时反而会按 geox-url 自下载。
    private static func validateGeoFile(
        _ url: URL, isMMDB: Bool
    ) -> (ok: Bool, bytes: Int64, reason: String) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return (false, 0, "不存在")
        }
        if isDirectory.boolValue {
            return (false, 0, "是目录不是文件")
        }
        let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size]
            as? NSNumber)?.int64Value ?? 0
        // CI 供数下限 1MB（fetch 的 min size），这里取 100KB 宽松线：
        // 挡 0 字节残留/HTML 错误页/明显截断，不误杀未来更小的库。
        if size < 100_000 {
            return (false, size, "体积异常（\(size) 字节）")
        }
        if isMMDB {
            let marker: [UInt8] = [0xAB, 0xCD, 0xEF]
                + Array("MaxMind.com".utf8)
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                return (false, size, "无法打开读取")
            }
            defer { try? handle.close() }
            let tailLength = min(size, 128 * 1024)
            do {
                try handle.seek(toOffset: UInt64(size - tailLength))
                let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()
                if tail.range(of: Data(marker)) == nil {
                    return (false, size, "尾部无 MMDB 元数据魔数（疑似损坏/截断）")
                }
            } catch {
                return (false, size, "读取尾部失败：\(error.localizedDescription)")
            }
        }
        return (true, size, "")
    }

    private func prepareHome() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let home = base.appendingPathComponent("concord-home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // geo 种子拷贝/校验，缺失或损坏一律不崩、不拦启动，只记
        // warning/启动行 + status.geoSeeds：
        // - home 已有且校验过：保留（可能是核心自更新的更新版本，
        //   不拿包内旧种子覆盖）。
        // - home 已有但损坏（0 字节残留/截断/魔数不对）：有合格种子
        //   就原子替换；没有就删掉损坏文件，让核心能自下载，而不是
        //   抱着损坏文件整份拒配置。
        // - home 没有：包内种子校验过才拷（临时文件 + 校验 + move），
        //   种子本身损坏不拷；包内也没有则记 missing 明示。
        var seedStatus: [String: String] = [:]
        for seed in Self.geoSeeds {
            let dest = home.appendingPathComponent(seed.fileName)
            let destCheck = Self.validateGeoFile(dest, isMMDB: seed.isMMDB)
            if destCheck.ok {
                seedStatus[seed.fileName] = "existing(\(destCheck.bytes))"
                continue
            }
            let destExists = FileManager.default.fileExists(atPath: dest.path)
            let name = (seed.fileName as NSString).deletingPathExtension
            let ext = (seed.fileName as NSString).pathExtension
            let src = Bundle.main.url(forResource: name, withExtension: ext)
            let srcCheck = src.map { Self.validateGeoFile($0, isMMDB: seed.isMMDB) }
            guard let src, let srcCheck, srcCheck.ok else {
                if destExists {
                    // 损坏存量 + 无合格种子：删损坏文件给核心自下载让路。
                    // 目录形态不删（来历不明，删了可能误删别的东西）。
                    var isDirectory: ObjCBool = false
                    _ = FileManager.default.fileExists(
                        atPath: dest.path, isDirectory: &isDirectory)
                    if !isDirectory.boolValue {
                        try? FileManager.default.removeItem(at: dest)
                    }
                    seedStatus[seed.fileName] = "invalid-removed"
                    addWarning("geo \(seed.fileName) 存量损坏（\(destCheck.reason)）"
                        + "且包内无合格种子，已移除损坏文件，\(seed.missingNote)")
                } else if src != nil {
                    seedStatus[seed.fileName] = "seed-invalid"
                    addWarning("geo 种子 \(seed.fileName) 校验不过"
                        + "（\(srcCheck?.reason ?? "未知")），未拷入 home，"
                        + seed.missingNote)
                } else {
                    seedStatus[seed.fileName] = "missing"
                    if seed.warnWhenMissing {
                        addWarning("geo \(seed.fileName) 包内无种子且 home 无存量，"
                            + seed.missingNote)
                    } else if seed.fileName == "ASN.mmdb" {
                        appendStartupLine("geo ASN.mmdb 无种子（CI 未打包或"
                            + "INCLUDE_ASN 关），\(seed.missingNote)")
                    }
                }
                continue
            }
            let temp = home.appendingPathComponent(
                seed.fileName + ".tmp-" + UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: src, to: temp)
                let tempCheck = Self.validateGeoFile(temp, isMMDB: seed.isMMDB)
                guard tempCheck.ok else {
                    throw NSError(
                        domain: "app.ursamajor7300.green9845.tunnel.geo", code: 1,
                        userInfo: [NSLocalizedDescriptionKey:
                            "拷贝后校验不过（\(tempCheck.reason)）"])
                }
                if destExists {
                    _ = try FileManager.default.replaceItemAt(dest, withItemAt: temp)
                } else {
                    try FileManager.default.moveItem(at: temp, to: dest)
                }
                seedStatus[seed.fileName] = "seeded(\(tempCheck.bytes))"
                core.appendLog("geo 种子 \(seed.fileName) 已拷入 home"
                    + "（\(tempCheck.bytes) 字节，校验过）")
            } catch {
                try? FileManager.default.removeItem(at: temp)
                seedStatus[seed.fileName] = "copy-failed"
                addWarning("geo 种子 \(seed.fileName) 拷贝失败："
                    + "\(error.localizedDescription)，\(seed.missingNote)")
            }
        }
        stateLock.lock()
        geoSeedStatus = seedStatus
        stateLock.unlock()
        appendStartupLine("geo 种子状态："
            + Self.geoSeeds.map { "\($0.fileName)=\(seedStatus[$0.fileName] ?? "?")" }
                .joined(separator: "，"))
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
        latestProxyTraffic = nil
        currentMode = nil
        currentSettings = [:]
        selectedProxies = [:]
        startupWarnings = []
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = [:]
        connectionsDropped = 0
        recentEnded = []
        lastPathSignature = nil
        pathWasUnsatisfied = false
        previousAttempt = previous
        attemptID = newAttemptID
        currentStage = nil
        stageStartedAt = nil
        lastError = nil
        lastErrorStage = nil
        startupLines = []
        startupEntries = []
        appliedReport = nil
        appliedLevel = nil
        currentMTU = TunnelNet.defaultMTU
        requestedWorkerThreads = 2
        currentLogLevel = TunnelNet.defaultLogLevel
        currentExcludedRoutes = []
        currentExcludedDomainCount = 0
        dnsEnhancedMode = nil
        currentDNSMode = "fake-ip"
        currentSniffing = false
        currentIncludeAllNetworks = nil
        killSwitchSuppressed = false
        networkGuardAt = nil
        fallbackFailClosed = nil
        geoSeedStatus = [:]
        streamDiag = [:]
        streamRetryCounts = [:]
        let idleWork = Array(streamIdleWork.values)
        streamIdleWork.removeAll()
        streamDemandAt = [:]
        delaysByName = [:]
        delayOrder = []
        currentProfilePath = nil
        startupSeq = 0
        stateLock.unlock()
        for work in idleWork { work.cancel() }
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

    /// startupLines + startupEntries 同步追加（上限 100，调用方不得
    /// 已持 stateLock）。结构化条目带级别/毫秒时间/阶段，logs 命令
    /// 以 startupEntries 带出；文本行口径不变（面包屑/status 尾部）。
    private func recordStartupLine(
        _ text: String, level: String = "info", stage: String? = nil
    ) {
        stateLock.lock()
        startupLines.append(text)
        startupSeq += 1
        var entry: [String: Any] = [
            "seq": NSNumber(value: startupSeq),
            "level": ConcordCore.normalizeLogLevel(level),
            "time": NSNumber(
                value: Int64(Date().timeIntervalSince1970 * 1000)),
            "text": text,
            "source": "startup",
        ]
        if let stage { entry["stage"] = stage }
        startupEntries.append(entry)
        if startupLines.count > 100 {
            startupLines.removeFirst(startupLines.count - 100)
        }
        if startupEntries.count > 100 {
            startupEntries.removeFirst(startupEntries.count - 100)
        }
        stateLock.unlock()
    }

    /// 记录进入某启动阶段：startupLines（上限 100）+ 核心日志 + 落盘面包屑。
    private func mark(_ stage: StartStage, _ note: String? = nil) {
        var line = "[\(stage.rawValue)] \(stage.title)"
        if let note = note, !note.isEmpty {
            line += "：\(note)"
        }
        stateLock.lock()
        currentStage = stage
        stageStartedAt = Date()
        stateLock.unlock()
        recordStartupLine(line, stage: stage.rawValue)
        core.appendLog(line)
        persistBreadcrumb(failed: false)
    }

    /// 往 startupLines 追加一行（不改变当前阶段），同步进核心日志。
    private func appendStartupLine(_ text: String) {
        recordStartupLine(text)
        core.appendLog(text)
    }

    private func startupSnapshot(
        minSeverity: Int? = nil
    ) -> (lines: [String], entries: [[String: Any]]) {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let minSeverity else { return (startupLines, startupEntries) }
        var lines: [String] = []
        var entries: [[String: Any]] = []
        for (line, entry) in zip(startupLines, startupEntries) {
            if minSeverity >= 4 { continue }
            let level = entry["level"] as? String ?? "info"
            if let severity = ConcordCore.logSeverity(level),
               severity < minSeverity {
                continue
            }
            lines.append(line)
            entries.append(entry)
        }
        return (lines, entries)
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

    /// startTunnel 失败编码：domain app.ursamajor7300.green9845.tunnel.start、
    /// code=stage.code、描述 [attempt:<id> stage:<raw>] 标题失败：原因。
    /// 同时把 lastError/lastErrorStage/startupLines 落盘面包屑（failed=true）。
    private func recordFailure(_ error: Error) -> NSError {
        stateLock.lock()
        let stage = currentStage ?? .readConfig
        let attempt = attemptID.isEmpty ? "unknown" : attemptID
        lastError = error.localizedDescription
        lastErrorStage = stage.rawValue
        let line = "[\(stage.rawValue)] \(stage.title)失败：\(error.localizedDescription)"
        stateLock.unlock()
        recordStartupLine(line, level: "error", stage: stage.rawValue)
        core.appendLog("隧道启动失败：\(line)")
        persistBreadcrumb(failed: true)
        return NSError(
            domain: "app.ursamajor7300.green9845.tunnel.start",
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
        // 启动失败后系统移除 guard 路由，流量恢复直连（fail-open）：
        // 扩展侧无 kill-switch 可留，收窄靠主 App includeAllNetworks/
        // on-demand，此处记日志明示，不假装仍受保护。
        stateLock.lock()
        let guardWasUp = networkGuardAt != nil
        stateLock.unlock()
        if guardWasUp {
            core.appendLog("启动失败，系统将移除隧道路由，流量恢复直连"
                + "（fail-open 至下次启动 guard 生效）")
        }
        stopMonitors()
        stateLock.lock()
        generation += 1 // 作废流回调与待重订任务，失败后不再自动重订
        tunRunning = false
        startedAt = nil
        let streams = Array(streamRequestIDs.values)
        streamRequestIDs.removeAll()
        streamSubscribing.removeAll()
        let idleWork = Array(streamIdleWork.values)
        streamIdleWork.removeAll()
        streamDemandAt = [:]
        stateLock.unlock()
        for work in idleWork { work.cancel() }
        for requestID in streams {
            core.cancelStream(requestID: requestID)
        }
    }

    private func addWarning(_ text: String) {
        core.appendLog(text, level: "warning")
        stateLock.lock()
        startupWarnings.append(text)
        if startupWarnings.count > CacheLimit.warnings {
            startupWarnings.removeFirst(startupWarnings.count - CacheLimit.warnings)
        }
        stateLock.unlock()
        recordStartupLine("警告：\(text)", level: "warning")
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
        case .trafficProxy:
            // onlyProxy 分流样本：与全量流同频独立订阅。onlyProxy 是
            // 核心 traffic.watch 的正式参数（上游 Dart 同口径）。
            method = "traffic.watch"
            params = ["intervalMs": 1000, "onlyProxy": true,
                      "credit": 2, "maxBatchMs": 1000, "maxBatchBytes": 4096]
        case .engine:
            method = "engine.state"
            // 状态变化低频，1s 攒批足够（旧 250ms 白唤醒）。
            params = ["credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 4096]
        case .connection:
            method = "connection.watch"
            // counters 高频增量是扩展侧 JSON 解析大头：1s 攒批（旧 250ms）、
            // 批上限 16KB、credit 4，连接页秒级刷新无感，转发少被打断。
            params = ["credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 16384]
        case .events:
            method = "events.watch"
            // delays:true 才推延迟结果（上游 Dart watchEvents 同口径）；
            // state 不订（状态走 engine.state/config.general，不重复收）。
            // 事件低频，1s 攒批小批即可。最小参数重试会丢 delays，
            // 故与 trafficProxy 同理只试一次带参版，订不上 delays
            // 命令如实回 subscribed=false，不拿空缓存冒充无延迟。
            params = ["delays": true, "state": false,
                      "credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 8192]
        }

        // 首订失败先用最小参数重试一次：intervalMs/level 等可选参数若被
        // 核心以 invalid_params 拒绝，旧版直接放弃且 traffic 永不补订，
        // 表现为已连接但流量恒 0。最小参数只留文档明确的 credit/攒批。
        let minimalParams: [String: Any] = [
            "credit": 4, "maxBatchMs": 1000, "maxBatchBytes": 16384,
        ]
        // 第二档：去攒批键（credit/maxBatchMs/maxBatchBytes 若被核心
        // 拒绝，首订与最小参数档都会死在同一组键上），保留语义键
        // intervalMs/onlyProxy。trafficProxy 不许最小参数重试：去掉
        // onlyProxy 订到的就是未过滤总量，拿它当代理流量会把分流
        // 记反；第二档保留 onlyProxy 故可试。events 同理只试带参版
        // （第二档会丢 delays，订上也是空缓存冒充）。
        let semanticParams: [String: Any] = kind == .trafficProxy
            ? ["intervalMs": 1000, "onlyProxy": true]
            : ["intervalMs": 1000]
        let attempts: [[String: Any]]
        switch kind {
        case .traffic:
            attempts = [params, semanticParams, minimalParams]
        case .trafficProxy:
            attempts = [params, semanticParams]
        case .events:
            attempts = [params]
        default:
            attempts = [params, minimalParams]
        }
        var lastError: Error?
        for attemptParams in attempts {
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
                if kind.demandGated, streamDemandAt[kind.rawValue] == nil {
                    // 首订给 30 秒宽限（启动期日志/连接快照先收一轮），
                    // 之后无命令需求自动退订，见 scheduleStreamIdleCheck。
                    streamDemandAt[kind.rawValue] = Date()
                }
                stateLock.unlock()
                if kind.demandGated {
                    scheduleStreamIdleCheck(kind, generation: gen)
                }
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
                if kind.demandGated {
                    // 门控流需求已过期不重试常驻，下次命令补订。
                    self.stateLock.lock()
                    let recent = self.streamDemandAt[kind.rawValue]
                        .map { Date().timeIntervalSince($0) < 30 } ?? true
                    self.stateLock.unlock()
                    guard recent else { return }
                }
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

    /// 记录一次命令需求（logs/connections 等命令路径调用）：
    /// 刷新门控流的空闲计时并重排退订检查。
    private func touchStreamDemand(_ kind: StreamKind) {
        guard kind.demandGated else { return }
        stateLock.lock()
        streamDemandAt[kind.rawValue] = Date()
        let gen = generation
        stateLock.unlock()
        scheduleStreamIdleCheck(kind, generation: gen)
    }

    /// 30 秒后检查：期间无新需求则退订门控流（取消订阅、清连接表
    /// 避免回陈旧表；日志环保留宿主行与已收核心行）。有新需求则
    /// 按剩余时间重排。代际变化/stop 后自动作废。
    private func scheduleStreamIdleCheck(
        _ kind: StreamKind, generation gen: UInt64,
        after delay: TimeInterval = 30
    ) {
        guard kind.demandGated else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isCurrentGeneration(gen) else { return }
            self.stateLock.lock()
            let demandAt = self.streamDemandAt[kind.rawValue]
            let requestID = self.streamRequestIDs[kind.rawValue]
            let running = self.tunRunning
            self.stateLock.unlock()
            guard let demandAt else { return }
            if !running {
                // 启动期先订的 log：tun 还没起先顺延，起来后再判空闲。
                self.scheduleStreamIdleCheck(
                    kind, generation: gen, after: 30)
                return
            }
            let idle = Date().timeIntervalSince(demandAt)
            if idle < 30 {
                self.scheduleStreamIdleCheck(
                    kind, generation: gen, after: max(1, 30 - idle))
                return
            }
            guard let requestID else { return }
            self.stateLock.lock()
            // 复核：检查期间可能已有新需求/新订阅。
            let stillIdle = self.streamDemandAt[kind.rawValue]
                .map { Date().timeIntervalSince($0) >= 30 } ?? false
            var removed = false
            if stillIdle,
               self.streamRequestIDs[kind.rawValue] == requestID {
                removed = true
                self.streamRequestIDs.removeValue(forKey: kind.rawValue)
                if kind == .connection {
                    self.connectionsByID = [:]
                    self.connectionOrder = []
                    self.connectionTotals = [:]
                    self.connectionsDropped = 0
                    self.recentEnded = []
                }
            }
            self.stateLock.unlock()
            if removed {
                self.core.cancelStream(requestID: requestID)
                self.core.appendLog(
                    "\(kind.rawValue) 流 30 秒无命令需求，已退订省电；"
                    + "下次对应命令自动补订")
            }
        }
        stateLock.lock()
        streamIdleWork[kind.rawValue]?.cancel()
        streamIdleWork[kind.rawValue] = work
        stateLock.unlock()
        DispatchQueue.global(qos: .utility)
            .asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handleStreamResync(_ kind: StreamKind, generation gen: UInt64) {
        stateLock.lock()
        streamRequestIDs.removeValue(forKey: kind.rawValue)
        if kind == .connection {
            connectionsByID = [:]
            connectionOrder = []
            connectionTotals = [:]
            connectionsDropped = 0
            recentEnded = []
        }
        stateLock.unlock()
        // 延迟 1 秒重订拿新快照；代际已变（stop/重启）则放弃。
        // 门控流无近期需求不重订（下次命令补订），免得退订后被
        // resync 拉回常驻。
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, self.isCurrentGeneration(gen) else { return }
            if kind.demandGated {
                self.stateLock.lock()
                let recent = self.streamDemandAt[kind.rawValue]
                    .map { Date().timeIntervalSince($0) < 30 } ?? false
                self.stateLock.unlock()
                guard recent else { return }
            }
            await self.subscribeStream(kind, generation: gen)
        }
    }

    private func handleStreamSnapshot(_ kind: StreamKind, generation gen: UInt64, snapshot: Data) {
        guard isCurrentGeneration(gen) else { return }
        switch kind {
        case .traffic, .trafficProxy:
            if let object = Self.jsonDictionary(from: snapshot),
               !cacheTraffic(object, onlyProxy: kind == .trafficProxy) {
                noteStreamUnparsed(kind)
            }
        case .engine:
            if let object = Self.jsonDictionary(from: snapshot) { cacheEngineStatus(object) }
        case .connection:
            applyConnectionSnapshot(snapshot)
        case .log, .events:
            break
        }
    }

    private func handleStreamEvents(_ kind: StreamKind, generation gen: UInt64, events: [Data]) {
        guard isCurrentGeneration(gen) else { return }
        noteStreamEvent(kind, count: events.count, data: events.last)
        switch kind {
        case .log:
            for event in events {
                guard let object = Self.jsonDictionary(from: event) else {
                    continue
                }
                // 文档口径 {level,time(Unix 毫秒),text}，别名字段容错；
                // 级别/时间结构化进缓冲，不再拼进文本让主 App 猜。
                let text = (object["text"] as? String)
                    ?? (object["message"] as? String)
                    ?? (object["msg"] as? String)
                    ?? (object["payload"] as? String)
                guard let text, !text.isEmpty else {
                    noteStreamUnparsed(.log)
                    continue
                }
                let level = (object["level"] as? String)
                    ?? (object["lvl"] as? String) ?? "info"
                let timeMs = Self.numberValue(
                    object, keys: ["time", "timestamp", "ts"])?.int64Value
                core.appendLog(
                    text, level: level, source: "core", timeMs: timeMs)
            }
        case .traffic, .trafficProxy:
            // 逐条归一化、最后一条可解析的生效；形状对不上记 unparsed，
            // 不再静默丢弃后恒显 0 且无从排查。
            var parsedAny = false
            for event in events {
                if let object = Self.jsonDictionary(from: event),
                   cacheTraffic(object, onlyProxy: kind == .trafficProxy) {
                    parsedAny = true
                }
            }
            if !parsedAny, !events.isEmpty { noteStreamUnparsed(kind) }
        case .engine:
            if let last = events.last, let object = Self.jsonDictionary(from: last) {
                cacheEngineStatus(object)
            }
        case .connection:
            for event in events {
                applyConnectionEvent(event)
            }
        case .events:
            for event in events {
                applyCoreEvent(event)
            }
        }
    }

    /// events.watch 事件：只缓存 type=delay 的延迟结果
    /// {type:"delay",name,url,value}（上游 event_dto 口径）；
    /// resourceUpdate/scriptNotification 等不缓存、不冒充 delays。
    /// 形状对不上记 unparsed 诊断。
    private func applyCoreEvent(_ data: Data) {
        guard let event = Self.jsonDictionary(from: data) else {
            noteStreamUnparsed(.events)
            return
        }
        guard (event["type"] as? String) == "delay" else { return }
        guard let name = event["name"] as? String, !name.isEmpty,
              let value = Self.intValue(event["value"]) else {
            noteStreamUnparsed(.events)
            return
        }
        cacheDelay(name: name, value: value,
                   url: event["url"] as? String)
    }

    /// 延迟缓存写入（events.watch 与 delay 命令共用）：同名覆盖、
    /// 更新序置尾，上限 512 淘汰最旧。
    private func cacheDelay(name: String, value: Int, url: String?) {
        var entry: [String: Any] = [
            "name": name,
            "value": value,
            "time": NSNumber(
                value: Int64(Date().timeIntervalSince1970 * 1000)),
        ]
        if let url, !url.isEmpty { entry["url"] = url }
        stateLock.lock()
        if delaysByName[name] == nil {
            delayOrder.append(name)
        } else {
            delayOrder.removeAll { $0 == name }
            delayOrder.append(name)
        }
        delaysByName[name] = entry
        while delayOrder.count > CacheLimit.delays {
            let oldest = delayOrder.removeFirst()
            delaysByName.removeValue(forKey: oldest)
        }
        stateLock.unlock()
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
        connectionsDropped = 0
        recentEnded = []
        stateLock.unlock()
        var accepted = 0
        for connection in list where upsertConnection(connection) {
            accepted += 1
        }
        if accepted == 0, !list.isEmpty { noteStreamUnparsed(.connection) }
    }

    /// 增量事件真解析：核心口径 ConnectionDelta
    /// {opened:[ConnectionInfo], closed:[id],
    ///  counters:[{id,upload,download}],
    ///  ended:[{id,reason,endedAt,message?}]}（上游 dto.dart）。
    /// 顺序 opened→counters→closed→ended（ConnectionBook 同序）；
    /// counters 只合并已在表连接（未知 id 忽略，等 opened/快照，
    /// 不造占位连接虚增连接数）；ended 只记原因不移除，
    /// 移除以 closed 为准。四键皆无时才走旧 type 形兜底（旧核心）。
    private func applyConnectionEvent(_ data: Data) {
        guard let event = Self.jsonDictionary(from: data) else {
            // 事件本身是数组（整表推送）按快照处理。
            applyConnectionSnapshot(data)
            return
        }
        let deltaKeys = ["opened", "closed", "counters", "ended"]
        if deltaKeys.contains(where: { event[$0] != nil }) {
            var parsed = false
            if let opened = event["opened"] as? [Any] {
                for item in opened {
                    if let object = item as? [String: Any],
                       upsertConnection(object) {
                        parsed = true
                    }
                }
                if !opened.isEmpty { parsed = true }
            }
            if let counters = event["counters"] as? [Any] {
                for item in counters {
                    guard let object = item as? [String: Any],
                          let id = Self.connectionID(object) else { continue }
                    stateLock.lock()
                    let known = connectionsByID[id] != nil
                    stateLock.unlock()
                    if known, upsertConnection(object, mergeOnly: true) {
                        parsed = true
                    }
                }
                if !counters.isEmpty { parsed = true }
            }
            if let closed = event["closed"] as? [Any] {
                for item in closed {
                    if let id = Self.idString(item) {
                        removeConnection(id: id)
                        parsed = true
                    } else if let object = item as? [String: Any],
                              let id = Self.connectionID(object) {
                        removeConnection(id: id)
                        parsed = true
                    }
                }
                if !closed.isEmpty { parsed = true }
            }
            if let ended = event["ended"] as? [Any] {
                for item in ended {
                    guard let object = item as? [String: Any],
                          let id = Self.connectionID(object) else { continue }
                    var entry: [String: Any] = ["id": id]
                    if let reason = object["reason"] as? String {
                        entry["reason"] = reason
                    }
                    if let endedAt = Self.numberValue(
                        object, keys: ["endedAt"]) {
                        entry["endedAt"] = endedAt
                    }
                    if let message = object["message"] as? String,
                       !message.isEmpty {
                        entry["message"] = message
                    }
                    stateLock.lock()
                    recentEnded.removeAll {
                        ($0["id"] as? String) == id
                    }
                    recentEnded.append(entry)
                    if recentEnded.count > 64 {
                        recentEnded.removeFirst(recentEnded.count - 64)
                    }
                    stateLock.unlock()
                    parsed = true
                }
                if !ended.isEmpty { parsed = true }
            }
            if !parsed { noteStreamUnparsed(.connection) }
            return
        }
        applyLegacyConnectionEvent(event)
    }

    /// 旧 type 形兜底（四键 delta 出现前的核心形状）：
    /// {type:"opened|closed|counters|ended", connection:{…}|id|ids}，
    /// type 精确匹配（去 connection. 前缀），不做 contains 猜测。
    private func applyLegacyConnectionEvent(_ event: [String: Any]) {
        var type = ((event["type"] as? String) ?? (event["kind"] as? String)
            ?? (event["event"] as? String) ?? "").lowercased()
        if type.hasPrefix("connection.") {
            type = String(type.dropFirst("connection.".count))
        }
        let nested = (event["connection"] as? [String: Any])
            ?? (event["conn"] as? [String: Any])
            ?? (event["item"] as? [String: Any])
            ?? (event["data"] as? [String: Any]).flatMap {
                Self.connectionID($0) != nil ? $0 : nil
            }
        switch type {
        case "closed", "close", "ended", "end", "removed", "remove":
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
            if let nested, let id = Self.connectionID(nested) {
                ids.append(id)
            }
            for id in ids { removeConnection(id: id) }
            if ids.isEmpty { noteStreamUnparsed(.connection) }
        case "opened", "open", "counters", "counter", "updated", "update", "":
            if let nested {
                if !upsertConnection(
                    nested, mergeOnly: type.hasPrefix("counter")) {
                    noteStreamUnparsed(.connection)
                }
            } else if Self.connectionID(event) != nil {
                if !upsertConnection(event, mergeOnly: true) {
                    noteStreamUnparsed(.connection)
                }
            } else {
                noteStreamUnparsed(.connection)
            }
        default:
            noteStreamUnparsed(.connection)
        }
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
        // 淘汰计数进 connections 响应 truncated/cacheDropped 明示。
        while connectionOrder.count > CacheLimit.connections {
            let oldest = connectionOrder.removeFirst()
            connectionsByID.removeValue(forKey: oldest)
            connectionsDropped += 1
        }
        stateLock.unlock()
        return true
    }

    /// 连接表白名单字段（核心 ConnectionInfo 口径，上游 dto.dart）：
    /// 只透传这些键，其余核心内部字段不进缓存/响应（防体积与
    /// 敏感字段外泄）；别名字段只在 canonical 缺失时映射进来。
    /// rule 与 rulePayload 分开给，不拼成 "TYPE,payload"——主 App
    /// 自行决定显示（拼了会与 rulePayload 重复/误判）。
    private static let connectionWhitelist: Set<String> = [
        "start", "network", "sourceIp", "sourcePort", "destinationIp",
        "destinationPort", "host", "sniffHost", "inboundType",
        "inboundIp", "inboundPort", "inboundName", "inboundUser",
        "dnsMode", "uid", "process", "processPath", "remoteDestination",
        "sourceGeoIp", "destinationGeoIp", "sourceAsn", "destinationAsn",
        "specialRules", "specialProxy", "mitm", "mitmRefused",
        "chains", "providerChains", "rule", "rulePayload", "ruleIndex",
        "upload", "download", "failure", "timing", "dnsQueries",
    ]

    private static func normalizeConnection(
        _ connection: [String: Any]
    ) -> [String: Any]? {
        guard let id = connectionID(connection) else { return nil }
        let metadata = connection["metadata"] as? [String: Any] ?? [:]
        var result: [String: Any] = ["id": id]
        for key in connectionWhitelist {
            if let value = connection[key] ?? metadata[key] {
                result[key] = value
            }
        }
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
        // 别名映射（仅 canonical 缺失时）：旧核心/mihomo 形兜底。
        if result["host"] == nil,
           let host = text(["destinationHost", "destinationIP",
                            "destination", "dst", "remoteAddress",
                            "address"]) {
            result["host"] = host
        }
        if result["destinationPort"] == nil,
           let port = text(["dstPort", "port", "remotePort"]) {
            result["destinationPort"] = port
        }
        if result["network"] == nil,
           let network = text(["protocol", "transport"]) {
            result["network"] = network
        }
        if result["inboundType"] == nil,
           let type = text(["type", "connType"]) {
            result["inboundType"] = type
        }
        // type 别名与 inboundType 同步带出（主 App 旧读法）。
        if let inboundType = result["inboundType"] {
            result["type"] = inboundType
        }
        // chains/providerChains：字符串数组 / 对象数组 [{name}] / 单串。
        for key in ["chains", "providerChains"] {
            if let array = result[key] as? [Any] {
                result[key] = array.compactMap { item -> String? in
                    if let name = item as? String { return name }
                    if let object = item as? [String: Any] {
                        return object["name"] as? String
                    }
                    return nil
                }
            }
        }
        if result["chains"] == nil,
           let chain = text(["chain", "proxy", "outbound"]) {
            result["chains"] = [chain]
        }
        // rule/rulePayload 分开：rule 可能是 {type,payload} 对象形，
        // 拆成两键；字符串形原样，payload 只进 rulePayload 不拼 rule。
        if let ruleObject = connection["rule"] as? [String: Any] {
            if let ruleType = ruleObject["type"] as? String {
                result["rule"] = ruleType
            } else {
                result.removeValue(forKey: "rule")
            }
            if result["rulePayload"] == nil,
               let payload = ruleObject["payload"] as? String {
                result["rulePayload"] = payload
            }
        }
        if result["rulePayload"] == nil,
           let payload = text(["rule-payload"]) {
            result["rulePayload"] = payload
        }
        if let upload = numberValue(connection,
                                    keys: ["upload", "up", "uploadTotal",
                                           "tx", "sent"]) {
            result["upload"] = upload
        }
        if let download = numberValue(connection,
                                      keys: ["download", "down",
                                             "downloadTotal", "rx",
                                             "received"]) {
            result["download"] = download
        }
        // start 数值（Unix 毫秒）原样保留，字符串形别名才映射。
        if result["start"] == nil,
           let start = text(["startTime", "createdAt", "openedAt"]) {
            result["start"] = start
        }
        // failure/timing 子对象同样白名单，防内部字段透传。
        if let failure = result["failure"] as? [String: Any] {
            result["failure"] = failure.filter {
                ["kind", "message"].contains($0.key)
            }
        }
        if let timing = result["timing"] as? [String: Any] {
            result["timing"] = timing.filter {
                ["accepted", "dnsStart", "dnsEnd", "routed", "dialStart",
                 "connected", "tls", "dialEnd", "decrypted"]
                    .contains($0.key)
            }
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
            connectionsDropped += 1
        }
        stateLock.unlock()
    }

    // MARK: 停止与生命周期

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        core.appendLog("stopTunnel（reason rawValue=\(reason.rawValue)）；"
            + "系统移除路由后流量直连（fail-open 窗口至下次启动 guard "
            + "生效，扩展侧无法保留 kill-switch）")
        stopMonitors()
        stateLock.lock()
        generation += 1 // 作废一切流回调与待重订任务
        tunRunning = false
        startedAt = nil
        let streams = Array(streamRequestIDs.values)
        streamRequestIDs.removeAll()
        streamSubscribing.removeAll()
        let idleWork = Array(streamIdleWork.values)
        streamIdleWork.removeAll()
        streamDemandAt = [:]
        connectionsByID = [:]
        connectionOrder = []
        connectionTotals = [:]
        connectionsDropped = 0
        recentEnded = []
        latestTraffic = nil
        latestProxyTraffic = nil
        stateLock.unlock()
        for work in idleWork { work.cancel() }
        // 不清 lastError/startupLines；面包屑记为非失败停机，下一代可分辨。
        persistBreadcrumb(failed: false)
        for requestID in streams {
            core.cancelStream(requestID: requestID)
        }
        Task {
            // 总预算 4 秒封顶（非每步各 2 秒串行叠加）：系统给 stop
            // 的时间有限，超预算被强杀连 completion 都回不了。
            // tun.stop 优先（清 adopted fd/关 TUN，顺带停 listeners），
            // engine.stop 只在预算有余时补发；每步超时按剩余预算钳制，
            // 最后留 0.3 秒给 closeSession+completion。
            // 核心进程无停止 API，靠系统回收扩展进程。
            let deadline = Date().addingTimeInterval(4)
            func remaining() -> TimeInterval {
                deadline.timeIntervalSinceNow - 0.3
            }
            if remaining() > 0.2 {
                _ = try? await core.call(
                    method: "tun.stop", params: [:],
                    timeout: min(2.5, remaining()))
            }
            if remaining() > 0.2 {
                _ = try? await core.call(
                    method: "engine.stop", params: [:],
                    timeout: min(1.5, remaining()))
            } else {
                core.appendLog("stop 总预算已耗尽，跳过 engine.stop"
                    + "（tun.stop 已顺带停 listeners）")
            }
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
    //   {"cmd":"traffic"}                                 {up,down,totalUp,totalDown,onlyProxy:false,
    //                                                     splitKnown,proxyUp?,proxyDown?,directUp?,directDown?}
    //   {"cmd":"traffic","onlyProxy":true}                代理分流同四字段+onlyProxy:true；
    //                                                     无样本回 error，不拿未过滤总量冒充
    //   {"cmd":"logs","limit":200,"level":"warning","sinceSeq":N}
    //                                                     {logs:[String],entries:[{seq,level,time,text,source}],
    //                                                     startupLogs,startupEntries:[{seq,…}],
    //                                                     latestSeq,gap}（sinceSeq 增量；gap=true 须全量重拉）
    //   {"cmd":"providers"} / {"cmd":"provider.list"}     {providers:[…],total,truncated}（provider.list）
    //   {"cmd":"provider","name":"…"}                     {provider:{…}|null,found}（provider.get）
    //   {"cmd":"updateProvider","name":"…"}               {name,updated:true,…}（provider.update，下载可久）
    //   {"cmd":"sideLoadProvider","name":"…","data":"…"}  {name,sideLoaded:true,bytes}（provider.sideLoad）
    //   {"cmd":"providerHealthCheck","name":"…"}          {name,…}（provider.healthCheck）
    //   {"cmd":"rules","limit":2000,"offset":0}           {rules:[…],total,shown,truncated}（rule.list）
    //   {"cmd":"updateGeo","kind":"MMDB"}                 {type,updated:true}（geo.update；
    //                                                     kind/type/name 任一，geoip→MMDB 等别名归一）
    //   {"cmd":"clearDnsCache","flushFakeIp":false}       {cleared:true,flushedFakeIp}（dns.clearCache）
    //   {"cmd":"flushFakeIp"}                             {flushed:true}（dns.flushFakeIp）
    //   {"cmd":"proxyDefinition","name":"…"}              {name,found,proxy:{…}|null,definition:同}
    //                                                     （proxy.definition；未找到 found:false 不报错）
    //   以上转发命令另认 RPC 名别名（provider.update/rule.list/geo.update/
    //   dns.clearCache/proxy.definition 等）与 Dart 方法名，见 switch。
    //   {"cmd":"proxies"}                                 归一化 {groups:[{name,type,now,all:[{name,type}]}]}
    //                                                     （核心 {order,groups,nodes} 数组/字典双容错）
    //   {"cmd":"select","group":"…","name":"…"}           {changed,seq,group,name}（name 空串=清除）
    //   {"cmd":"mode"} / {"cmd":"mode","mode":"rule"}     {mode,seq?}（rule|global|direct 热切换）
    //   {"cmd":"connections","limit":256,"offset":0}      {connections:[…],total,shown,offset,limit,
    //                                                     truncated,responseTruncated,cacheDropped,…}
    //                                                     无 offset 回最新 limit 条；带 offset 按
    //                                                     插入序分页（offset+=shown 直到 shown=0）
    //   {"cmd":"closeConnection","id":"…"}                {closed:1,id}
    //   {"cmd":"closeConnections","ids":[…]}              {closed:N,ids:[…]} 批量（connection.close）；
    //                                                     无 ids 或 all:true = 全关 {closedAll:true,closed:N}
    //   {"cmd":"closeAllConnections"}                     {closedAll:true}
    //   {"cmd":"trafficReset"} / {"cmd":"traffic.reset"}    {reset:true}（traffic.reset，累计清零）
    //   {"cmd":"usageTake"} / {"cmd":"usage.take"}          {id,entries:[{slot,app,domain,host,node,
    //                                                     direct,up,down}],total,truncated}（usage.take）
    //   {"cmd":"usageAck","id":N} / {"cmd":"usage.ack"}     {acked:true,id}（usage.ack 两阶段确认）
    //   {"cmd":"usageStop"} / {"cmd":"usage.stop"}          {stopped:true}（usage.stop）
    //   {"cmd":"capabilities"} / {"cmd":"core.capabilities"} 核心能力表原样（core.capabilities）
    //   {"cmd":"validate","path":"…"?} / {"cmd":"config.validate"}
    //                                                     {issues:[…],…}（config.validate {profile:{path}}；
    //                                                     无 path 校验当前生效 profile）
    //   {"cmd":"validateProxies","proxies":[…]}           {issues:[{index,message}]}（validate.proxies）
    //   {"cmd":"validateFilters","filters":[…]}           {issues:[{index,message}]}（validate.filters）
    //   {"cmd":"probeOutboundIp","proxy":"…","urls":[…],"timeout":8000,"reuse":"…"?}
    //                                                     出口 IP 探测原样转发 probe.outboundIp
    //                                                     {url,body,delay,chains,error?,route?,reused,epoch,version}
    //   {"cmd":"probeServices","proxy":"…","names":[…],"timeout":8000}
    //                                                     服务解锁探测转发 probe.services {items:[…]}
    //   {"cmd":"delays","names":[…]?,"limit":512}          {delays:[{name,value,url?,time}],total,
    //                                                     subscribed}（events.watch delay 缓存）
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
                // 只补 traffic：connection/log 是需求门控流，status
                // 轮询不算需求，否则门控被轮询永久续命。
                Task { [weak self] in
                    await self?.ensureStream(.traffic)
                    await self?.ensureStream(.trafficProxy)
                }
                return Self.response(ok: true, result: statusObject())
            case "traffic":
                return Self.response(
                    ok: true, result: try trafficObject(request))
            case "logs":
                return Self.response(ok: true, result: logsObject(request))
            case "proxies":
                let data = try await core.call(method: "proxy.groups", params: [:], timeout: 10)
                return Self.response(ok: true, result: Self.normalizeProxyGroups(data))
            case "select":
                return Self.response(ok: true, result: try await selectProxy(request))
            case "mode", "setMode", "getMode":
                return Self.response(ok: true, result: try await handleMode(request))
            case "connections":
                return Self.response(
                    ok: true, result: await connectionsObject(request))
            case "providers", "providerList", "provider.list":
                return Self.response(
                    ok: true, result: try await providerList(request))
            case "provider", "providerInfo", "provider.get":
                return Self.response(
                    ok: true, result: try await providerGet(request))
            case "updateProvider", "provider.update":
                return Self.response(
                    ok: true, result: try await providerUpdate(request))
            case "sideLoadProvider", "providerSideLoad", "provider.sideLoad":
                return Self.response(
                    ok: true, result: try await providerSideLoad(request))
            case "providerHealthCheck", "healthCheckProvider",
                 "provider.healthCheck":
                return Self.response(
                    ok: true, result: try await providerHealthCheck(request))
            case "rules", "ruleList", "rule.list":
                return Self.response(
                    ok: true, result: try await ruleList(request))
            case "updateGeo", "geoUpdate", "geo.update":
                return Self.response(
                    ok: true, result: try await geoUpdate(request))
            case "clearDnsCache", "clearDNSCache", "dns.clearCache":
                return Self.response(
                    ok: true, result: try await dnsClearCache(request))
            case "flushFakeIp", "dns.flushFakeIp":
                return Self.response(
                    ok: true, result: try await dnsFlushFakeIp())
            case "proxyDefinition", "proxy.definition":
                return Self.response(
                    ok: true, result: try await proxyDefinition(request))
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
                connectionsDropped = 0
                recentEnded = []
                stateLock.unlock()
                return Self.response(ok: true, result: ["closedAll": true, "closed": count])
            case "closeConnections", "connection.close":
                return Self.response(
                    ok: true, result: try await closeConnections(request))
            case "trafficReset", "resetTraffic", "traffic.reset":
                return Self.response(
                    ok: true, result: try await trafficReset())
            case "usageTake", "takeUsage", "usage.take":
                return Self.response(
                    ok: true, result: try await usageTake(request))
            case "usageAck", "ackUsage", "usage.ack":
                return Self.response(
                    ok: true, result: try await usageAck(request))
            case "usageStop", "stopUsage", "usage.stop":
                return Self.response(
                    ok: true, result: try await usageStop())
            case "capabilities", "core.capabilities":
                return Self.response(
                    ok: true, result: try await forwardRPC(
                        "core.capabilities", params: [:], timeout: 10))
            case "validate", "validateConfig", "config.validate":
                return Self.response(
                    ok: true, result: try await validateConfig(request))
            case "validateProxies", "validate.proxies":
                return Self.response(
                    ok: true, result: try await validateProxies(request))
            case "validateFilters", "validate.filters":
                return Self.response(
                    ok: true, result: try await validateFilters(request))
            case "delays":
                return Self.response(ok: true, result: delaysObject(request))
            case "delay":
                return Self.response(ok: true, result: try await handleDelay(request))
            case "probeOutboundIp", "probe.outboundIp", "outboundIp":
                return Self.response(
                    ok: true, result: try await probeOutboundIp(request))
            case "probeServices", "probe.services", "checkServices":
                return Self.response(
                    ok: true, result: try await probeServices(request))
            case "settings":
                return Self.response(ok: true, result: try await handleSettings(request))
            default:
                return Self.response(ok: false, error: "未知 cmd：\(cmd)")
            }
        } catch {
            return Self.response(ok: false, error: error.localizedDescription)
        }
    }

    // MARK: traffic / logs（缓存读，onlyProxy 分流 + 结构化日志）

    /// traffic 命令：无参回全量（有 onlyProxy 样本时附分流总量
    /// proxyUp/proxyDown/directUp/directDown 与 splitKnown）；
    /// onlyProxy:true 回代理分流样本，无样本抛错——绝不拿未过滤
    /// 总量冒充，主 App 据 error 走模式兜底（direct/global 判定），
    /// 用量分流不会记反。
    private func trafficObject(_ request: [String: Any]) throws -> [String: Any] {
        let onlyProxy = Self.boolValue(request["onlyProxy"])
            ?? Self.boolValue(request["onlyStatisticsProxy"]) ?? false
        // 补订异步进行，不让订阅重试拖住流量响应（主 App 15s 超时）。
        Task { [weak self] in
            await self?.ensureStream(.traffic)
            await self?.ensureStream(.trafficProxy)
        }
        stateLock.lock()
        let total = latestTraffic
        let proxy = latestProxyTraffic
        let kind: StreamKind = onlyProxy ? .trafficProxy : .traffic
        let diag = streamDiag[kind.rawValue] ?? StreamDiag()
        let subscribed = streamRequestIDs[kind.rawValue] != nil
        stateLock.unlock()
        if onlyProxy {
            guard let proxy else {
                throw CommandError(
                    "onlyProxy 流量样本未就绪（subscribed=\(subscribed) "
                    + "events=\(diag.events) unparsed=\(diag.unparsed)），"
                    + "不回未过滤总量冒充代理流量")
            }
            var result = Self.zeroTraffic
            for (key, value) in proxy { result[key] = value }
            result["onlyProxy"] = true
            result["splitKnown"] = true
            result["hasSample"] = true
            result["subscribed"] = subscribed
            result["events"] = diag.events
            result["unparsed"] = diag.unparsed
            return result
        }
        var result = Self.zeroTraffic
        if let total {
            for (key, value) in total { result[key] = value }
        }
        result["onlyProxy"] = false
        // 分流总量：代理样本存在且不超过全量才附（两流采样时刻可差
        // 1s，代理总量偶超全量时宁可不附，主 App 再走 onlyProxy 探针）。
        var splitKnown = false
        if let total, let proxy,
           let totalUp = Self.numberValue(total, keys: ["totalUp"])?.int64Value,
           let totalDown = Self.numberValue(total, keys: ["totalDown"])?.int64Value,
           let proxyUp = Self.numberValue(proxy, keys: ["totalUp"])?.int64Value,
           let proxyDown = Self.numberValue(proxy, keys: ["totalDown"])?.int64Value,
           proxyUp <= totalUp, proxyDown <= totalDown {
            result["proxyUp"] = NSNumber(value: proxyUp)
            result["proxyDown"] = NSNumber(value: proxyDown)
            result["directUp"] = NSNumber(value: totalUp - proxyUp)
            result["directDown"] = NSNumber(value: totalDown - proxyDown)
            splitKnown = true
        }
        result["splitKnown"] = splitKnown
        // 无样本显式标记：四字段此时是占位零而非实测零，主 App 据
        // hasSample=false 保留上一样本/不入账，不再造零读数。
        result["hasSample"] = total != nil
        // 诊断随行：恒 0 时主 App/Flutter 可直接看到订阅与事件状态。
        result["subscribed"] = subscribed
        result["events"] = diag.events
        result["unparsed"] = diag.unparsed
        result["failures"] = diag.failures
        if let streamError = diag.lastError {
            result["streamError"] = streamError
        }
        return result
    }

    /// logs 命令：字符串行（旧口径）+ 结构化 entries + startup 两份
    /// 同行。level 可选过滤（debug/info/warning/error/silent，
    /// 未知级保留）；不带 level 全回，兼容原型 App。
    private func logsObject(_ request: [String: Any]) -> [String: Any] {
        // logs 命令即需求：续命门控并按需补订（异步，本次先回环内
        // 已有条目，核心新日志下一轮增量带出）。
        touchStreamDemand(.log)
        Task { [weak self] in await self?.ensureStream(.log) }
        let limit = min(max(Self.intValue(request["limit"]) ?? 200, 1), 500)
        var minSeverity: Int?
        var levelName: String?
        if let rawLevel = request["level"] as? String, !rawLevel.isEmpty {
            levelName = ConcordCore.normalizeLogLevel(rawLevel)
            minSeverity = ConcordCore.logSeverity(rawLevel)
        }
        let sinceSeq = Self.intValue(request["sinceSeq"])
            .flatMap { $0 >= 0 ? UInt64($0) : nil }
        let recent = core.recentLogs(
            limit: limit, minSeverity: minSeverity, sinceSeq: sinceSeq)
        let startup = startupSnapshot(minSeverity: minSeverity)
        var result: [String: Any] = [
            "logs": recent.lines,
            "entries": recent.entries,
            "startupLogs": startup.lines,
            "startupEntries": startup.entries,
            "latestSeq": NSNumber(value: recent.latestSeq),
            "gap": recent.gap,
            "hasMore": recent.hasMore,
        ]
        if let sinceSeq {
            result["sinceSeq"] = NSNumber(value: sinceSeq)
        }
        if let levelName { result["level"] = levelName }
        return result
    }

    /// delays 命令：events.watch delay 事件缓存（+ delay 命令结果）。
    /// subscribed=false 表示事件流没订上，缓存可能陈旧/为空，
    /// 不冒充「节点无延迟」。
    private func delaysObject(_ request: [String: Any]) -> [String: Any] {
        Task { [weak self] in await self?.ensureStream(.events) }
        let limit = min(max(Self.intValue(request["limit"])
            ?? CacheLimit.delays, 1), CacheLimit.delays)
        let wanted = (request["names"] as? [Any])?
            .compactMap { $0 as? String }
        stateLock.lock()
        var entries = delayOrder.compactMap { delaysByName[$0] }
        let subscribed = streamRequestIDs[StreamKind.events.rawValue] != nil
        stateLock.unlock()
        if let wanted, !wanted.isEmpty {
            let wantedSet = Set(wanted)
            entries = entries.filter {
                wantedSet.contains($0["name"] as? String ?? "")
            }
        }
        let total = entries.count
        return [
            "delays": Array(entries.suffix(limit)),
            "total": total,
            "truncated": total > limit,
            "subscribed": subscribed,
        ]
    }

    // MARK: 核心 RPC 转发（provider / rule / geo / dns / proxy 定义）
    //
    // 参数口径对齐上游 FlClash Dart rpc_core_api 与 docs/concord-ios-api：
    // provider.list {}→{providers:[…]}、provider.get/update/healthCheck
    // {name}、provider.sideLoad {name,data}、rule.list {}→{rules:[…]}、
    // geo.update {type:MMDB|ASN|GEOSITE}、dns.clearCache/flushFakeIp {}、
    // proxy.definition {name}→{proxy:{…}}。核心错误原样上抛为
    // {ok:false,error}，不空成功；下载类（update/geo/healthCheck）
    // RPC 超时放宽，主 App 通道超时须同步放宽（见 README）。

    /// 转发一次 unary RPC，结果归一为字典（数组/标量包 result 键）。
    private func forwardRPC(
        _ method: String, params: [String: Any], timeout: TimeInterval
    ) async throws -> [String: Any] {
        let data = try await core.call(
            method: method, params: params, timeout: timeout)
        if let object = Self.jsonDictionary(from: data) {
            return object
        }
        if let raw = try? JSONSerialization.jsonObject(with: data) {
            return ["result": raw]
        }
        return [:]
    }

    /// 出口 IP 探测：转发核心 probe.outboundIp，结果平铺原样回
    /// （url/body/delay/chains/error/route/reused + 顶层 epoch/version
    /// stamp，与上游 OutboundIp.fromJson 同形状）。旧版无此命令，
    /// 主 App 只能写死「不支持」，检测页恒空。
    private func probeOutboundIp(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        let proxy = try Self.nameParam(request, cmd: "probeOutboundIp")
        let urls = Self.stringList(request["urls"], key: "urls").items
            .filter { !$0.isEmpty }
        guard !urls.isEmpty else {
            throw CommandError("probeOutboundIp 需要 urls")
        }
        let timeoutMs = min(max(Self.intValue(request["timeout"]) ?? 8000, 100), 60000)
        var params: [String: Any] = [
            "proxy": proxy, "urls": urls, "timeout": timeoutMs,
        ]
        if let reuse = request["reuse"] as? String, !reuse.isEmpty {
            params["reuse"] = reuse
        }
        return try await forwardRPC(
            "probe.outboundIp", params: params,
            timeout: TimeInterval(timeoutMs) / 1000 + 10)
    }

    /// 服务解锁探测：转发核心 probe.services，回 {items:[…]}，
    /// 每项形状与上游 ServiceItem.fromJson 对齐（name/status/region/
    /// ip/delay/chains/checkedAt + 顶层 epoch/version）。核心若回裸
    /// 数组包一层 items，不让主 App 解析到空列表冒充无结果。
    private func probeServices(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        let proxy = try Self.nameParam(request, cmd: "probeServices")
        let names = Self.stringList(request["names"], key: "names").items
            .filter { !$0.isEmpty }
        guard !names.isEmpty else {
            throw CommandError("probeServices 需要 names")
        }
        let timeoutMs = min(max(Self.intValue(request["timeout"]) ?? 8000, 100), 60000)
        var result = try await forwardRPC(
            "probe.services",
            params: ["proxy": proxy, "names": names, "timeout": timeoutMs],
            timeout: TimeInterval(timeoutMs) / 1000 + 10)
        if result["items"] == nil, let array = result["result"] as? [Any] {
            result = ["items": array]
        }
        guard result["items"] is [Any] else {
            throw CommandError("probe.services 返回缺少 items，无法解析服务检测结果")
        }
        return result
    }

    private static func nameParam(
        _ request: [String: Any], cmd: String
    ) throws -> String {
        for key in ["name", "provider", "proxy"] {
            if let name = request[key] as? String, !name.isEmpty {
                return name
            }
        }
        throw CommandError("\(cmd) 需要 name")
    }

    private func providerList(_ request: [String: Any]) async throws -> [String: Any] {
        var result = try await forwardRPC(
            "provider.list", params: [:], timeout: 15)
        // 形状容错：{providers:[…]} 为准，裸数组包一层。
        if result["providers"] == nil, let array = result["result"] as? [Any] {
            result = ["providers": array]
        }
        let providers = result["providers"] as? [Any] ?? []
        let limit = min(max(Self.intValue(request["limit"]) ?? 512, 1), 512)
        result["providers"] = Array(providers.prefix(limit))
        result["total"] = providers.count
        result["truncated"] = providers.count > limit
        return result
    }

    private func providerGet(_ request: [String: Any]) async throws -> [String: Any] {
        let name = try Self.nameParam(request, cmd: "provider")
        do {
            let info = try await forwardRPC(
                "provider.get", params: ["name": name], timeout: 15)
            // 核心直回 ProviderInfo 对象；平铺字段 + provider 键双给，
            // 主 App 两种读法都行。
            var result = info
            result["provider"] = info
            result["found"] = true
            return result
        } catch let error as ConcordError where error.rpcKind == "not_found" {
            return ["name": name, "found": false, "provider": NSNull()]
        }
    }

    private func providerUpdate(_ request: [String: Any]) async throws -> [String: Any] {
        let name = try Self.nameParam(request, cmd: "updateProvider")
        core.appendLog("provider.update 请求：\(name)")
        var result = try await forwardRPC(
            "provider.update", params: ["name": name], timeout: 120)
        result["name"] = name
        result["updated"] = true
        return result
    }

    private func providerSideLoad(_ request: [String: Any]) async throws -> [String: Any] {
        let name = try Self.nameParam(request, cmd: "sideLoadProvider")
        guard let data = request["data"] as? String, !data.isEmpty else {
            throw CommandError("sideLoadProvider 需要非空 data")
        }
        // sendProviderMessage 体积有限，超限明说不截断冒充完整下发。
        guard data.utf8.count <= 8_000_000 else {
            throw CommandError(
                "sideLoadProvider data 过大（\(data.utf8.count) 字节，上限 8MB）")
        }
        var result = try await forwardRPC(
            "provider.sideLoad",
            params: ["name": name, "data": data], timeout: 60)
        result["name"] = name
        result["sideLoaded"] = true
        result["bytes"] = data.utf8.count
        return result
    }

    private func providerHealthCheck(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        let name = try Self.nameParam(request, cmd: "providerHealthCheck")
        var params: [String: Any] = ["name": name]
        // 可选透传：主 App 给了才带，不猜核心默认值。
        if let url = request["url"] as? String, !url.isEmpty {
            params["url"] = url
        }
        if let timeout = Self.intValue(request["timeout"]), timeout > 0 {
            params["timeout"] = timeout
        }
        var result = try await forwardRPC(
            "provider.healthCheck", params: params, timeout: 120)
        result["name"] = name
        result["healthChecked"] = true
        return result
    }

    private func ruleList(_ request: [String: Any]) async throws -> [String: Any] {
        var result = try await forwardRPC(
            "rule.list", params: [:], timeout: 30)
        if result["rules"] == nil, let array = result["result"] as? [Any] {
            result = ["rules": array]
        }
        // 规则可达数千条：默认回前 2000 + truncated/total，
        // 主 App 带 offset/limit 分页取全（上限 10000/页）。
        let rules = result["rules"] as? [Any] ?? []
        let limit = min(max(Self.intValue(request["limit"]) ?? 2000, 1), 10000)
        let offset = min(max(Self.intValue(request["offset"]) ?? 0, 0),
                         rules.count)
        let shown = Array(rules[offset..<min(offset + limit, rules.count)])
        result["rules"] = shown
        result["total"] = rules.count
        result["shown"] = shown.count
        result["offset"] = offset
        result["limit"] = limit
        result["truncated"] = offset + shown.count < rules.count
        return result
    }

    private func geoUpdate(_ request: [String: Any]) async throws -> [String: Any] {
        let raw = (request["kind"] as? String)
            ?? (request["type"] as? String)
            ?? (request["name"] as? String) ?? ""
        // 归一到核心口径 MMDB/ASN/GEOSITE（文档 geo.update {type}）；
        // Dart GeoResource.name 本就是此口径，geoip/geosite 等别名兜底。
        let type: String
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "mmdb", "geoip", "geo-ip", "country": type = "MMDB"
        case "asn", "geoasn", "geo-asn": type = "ASN"
        case "geosite", "geo-site", "site": type = "GEOSITE"
        default:
            throw CommandError(
                "updateGeo 需要 kind/type 为 MMDB/ASN/GEOSITE，收到：\(raw)")
        }
        core.appendLog("geo.update 请求：\(type)")
        var result = try await forwardRPC(
            "geo.update", params: ["type": type], timeout: 180)
        result["type"] = type
        result["updated"] = true
        return result
    }

    private func dnsClearCache(_ request: [String: Any]) async throws -> [String: Any] {
        var result = try await forwardRPC(
            "dns.clearCache", params: [:], timeout: 15)
        result["cleared"] = true
        result["flushedFakeIp"] = false
        if Self.boolValue(request["flushFakeIp"]) == true {
            // 清缓存后顺带刷 fake-ip 映射；第二步失败如实抛错，
            // 不报整单成功（缓存已清的事实进 error 文案）。
            do {
                _ = try await forwardRPC(
                    "dns.flushFakeIp", params: [:], timeout: 15)
                result["flushedFakeIp"] = true
            } catch {
                throw CommandError(
                    "DNS 缓存已清，但 fake-ip 刷新失败："
                    + error.localizedDescription)
            }
        }
        return result
    }

    private func dnsFlushFakeIp() async throws -> [String: Any] {
        var result = try await forwardRPC(
            "dns.flushFakeIp", params: [:], timeout: 15)
        result["flushed"] = true
        return result
    }

    private func proxyDefinition(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        let name = try Self.nameParam(request, cmd: "proxyDefinition")
        do {
            let result = try await forwardRPC(
                "proxy.definition", params: ["name": name], timeout: 15)
            // 核心口径 {proxy:{…定义}}；definition 同键双给。
            let definition = (result["proxy"] as? [String: Any]) ?? result
            return [
                "name": name,
                "found": true,
                "proxy": definition,
                "definition": definition,
            ]
        } catch let error as ConcordError where error.rpcKind == "not_found" {
            // 未找到不是通道错误：found:false + null，主 App 按
            // proxyDefinition 可空口径处理。
            return [
                "name": name,
                "found": false,
                "proxy": NSNull(),
                "definition": NSNull(),
            ]
        }
    }

    // MARK: traffic.reset / usage / validate 转发
    //
    // 口径：traffic.reset {}、usage.take {}→{id,entries:[{slot,app,
    // domain,host,node,direct,up,down}]}、usage.ack {id}、usage.stop {}
    // （docs 第 4 节 + 上游 rpc_core_api/dto 对齐）；config.validate
    // {profile:{path}}→issues（docs）；validate.proxies {proxies}/
    // validate.filters {filters}→{issues:[{index,message}]}（上游
    // rpc_core_api，docs 只列方法名）。核心错误原样上抛，不空成功。

    private func trafficReset() async throws -> [String: Any] {
        var result = try await forwardRPC(
            "traffic.reset", params: [:], timeout: 10)
        // 双缓存累计同步清零（速率保留，下一样本覆盖），免得 reset
        // 后 traffic 命令还回旧累计误导用量统计。
        stateLock.lock()
        for key in ["totalUp", "totalDown"] {
            latestTraffic?[key] = 0
            latestProxyTraffic?[key] = 0
        }
        stateLock.unlock()
        result["reset"] = true
        return result
    }

    private func usageTake(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        var result = try await forwardRPC(
            "usage.take", params: [:], timeout: 15)
        let entries = result["entries"] as? [Any] ?? []
        let limit = min(max(Self.intValue(request["limit"]) ?? 10000, 1),
                        10000)
        result["entries"] = Array(entries.prefix(limit))
        result["total"] = entries.count
        result["truncated"] = entries.count > limit
        // truncated 时主 App 不应 ack（ack 后核心丢弃整批，未取全
        // 的条目就没了）；带更大 limit 重 take 同一批再 ack。
        return result
    }

    private func usageAck(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        guard let id = Self.intValue(request["id"]) else {
            throw CommandError("usageAck 需要 id（usageTake 回的批次 id）")
        }
        var result = try await forwardRPC(
            "usage.ack", params: ["id": id], timeout: 10)
        result["acked"] = true
        result["id"] = id
        return result
    }

    private func usageStop() async throws -> [String: Any] {
        var result = try await forwardRPC(
            "usage.stop", params: [:], timeout: 10)
        result["stopped"] = true
        return result
    }

    private func validateConfig(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        let nested = Self.jsonDictionary(request["profile"])
        var path = (request["path"] as? String)
            ?? (request["profilePath"] as? String)
            ?? (nested?["path"] as? String)
        if path == nil || path?.isEmpty == true {
            stateLock.lock()
            path = currentProfilePath
            stateLock.unlock()
        }
        guard let path, !path.isEmpty else {
            throw CommandError(
                "validate 需要 path，且当前无生效 profile 可默认校验"
                + "（隧道未启动或配置 fallback 中）")
        }
        var result = try await forwardRPC(
            "config.validate",
            params: ["profile": ["path": path]], timeout: 30)
        result["path"] = path
        if result["issues"] == nil { result["issues"] = [Any]() }
        return result
    }

    private func validateProxies(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        guard let proxies = request["proxies"] as? [Any],
              !proxies.isEmpty else {
            throw CommandError("validateProxies 需要非空 proxies 数组")
        }
        guard proxies.count <= 512 else {
            throw CommandError(
                "validateProxies 单次上限 512 个，收到 \(proxies.count)")
        }
        return try await forwardRPC(
            "validate.proxies", params: ["proxies": proxies], timeout: 30)
    }

    private func validateFilters(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        guard let filters = request["filters"] as? [Any],
              !filters.isEmpty,
              filters.allSatisfy({ $0 is String }) else {
            throw CommandError("validateFilters 需要非空 filters 字符串数组")
        }
        guard filters.count <= 512 else {
            throw CommandError(
                "validateFilters 单次上限 512 条，收到 \(filters.count)")
        }
        return try await forwardRPC(
            "validate.filters", params: ["filters": filters], timeout: 30)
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
        stateLock.lock()
        let fallback = fallbackFailClosed
        stateLock.unlock()
        if fallback != nil && mode != "rule" {
            // fallback 保活中切 direct/global 会绕过 MATCH,REJECT
            // 兜底（或在空配置上直连）。用户显式操作不拦，但明说。
            let note = "当前配置 fallback 保活中，切 \(mode) 模式将绕过"
                + "兜底拒绝规则，流量可能直连；修好订阅重启后恢复"
            result["warning"] = note
            addWarning(note)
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
        if applied.contains("ipv6") {
            // ipv6 热改只改核心 config.patch：NE 双栈默认路由/v6 地址/
            // DNS 与 tun.start address 启动时定版不随热改变。关 ipv6
            // 时 v6 流量仍进隧道由核心处置（不回 AAAA/拒绝），开
            // ipv6 时若订阅 dns.ipv6 未同步也可能不一致——明说，
            // 完整切换须重启隧道。
            let flag = Self.boolValue(fields["ipv6"])
            let note = "settings.ipv6 已热改核心（\(flag.map { $0 ? "开" : "关" } ?? "?")），"
                + "但 NE 双栈路由/地址/DNS 不随热改变化，完整生效"
                + "（含 dns.ipv6 同步）须重启隧道"
            warnings.append(note)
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
                touchStreamDemand(.log)
                if let oldLogStream { core.cancelStream(requestID: oldLogStream) }
                await subscribeStream(.log, generation: gen)
            }
        }
        // 回读核心真值确认；读不到就回请求值并标 confirmed=false，不假装已确认。
        if let refreshed = await fetchGeneral() {
            var refreshedSettings = Self.settingsFromGeneral(refreshed)
            stateLock.lock()
            refreshedSettings["sniffing"] = currentSniffing
            refreshedSettings["sniff"] = currentSniffing
            stateLock.unlock()
            result["settings"] = refreshedSettings
            result["confirmed"] = true
        } else {
            result["settings"] = fields
            result["confirmed"] = false
        }
        return result
    }

    /// settings 字段 → 逐项 config.patch 参数。只映射文档明确可控项；
    /// sniffing 上游 config.patch 无此字段（只落启动 YAML 的
    /// sniffer.enable），热改明说须重启，不探 general 猜字段。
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
                if boolValue(value) != nil {
                    // 定版：嗅探只在启动时落 YAML sniffer.enable，
                    // config.patch 无此字段，热改不生效、须重启隧道。
                    skipped.append("settings.\(key) 只在启动时落 YAML "
                        + "sniffer.enable 生效，改后重启隧道")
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
                 "dnsMode", "includeAllNetworks":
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

    /// connections 命令：缓存上限 512、单响应默认 256（上限 512）。
    /// 无 offset 回最新 limit 条（旧口径）；带 offset 按插入序分页，
    /// 主 App offset+=shown 续取直到 shown=0 或 offset+shown>=total。
    /// truncated=本响应没回全或缓存曾淘汰（cacheDropped>0）；
    /// responseTruncated 只表本页截断，分页取全后仍可能 truncated
    /// （淘汰过的连接已不在缓存，核心才是真相）。
    private func connectionsObject(
        _ request: [String: Any]
    ) async -> [String: Any] {
        touchStreamDemand(.connection)
        // 连接流没订上（如 apply 前订阅失败）时按需补订，拿到快照再回。
        stateLock.lock()
        let subscribed = streamRequestIDs[StreamKind.connection.rawValue] != nil
        let gen = generation
        stateLock.unlock()
        if !subscribed {
            await subscribeStream(.connection, generation: gen)
        }
        let limit = min(
            max(Self.intValue(request["limit"])
                ?? CacheLimit.connectionsInResponse, 1),
            CacheLimit.connections)
        stateLock.lock()
        defer { stateLock.unlock() }
        let total = connectionOrder.count
        let offset: Int
        let shownIDs: [String]
        if let rawOffset = Self.intValue(request["offset"]) {
            offset = min(max(rawOffset, 0), total)
            shownIDs = Array(
                connectionOrder[offset..<min(offset + limit, total)])
        } else {
            shownIDs = Array(connectionOrder.suffix(limit))
            offset = total - shownIDs.count
        }
        let shown = shownIDs.compactMap { connectionsByID[$0] }
        var result: [String: Any] = [
            "connections": shown,
            "total": total,
            "shown": shown.count,
            "offset": offset,
            "limit": limit,
            "responseTruncated": offset + shown.count < total,
            "cacheDropped": connectionsDropped,
            "truncated": offset + shown.count < total
                || connectionsDropped > 0,
        ]
        for (key, value) in connectionTotals {
            result[key] = value
        }
        if !recentEnded.isEmpty {
            result["ended"] = recentEnded
        }
        return result
    }

    private func closeConnection(_ request: [String: Any]) async throws -> [String: Any] {
        touchStreamDemand(.connection)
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

    /// 批量关连接：ids 数组一次 connection.close {ids:[…]}（核心
    /// 口径），不逐条 RPC；无 ids 或 all:true 全关（上游
    /// closeConnections() 无参=全关同口径）。ids 上限 512，
    /// 元素须为字符串/数字 id，非法元素整单拒绝不部分执行。
    private func closeConnections(
        _ request: [String: Any]
    ) async throws -> [String: Any] {
        touchStreamDemand(.connection)
        let rawIDs = request["ids"] as? [Any]
        if Self.boolValue(request["all"]) == true || rawIDs == nil {
            _ = try await core.call(
                method: "connection.close", params: ["all": true],
                timeout: 10)
            stateLock.lock()
            let count = connectionOrder.count
            connectionsByID = [:]
            connectionOrder = []
            connectionsDropped = 0
            recentEnded = []
            stateLock.unlock()
            return ["closedAll": true, "closed": count]
        }
        guard let rawIDs, !rawIDs.isEmpty else {
            throw CommandError(
                "closeConnections 需要非空 ids 数组，或 all:true 全关")
        }
        guard rawIDs.count <= CacheLimit.connections else {
            throw CommandError(
                "closeConnections 单次上限 \(CacheLimit.connections) 个 id，"
                + "收到 \(rawIDs.count)，请分批")
        }
        var ids: [String] = []
        for raw in rawIDs {
            guard let id = Self.idString(raw) else {
                throw CommandError(
                    "closeConnections ids 元素须为字符串/数字 id")
            }
            if !ids.contains(id) { ids.append(id) }
        }
        // 原样透传（去重后按字符串键对应回原值，数字 id 不转字符串）。
        var seen: Set<String> = []
        let payload: [Any] = rawIDs.filter { raw in
            guard let id = Self.idString(raw) else { return false }
            return seen.insert(id).inserted
        }
        _ = try await core.call(
            method: "connection.close", params: ["ids": payload],
            timeout: 10)
        for id in ids { removeConnection(id: id) }
        return ["closed": ids.count, "ids": payload]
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

        for item in results {
            cacheDelay(name: item.name, value: item.value, url: url)
        }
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
            guard let value = Self.intValue(object["value"]) else {
                // 缺 value 不是测速失败读数：带 error 回，主 App 不再
                // 把 -2 当节点不可达展示。
                return DelayResult(
                    index: index, name: name, value: -2,
                    error: "delay.test 返回缺少 value：\(String(describing: object.keys.sorted()))")
            }
            let coreError = (object["error"] as? String)
                .flatMap { $0.isEmpty ? nil : $0 }
            return DelayResult(
                index: index, name: name, value: value, error: coreError)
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
        var nodeProviderByName: [String: String] = [:]
        var nodeNamesInOrder: [String] = []
        if let nodes = object["nodes"] as? [Any] {
            for item in nodes {
                if let node = item as? [String: Any],
                   let nodeName = node["name"] as? String, !nodeName.isEmpty {
                    nodeNamesInOrder.append(nodeName)
                    if let nodeType = node["type"] as? String {
                        nodeTypeByName[nodeName] = nodeType
                    }
                    if let provider = node["provider"] as? String,
                       !provider.isEmpty {
                        nodeProviderByName[nodeName] = provider
                    }
                } else if let nodeName = item as? String, !nodeName.isEmpty {
                    nodeNamesInOrder.append(nodeName)
                }
            }
        } else if let nodes = object["nodes"] as? [String: Any] {
            for nodeName in nodes.keys.sorted() {
                nodeNamesInOrder.append(nodeName)
                if let node = nodes[nodeName] as? [String: Any] {
                    if let nodeType = node["type"] as? String {
                        nodeTypeByName[nodeName] = nodeType
                    }
                    if let provider = node["provider"] as? String,
                       !provider.isEmpty {
                        nodeProviderByName[nodeName] = provider
                    }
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
                    var entry: [String: Any] = [
                        "name": memberName,
                        "type": nodeTypeByName[memberName] ?? "",
                    ]
                    if let provider = nodeProviderByName[memberName] {
                        entry["provider"] = provider
                    }
                    members.append(entry)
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
                    if let provider = (member["provider"] as? String)
                        ?? nodeProviderByName[memberName],
                       !provider.isEmpty {
                        entry["provider"] = provider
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
            // GroupInfo 其余字段透传（上游 dto 口径）：hidden/icon/
            // fixed/expectedStatus/emptyFallback，核心给了才带，
            // 不编造默认值（hidden 缺失≠false 的判断留给主 App）。
            for key in ["hidden", "icon", "fixed", "expectedStatus",
                        "emptyFallback"] {
                if let value = group[key], !(value is NSNull) {
                    normalizedGroup[key] = value
                }
            }
            normalized.append(normalizedGroup)
        }

        if normalized.isEmpty && !nodeNamesInOrder.isEmpty {
            normalized.append([
                "name": "GLOBAL",
                "type": "select",
                "now": "DIRECT",
                "all": nodeNamesInOrder.map { nodeName -> [String: Any] in
                    var entry: [String: Any] = [
                        "name": nodeName,
                        "type": nodeTypeByName[nodeName] ?? "",
                    ]
                    if let provider = nodeProviderByName[nodeName] {
                        entry["provider"] = provider
                    }
                    return entry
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
        var settings = Self.settingsFromGeneral(object)
        // sniffing 不在 config.general 里（patch 无此字段），回读
        // 启动时定版进 YAML 的值，不让主 App 以为热改已生效。
        settings["sniffing"] = currentSniffing
        settings["sniff"] = currentSniffing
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
    /// sniffing 一般不在 general 里，由调用方注入启动定版值；这里
    /// 保留 general 自带时的透传，防核心未来加字段时读不到。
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
            "running": tunRunning || core.isCoreStarted,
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
        status["sniffing"] = currentSniffing
        if !geoSeedStatus.isEmpty {
            status["geoSeeds"] = geoSeedStatus
        }
        // 流量保护面诊断：guard 何时生效、黑洞窗口多长、fallback
        // 是 fail-closed 还是 fail-open、显式排除网段几条。主 App
        // 据此能分辨「已连接但直连泄漏」与正常保护。
        var trafficGuard: [String: Any] = [
            "excludedRouteCount": currentExcludedRoutes.count,
            "fallback": fallbackFailClosed.map {
                $0 ? "reject-fail-closed" : "empty-fail-open"
            } ?? "none",
            // kill switch 实际状态（主 App 定版回读；未下发按关，
            // suppressed=被 excludedRoutes 抑制、非用户关闭）。
            "includeAllNetworks": currentIncludeAllNetworks ?? false,
            "killSwitchSuppressedByExcludedRoutes": killSwitchSuppressed,
        ]
        if let networkGuardAt {
            trafficGuard["networkSettingsAt"] =
                ISO8601DateFormatter().string(from: networkGuardAt)
            let guardEnd = startedAt ?? Date()
            trafficGuard["blackholeMs"] = max(
                0, Int(guardEnd.timeIntervalSince(networkGuardAt) * 1000))
        }
        status["trafficGuard"] = trafficGuard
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
        if let latestProxyTraffic {
            status["proxyTraffic"] = latestProxyTraffic
        }
        status["connectionsDropped"] = connectionsDropped
        status["delaysCached"] = delayOrder.count
        status["latestLogSeq"] = NSNumber(value: core.latestLogSeq)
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
    private func cacheTraffic(
        _ traffic: [String: Any], onlyProxy: Bool = false
    ) -> Bool {
        guard let normalized = Self.normalizeTraffic(traffic) else { return false }
        stateLock.lock()
        // 与旧缓存合并：某批只带速率或只带总量时不把另一半清零。
        // 全量与 onlyProxy 两份缓存严格分开，互不覆盖。
        var merged = (onlyProxy ? latestProxyTraffic : latestTraffic) ?? [:]
        for (key, value) in normalized { merged[key] = value }
        if onlyProxy {
            latestProxyTraffic = merged
        } else {
            latestTraffic = merged
        }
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

    /// 顶层键行识别（行首无缩进，键可带引号，冒号后须为空格或行尾）。
    /// 与 ConfigSanitizer.topLevelKey 同口径：注入/改写若只认裸 `rules:`，
    /// 引号键订阅会新建第二个同名段，核心取舍未知、订阅规则可能整段丢失。
    private static func topLevelKeyLine(
        _ line: String
    ) -> (key: String, rest: String)? {
        guard let first = line.first, first != " ", first != "\t",
              first != "#", first != "-" else { return nil }
        var key = ""
        var cursor = line.startIndex
        if first == "\"" || first == "'" {
            cursor = line.index(after: cursor)
            var found = false
            while cursor < line.endIndex {
                if line[cursor] == first {
                    found = true
                    cursor = line.index(after: cursor)
                    break
                }
                key.append(line[cursor])
                cursor = line.index(after: cursor)
            }
            guard found, !key.isEmpty else { return nil }
        } else {
            while cursor < line.endIndex {
                let char = line[cursor]
                guard char.isASCII,
                      char.isLetter || char.isNumber || char == "-" || char == "_"
                else { break }
                key.append(char)
                cursor = line.index(after: cursor)
            }
            guard !key.isEmpty else { return nil }
        }
        guard cursor < line.endIndex, line[cursor] == ":" else { return nil }
        let after = line.index(after: cursor)
        if after < line.endIndex {
            let next = line[after]
            guard next == " " || next == "\t" else { return nil }
        }
        let rest = after < line.endIndex
            ? String(line[after...]).trimmingCharacters(in: .whitespaces)
            : ""
        return (key, rest)
    }

    /// 顶层段范围终点（下一个顶层键或文档标记之前）。
    private static func topLevelSectionEnd(lines: [String], start: Int) -> Int {
        var index = start + 1
        while index < lines.count {
            let line = lines[index]
            if line == "..." || line == "---" { return index }
            if topLevelKeyLine(line) != nil { return index }
            index += 1
        }
        return lines.count
    }

    /// rules/dns 顶层段重复时只保留最后一段（多数 YAML 解析器后写覆盖，
    /// 严格解析器直接整份报错）。不先去重，注入/改写落在第一段上会被
    /// 第二段覆盖，日志却报成功——排除与 DNS 改写静默失效。
    private static func dedupeTopLevelSections(
        yaml: String, keys: Set<String>
    ) -> (yaml: String, note: String?) {
        let lines = yaml.components(separatedBy: "\n")
        var starts: [(key: String, start: Int, end: Int)] = []
        for index in lines.indices {
            if let parsed = topLevelKeyLine(lines[index]), keys.contains(parsed.key) {
                starts.append((parsed.key, index,
                               topLevelSectionEnd(lines: lines, start: index)))
            }
        }
        var removeRanges: [Range<Int>] = []
        var removedKeys: [String] = []
        for key in keys {
            let sections = starts.filter { $0.key == key }
            guard sections.count > 1 else { continue }
            removedKeys.append("\(key)×\(sections.count - 1)")
            for section in sections.dropLast() {
                removeRanges.append(section.start..<section.end)
            }
        }
        guard !removeRanges.isEmpty else { return (yaml, nil) }
        var kept = lines
        for range in removeRanges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
            kept.removeSubrange(range)
        }
        return (kept.joined(separator: "\n"),
                "订阅顶层段重复，已只保留最后一段：\(removedKeys.sorted().joined(separator: "、"))")
    }

    /// 标量值清洗：去行尾注释与引号、小写化（enable/enhanced-mode 等）。
    private static func yamlScalarText(_ raw: String) -> String {
        var text = raw
        if let hash = text.range(of: " #") {
            text = String(text[..<hash.lowerBound])
        }
        return text.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
    }

    /// excludedRoutes 解析：CIDR（裸 IP 按主机路由），规范化为网络地址。
    /// 非法、超上限、与隧道地址/DNS/fake-ip 段重叠的条目跳过并汇总诊断——
    /// 把 fake-ip 段任意一部分排除都会让那部分假 IP 绕过隧道直连假地址，
    /// 必须按整段重叠拦，不能只查段内某个地址。订阅自带 fake-ip-range
    /// （如 28.0.0.0/8）同样保护。
    private static func parseExcludedRoutes(
        _ raw: Any?, yaml: String
    ) -> (routes: [ExcludedRoute], note: String?) {
        let listed = stringList(raw, key: "excludedRoutes")
        var notes: [String] = []
        if let note = listed.note { notes.append(note) }
        var protected: [(label: String, route: ExcludedRoute)] = []
        for (label, cidr) in [("隧道 IPv4 段", "172.19.0.0/30"),
                              ("fake-ip 段", "198.18.0.0/16"),
                              ("隧道 IPv6 段", "fdfe:dcba:9876::/126")] {
            if let route = parseCIDR(cidr) {
                protected.append((label, route))
            }
        }
        for scanned in scannedFakeIPRanges(yaml: yaml) {
            protected.append(scanned)
        }
        var routes: [ExcludedRoute] = []
        var skipped: [String] = []
        for item in listed.items {
            let text = item.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard let route = parseCIDR(text) else {
                skipped.append("\(text)（不是合法 CIDR）")
                continue
            }
            if let hit = protected.first(where: { routesOverlap(route, $0.route) }) {
                skipped.append("\(text)（与\(hit.label)重叠，排除会断隧道/DNS）")
                continue
            }
            if routes.contains(where: {
                $0.isIPv6 == route.isIPv6 && $0.bytes == route.bytes
                    && $0.prefixLength == route.prefixLength
            }) {
                continue
            }
            guard routes.count < TunnelNet.maxExcludedEntries else {
                skipped.append("\(text)（超 \(TunnelNet.maxExcludedEntries) 条上限）")
                continue
            }
            routes.append(route)
        }
        if !skipped.isEmpty {
            notes.append("excludedRoutes 跳过 \(skipped.count) 条："
                + skipped.prefix(3).joined(separator: "；")
                + (skipped.count > 3 ? "；其余略" : ""))
        }
        return (routes, notes.isEmpty ? nil : notes.joined(separator: "；"))
    }

    /// 扫描订阅 dns 的 fake-ip-range/range6（块/flow 两种写法）。
    private static func scannedFakeIPRanges(
        yaml: String
    ) -> [(label: String, route: ExcludedRoute)] {
        var result: [(label: String, route: ExcludedRoute)] = []
        for line in yaml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            for key in ["fake-ip-range6", "fake-ip-range"]
            where trimmed.hasPrefix(key + ":") {
                let value = yamlScalarText(String(trimmed.dropFirst(key.count + 1)))
                if let route = parseCIDR(value) {
                    result.append(("订阅 \(key) 段", route))
                }
            }
            if trimmed.hasPrefix("dns:") || trimmed.hasPrefix("\"dns\":")
                || trimmed.hasPrefix("'dns':") {
                for key in ["fake-ip-range6", "fake-ip-range"] {
                    if let value = flowValue(in: trimmed, key: key),
                       let route = parseCIDR(value) {
                        result.append(("订阅 \(key) 段", route))
                    }
                }
            }
        }
        return result
    }

    private static func routesOverlap(_ a: ExcludedRoute, _ b: ExcludedRoute) -> Bool {
        guard a.isIPv6 == b.isIPv6, a.bytes.count == b.bytes.count else {
            return false
        }
        let prefix = min(a.prefixLength, b.prefixLength)
        return maskedBytes(a.bytes, prefixLength: prefix)
            == maskedBytes(b.bytes, prefixLength: prefix)
    }

    /// excludedDomains 解析：语义为后缀匹配（含子域名），注入 DIRECT 规则。
    /// 基本清洗：大小写归一、全角句号作分隔符、URL/主机:端口/路径只取主机、
    /// *. 与 +. 通配前缀剥掉（后缀语义已含子域）、IDN 转 punycode（核心与
    /// DNS 里见到的是 xn-- 形态，原文注入永远匹配不上）。IP 不收（走
    /// excludedRoutes）；下划线/中间通配等核心可能整份拒收的形态跳过记
    /// 诊断，不让一条坏域名拖垮整份配置。被父域覆盖的子域去冗余。
    private static func parseExcludedDomains(
        _ raw: Any?
    ) -> (domains: [String], note: String?) {
        let listed = stringList(raw, key: "excludedDomains")
        var notes: [String] = []
        if let note = listed.note { notes.append(note) }
        var domains: [String] = []
        var skipped: [String] = []
        var cleanedCount = 0
        for item in listed.items {
            let original = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if original.isEmpty { continue }
            let normalized = normalizeExcludedDomain(original)
            guard let domain = normalized.domain else {
                skipped.append("\(item)（\(normalized.reason ?? "不是合法域名")）")
                continue
            }
            if domain != original { cleanedCount += 1 }
            if domains.contains(domain) { continue }
            guard domains.count < TunnelNet.maxExcludedEntries else {
                skipped.append("\(item)（超 \(TunnelNet.maxExcludedEntries) 条上限）")
                continue
            }
            domains.append(domain)
        }
        // 父域已覆盖子域（DOMAIN-SUFFIX 含子域），子域条目纯属膨胀。
        let beforePrune = domains.count
        domains = domains.filter { domain in
            !domains.contains { other in
                other != domain && domain.hasSuffix("." + other)
            }
        }
        if cleanedCount > 0 {
            notes.append("excludedDomains 已清洗 \(cleanedCount) 条"
                + "（大小写/通配前缀/URL 取主机/IDN 转 punycode）")
        }
        if domains.count < beforePrune {
            notes.append("excludedDomains 去掉被父域覆盖的冗余条目 "
                + "\(beforePrune - domains.count) 条")
        }
        if !skipped.isEmpty {
            notes.append("excludedDomains 跳过 \(skipped.count) 条："
                + skipped.prefix(3).joined(separator: "；")
                + (skipped.count > 3 ? "；其余略" : ""))
        }
        return (domains, notes.isEmpty ? nil : notes.joined(separator: "；"))
    }

    private static func normalizeExcludedDomain(
        _ original: String
    ) -> (domain: String?, reason: String?) {
        var text = original
        for separator in ["。", "．", "｡"] {
            text = text.replacingOccurrences(of: separator, with: ".")
        }
        if let scheme = text.range(of: "://") {
            text = String(text[scheme.upperBound...])
        }
        if text.hasPrefix("//") { text = String(text.dropFirst(2)) }
        if let at = text.lastIndex(of: "@") {
            text = String(text[text.index(after: at)...])
        }
        if text.hasPrefix("[") {
            return (nil, "IP 请用 excludedRoutes")
        }
        if let cut = text.firstIndex(where: { "/?#".contains($0) }) {
            text = String(text[..<cut])
        }
        if let colon = text.firstIndex(of: ":") {
            text = String(text[..<colon])
        }
        text = text.lowercased().precomposedStringWithCanonicalMapping
        var stripping = true
        while stripping {
            if text.hasPrefix("*.") || text.hasPrefix("+.") {
                text = String(text.dropFirst(2))
            } else if text.hasPrefix(".") {
                text = String(text.dropFirst())
            } else {
                stripping = false
            }
        }
        while text.hasSuffix(".") { text = String(text.dropLast()) }
        if text.isEmpty { return (nil, "域名为空") }
        if text.contains("*") || text.contains("+") {
            return (nil, "通配只支持 *. / +. 前缀")
        }
        if text.contains("_") {
            return (nil, "含下划线，核心规则校验可能整份拒收，未注入")
        }
        var labels: [String] = []
        for rawLabel in text.split(separator: ".", omittingEmptySubsequences: false) {
            let label = String(rawLabel)
            if label.isEmpty { return (nil, "域名有空标签") }
            if label.allSatisfy({ $0.isASCII }) {
                let valid = label.count <= 63
                    && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.allSatisfy {
                        $0.isLowercase || $0.isNumber || $0 == "-"
                    }
                guard valid else { return (nil, "不是合法域名") }
                labels.append(label)
            } else {
                // IDN：只收字母/数字/连字符组成的标签，其余（表情、空格、
                // 标点）转 punycode 也匹配不上真实 DNS 名，直接跳过。
                let allowed = CharacterSet.alphanumerics
                    .union(CharacterSet(charactersIn: "-"))
                // 标签先限长再编码：punycode 的 UInt32 delta 运算对
                // 超长标签会溢出陷阱崩扩展（一条坏排除域名不该杀隧道），
                // 且真实 IDN 标签编码后本就 ≤63，原文超 63 直接跳过。
                guard label.unicodeScalars.count <= 63,
                      !label.hasPrefix("-"), !label.hasSuffix("-"),
                      label.unicodeScalars.allSatisfy({ allowed.contains($0) }),
                      let encoded = punycodeEncode(label) else {
                    return (nil, "IDN 标签不合法")
                }
                let puny = "xn--" + encoded
                guard puny.count <= 63 else { return (nil, "IDN 标签过长") }
                labels.append(puny)
            }
        }
        let domain = labels.joined(separator: ".")
        guard domain.count <= 253 else { return (nil, "域名过长") }
        if labels.allSatisfy({ $0.allSatisfy { $0.isNumber } }) {
            return (nil, "IP 请用 excludedRoutes")
        }
        return (domain, nil)
    }

    /// RFC 3492 punycode 编码（单个 IDN 标签，不含 xn-- 前缀）。
    private static func punycodeEncode(_ label: String) -> String? {
        let scalars = label.unicodeScalars.map { $0.value }
        var output: [Character] = scalars.filter { $0 < 0x80 }.map {
            Character(UnicodeScalar($0)!)
        }
        let basicCount = output.count
        if basicCount > 0 { output.append("-") }
        func digit(_ value: UInt32) -> Character {
            value < 26
                ? Character(UnicodeScalar(97 + value)!)
                : Character(UnicodeScalar(48 + value - 26)!)
        }
        func adapt(_ deltaIn: UInt32, _ numPoints: UInt32, _ first: Bool) -> UInt32 {
            var delta = first ? deltaIn / 700 : deltaIn / 2
            delta += delta / numPoints
            var k: UInt32 = 0
            while delta > 455 {
                delta /= 35
                k += 36
            }
            return k + 36 * delta / (delta + 38)
        }
        var n: UInt32 = 128
        var delta: UInt32 = 0
        var bias: UInt32 = 72
        var handled = basicCount
        while handled < scalars.count {
            guard let minimum = scalars.filter({ $0 >= n }).min() else {
                return nil
            }
            delta += (minimum - n) * UInt32(handled + 1)
            n = minimum
            for scalar in scalars {
                if scalar < n {
                    delta += 1
                } else if scalar == n {
                    var q = delta
                    var k: UInt32 = 36
                    while true {
                        let t: UInt32 = k <= bias ? 1
                            : (k >= bias + 26 ? 26 : k - bias)
                        if q < t { break }
                        output.append(digit(t + (q - t) % (36 - t)))
                        q = (q - t) / (36 - t)
                        k += 36
                    }
                    output.append(digit(q))
                    bias = adapt(delta, UInt32(handled + 1),
                                 handled == basicCount)
                    delta = 0
                    handled += 1
                }
            }
            delta += 1
            n += 1
        }
        return String(output)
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

    private static func ipv4SubnetMask(prefixLength: Int) -> String {
        maskedBytes([255, 255, 255, 255], prefixLength: prefixLength)
            .map { String($0) }.joined(separator: ".")
    }

    /// 把排除域名注入为 rules 最前的 DOMAIN-SUFFIX,…,DIRECT（先于订阅
    /// 规则命中，连订阅里同域名的 REJECT/代理规则也盖过——这正是「排除」
    /// 语义；global/direct 模式规则不求值，调用方另行警告）。
    /// 块风格（含 rules: # 注释 / &anchor / 条目与键同缩进）后插入行，
    /// 缩进跟随首条已有规则；flow 风格在括号内前置带引号条目（规则内含
    /// 逗号，flow 里必须引号），空 flow 带注释也不拼坏；无 rules 段则
    /// 文末新建。rules 是别名/标量时不注入并记诊断，不冒险改坏 YAML。
    private static func injectExcludedDomainRules(
        yaml: String, domains: [String]
    ) -> (yaml: String, note: String?) {
        let ruleTexts = domains.map { "DOMAIN-SUFFIX,\($0),DIRECT" }
        var lines = yaml.components(separatedBy: "\n")
        for index in lines.indices {
            guard let parsed = topLevelKeyLine(lines[index]),
                  parsed.key == "rules" else { continue }
            let rest = parsed.rest
            let isBlock = rest.isEmpty || rest.hasPrefix("#")
                || rest.hasPrefix("&") || rest.hasPrefix("!")
            if isBlock {
                // 条目缩进跟随首条已有规则：块序列可与键同缩进（- 在行首），
                // 此时插入带缩进条目会拼出非法 YAML。
                let end = topLevelSectionEnd(lines: lines, start: index)
                var itemIndent = 2
                for cursor in (index + 1)..<end {
                    let line = lines[cursor]
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    if trimmed == "-" || trimmed.hasPrefix("- ") {
                        itemIndent = line.prefix(while: { $0 == " " }).count
                    }
                    break
                }
                let pad = String(repeating: " ", count: itemIndent)
                lines.insert(contentsOf: ruleTexts.map { "\(pad)- \($0)" },
                             at: index + 1)
                return (lines.joined(separator: "\n"),
                        "excludedDomains 已注入 \(ruleTexts.count) 条 DIRECT 规则（rules 最前）")
            }
            if rest.hasPrefix("[") {
                guard let bracket = lines[index].firstIndex(of: "[") else {
                    break
                }
                let head = String(lines[index][...bracket])
                let tail = String(lines[index][lines[index].index(after: bracket)...])
                let quoted = ruleTexts.map { "'\($0)'" }.joined(separator: ", ")
                if tail.trimmingCharacters(in: .whitespaces).hasPrefix("]") {
                    lines[index] = head + quoted + tail
                } else {
                    lines[index] = head + quoted + ", " + tail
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

    /// 扫描订阅 YAML 的 dns 状态：enhanced-mode 值 / "disabled"（enable
    /// 关）/ "missing"（无 dns 段）/ nil（有段未声明）。只诊断不改写；
    /// 重复键取最后出现（与解析器后写覆盖同口径）。
    private static func scanDNSEnhancedMode(_ yaml: String) -> String? {
        let lines = yaml.components(separatedBy: "\n")
        guard let dnsIndex = lines.indices.first(where: {
            topLevelKeyLine(lines[$0])?.key == "dns"
        }) else { return "missing" }
        let rest = topLevelKeyLine(lines[dnsIndex])?.rest ?? ""
        if rest.hasPrefix("{") {
            let end = topLevelSectionEnd(lines: lines, start: dnsIndex)
            let sectionText = lines[dnsIndex..<end].joined(separator: "\n")
            if flowValue(in: sectionText, key: "enable") == "false" {
                return "disabled"
            }
            return flowValue(in: sectionText, key: "enhanced-mode")
        }
        let end = topLevelSectionEnd(lines: lines, start: dnsIndex)
        var mode: String?
        var disabled = false
        for index in (dnsIndex + 1)..<end {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("enhanced-mode:") {
                let value = yamlScalarText(
                    String(trimmed.dropFirst("enhanced-mode:".count)))
                mode = value.isEmpty ? nil : value
            } else if trimmed.hasPrefix("enable:") {
                disabled = yamlScalarText(
                    String(trimmed.dropFirst("enable:".count))) == "false"
            }
        }
        return disabled ? "disabled" : mode
    }

    /// flow 映射里取 key 的标量值（dns: {enhanced-mode: fake-ip}）。
    /// 词边界匹配，nameserver 不误命中 direct-nameserver 等。
    private static func flowValue(in text: String, key: String) -> String? {
        let pattern = "(?<![A-Za-z-])" + NSRegularExpression.escapedPattern(for: key)
            + "\\s*:\\s*([^,}\\]]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let cleaned = yamlScalarText(String(text[range]))
        return cleaned.isEmpty ? nil : cleaned
    }

    /// dnsMode 解析：fake-ip（默认）/ redir-host / off（不覆盖订阅）。
    /// 带空白/大小写容错；非法回默认并记诊断，不因坏参数整隧道起不来。
    private static func resolveDNSMode(_ raw: Any?) -> (mode: String, note: String?) {
        guard let raw else { return ("fake-ip", nil) }
        guard let text = raw as? String else {
            return ("fake-ip", "dnsMode 不是字符串，已回默认 fake-ip")
        }
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard ["fake-ip", "redir-host", "off"].contains(normalized) else {
            return ("fake-ip", "dnsMode 不合法（\(text)），已回默认 fake-ip")
        }
        return (normalized, nil)
    }

    /// 上游条目是否在 iOS 隧道内不可用：system:// 指向的系统 DNS 就是
    /// 隧道 DNS 本身（NE 已下发 172.19.0.2），照用即自问自答死循环；
    /// dhcp:// 在扩展沙盒里拿不到物理网络 DHCP；回环/隧道地址上没有
    /// DNS 服务在听（dns.listen 已被清洗删除）。
    private static func nameserverEntryIsUnusable(_ entry: String) -> Bool {
        var host = entry.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .lowercased()
        if host.hasPrefix("system://") || host.hasPrefix("dhcp://") {
            return true
        }
        if let scheme = host.range(of: "://") {
            host = String(host[scheme.upperBound...])
        }
        if let at = host.lastIndex(of: "@") {
            host = String(host[host.index(after: at)...])
        }
        if host.hasPrefix("[") {
            if let close = host.firstIndex(of: "]") {
                host = String(host[host.index(after: host.startIndex)..<close])
            }
        } else {
            if let cut = host.firstIndex(where: { "/?#:".contains($0) }) {
                host = String(host[..<cut])
            }
        }
        return ["127.0.0.1", "::1", "0.0.0.0", "localhost",
                TunnelNet.ipv4DNS, TunnelNet.ipv6DNS,
                TunnelNet.ipv4Address, TunnelNet.ipv6Address].contains(host)
    }

    /// fake-ip-range 是否可用：合法 CIDR 且不与隧道段重叠（重叠会让
    /// 假 IP 与隧道地址/DNS 撞车）。订阅的 28.0.0.0/8 等非默认段保留。
    private static func fakeIPRangeIsUsable(_ value: String) -> Bool {
        guard let route = parseCIDR(value) else { return false }
        for cidr in ["172.19.0.0/30", "fdfe:dcba:9876::/126"] {
            if let tunnel = parseCIDR(cidr), routesOverlap(route, tunnel) {
                return false
            }
        }
        return true
    }

    /// DNS 防泄漏改写（mode 为 fake-ip/redir-host 时调用，off 不进这里）。
    ///
    /// https://host/dns-query and tls://host upstreams -> UDP IP.
    /// Domestic DoH hosts map to their own UDP service; anything
    /// else maps to 1.1.1.1 (remote nameserver traffic rides the
    /// proxy under respect-rules, direct ones stay domestic).
    private static func rewriteEncryptedDNSUpstreams(_ yaml: String) -> String {
        let pattern = #"(?:https|tls)://([A-Za-z0-9._-]+)(?::[0-9]+)?(?:/[^\s'\"\],}]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return yaml
        }
        let ns = yaml as NSString
        var result = ""
        var last = 0
        for match in regex.matches(
            in: yaml, range: NSRange(location: 0, length: ns.length)) {
            let host = ns.substring(with: match.range(at: 1)).lowercased()
            let udp: String
            if host.contains("alidns") || host == "223.5.5.5" {
                udp = "223.5.5.5"
            } else if host.contains("doh.pub") || host.contains("dnspod")
                || host.contains("119.29.29.29") {
                udp = "119.29.29.29"
            } else if host.contains("360") {
                udp = "101.226.4.6"
            } else if host == "8.8.8.8" || host.contains("dns.google") {
                udp = "8.8.8.8"
            } else {
                udp = "1.1.1.1"
            }
            result += ns.substring(
                with: NSRange(location: last,
                              length: match.range.location - last))
            result += udp
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// 做什么：enable/enhanced-mode 定版；respect-rules=true 让远程
    /// nameserver 的解析流量跟路由规则走（境外上游经代理组出去，不从
    /// 物理网络直连境外 DNS 暴露真实 IP/跨区）；direct-nameserver 分流
    /// 国内直连域名到国内 DoH；proxy-server/default 只补缺失或空列表
    /// （空列表在 respect-rules 下会让节点域名无从解析）；上游列表里
    /// system://、dhcp://、回环/隧道地址条目移除（见
    /// nameserverEntryIsUnusable），移空则回填默认；fake-ip 时补
    /// fake-ip-range 缺失/不可用项，并把 *.lan/*.local 与排除域名
    /// （+.域名）并入 fake-ip-filter——局域网名与排除域名要拿到真实
    /// IP，订阅自带 filter 时只补缺失不覆盖其余条目；filter-mode 为
    /// whitelist/rule 时 filter 语义反转/变规则，绝不注入并明说。
    /// 不做什么：订阅已有的 nameserver、nameserver-policy、fallback 等
    /// 保留不覆盖（机场分流策略是配置真相，清洗也不删，见
    /// ConfigSanitizer dns 段只删 listen）。ipv6Setting 非 nil 时同步
    /// dns.ipv6：关 IPv6 时不回 AAAA 拦泄漏，但 NE 的 v6 默认路由保留，
    /// v6 字面量流量仍进隧道不绕物理网络（二选一取此，不关路由）。
    /// 注入字段若被核心拒绝，调用方以改写前 YAML 走 aggressive 降级。
    private static func applyDNSMode(
        yaml: String, mode: String, ipv6Setting: Bool?,
        excludedDomains: [String]
    ) -> (yaml: String, note: String) {
        // Subscription DoH/DoT upstreams hit the same broken core
        // TLS roots; rewrite them to UDP equivalents before any
        // section handling (covers nameserver/direct/fallback/
        // nameserver-policy values alike).
        let yaml = Self.rewriteEncryptedDNSUpstreams(yaml)
        var scalars: [(key: String, value: String)] = [
            ("enable", "true"),
            ("enhanced-mode", mode),
            ("respect-rules", "true"),
        ]
        if let ipv6Setting {
            scalars.append(("ipv6", ipv6Setting ? "true" : "false"))
        }
        let fillLists: [(key: String, items: [String])] = [
            // UDP, not DoH/DoT: the core's bundled TLS roots reject
            // every peer (UnknownIssuer, verified in device logs
            // 2027-01-02: 404 lines), so any https/tls nameserver
            // fails all DNS. Direct names go to domestic UDP DNS;
            // remote nameserver UDP rides the proxy (respect-rules).
            ("nameserver", ["1.1.1.1", "8.8.8.8"]),
            ("direct-nameserver", ["223.5.5.5", "119.29.29.29"]),
            ("proxy-server-nameserver", ["223.5.5.5", "119.29.29.29"]),
            ("default-nameserver", ["223.5.5.5", "119.29.29.29"]),
        ]
        // Excluded domains as apex + wildcard pair, not "+.domain":
        // the core rejects the "+." filter syntax and with it the
        // whole config, which dropped every app into the
        // MATCH,REJECT fallback (no networking at all) as soon as
        // any exclusion was checked.
        // Excluded domains must NOT enter fake-ip-filter: filtered
        // names resolve to real IPs, and with sniffing off the core
        // then sees only an IP, so the injected DOMAIN-SUFFIX,DIRECT
        // rule cannot match and traffic falls back to subscription
        // rules (proxy) — excluded apps ran slower than direct.
        // Keeping fake-ip preserves the IP->domain mapping; the
        // DIRECT dial resolves the real address via
        // direct-nameserver at connect time.
        let desiredFilter: [String] = mode == "fake-ip"
            ? ["*.lan", "*.local"]
            : []
        let managedKeys = Set(scalars.map { $0.key } + fillLists.map { $0.key }
            + ["fake-ip-range", "fake-ip-filter"])

        var lines = yaml.components(separatedBy: "\n")
        guard let dnsIndex = lines.indices.first(where: {
            topLevelKeyLine(lines[$0])?.key == "dns"
        }) else {
            // 无 dns 段：文末新建完整段（文档结束标记 ... 之前）。
            var block = ["dns:"]
            for field in scalars {
                block.append("  \(field.key): \(field.value)")
            }
            if mode == "fake-ip" {
                block.append("  fake-ip-range: 198.18.0.1/16")
            }
            for list in fillLists {
                block.append("  \(list.key):")
                for item in list.items { block.append("    - '\(item)'") }
            }
            if !desiredFilter.isEmpty {
                block.append("  fake-ip-filter:")
                for item in desiredFilter { block.append("    - '\(item)'") }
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

        let rest = topLevelKeyLine(lines[dnsIndex])?.rest ?? ""
        var changes: [String] = []
        var preserved: [String] = []

        func makeNote() -> String {
            var note = "DNS 改写（\(mode)）："
                + (changes.isEmpty ? "订阅 dns 已符合，未改动"
                   : changes.joined(separator: "、"))
            if !preserved.isEmpty {
                note += "；订阅已有 \(preserved.joined(separator: "/")) 保留不覆盖"
            }
            return note
        }

        if rest.hasPrefix("{") {
            // flow 风格 dns: {…}（可跨行）：段范围按括号配平找，
            // flow 续行可能顶格，不能按下一个顶层键截断。
            var sectionEnd = dnsIndex + 1
            var depth = 0
            var closed = false
            while sectionEnd <= lines.count {
                let line = lines[sectionEnd - 1]
                var inSingle = false
                var inDouble = false
                for char in line {
                    if char == "'" && !inDouble { inSingle.toggle() }
                    if char == "\"" && !inSingle { inDouble.toggle() }
                    if inSingle || inDouble { continue }
                    if char == "{" || char == "[" { depth += 1 }
                    if char == "}" || char == "]" { depth -= 1 }
                }
                if depth <= 0 {
                    closed = true
                    break
                }
                if sectionEnd == lines.count { break }
                sectionEnd += 1
            }
            guard closed else {
                return (yaml, "DNS 改写（\(mode)）未做：dns flow 段无闭合括号，"
                    + "保留订阅原样")
            }
            var sectionText = lines[dnsIndex..<sectionEnd].joined(separator: "\n")
            if flowHasKey(sectionText, key: "nameserver-policy") {
                preserved.append("nameserver-policy")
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
            if mode == "fake-ip" {
                if let range = flowValue(in: sectionText, key: "fake-ip-range") {
                    if !fakeIPRangeIsUsable(range) {
                        sectionText = flowReplaceScalar(
                            sectionText, key: "fake-ip-range",
                            value: "198.18.0.1/16")
                        changes.append("fake-ip-range 不可用（\(range)），已重置")
                    }
                } else {
                    insertions.append("fake-ip-range: 198.18.0.1/16")
                    changes.append("补 fake-ip-range")
                }
            }
            for list in fillLists {
                let outcome = flowListOutcome(
                    sectionText, key: list.key, defaults: list.items)
                sectionText = outcome.text
                if let change = outcome.change { changes.append(change) }
                if outcome.preserved { preserved.append(list.key) }
                if let insertion = outcome.insertion {
                    insertions.append(insertion)
                }
            }
            if mode == "fake-ip" {
                let filterMode = flowValue(
                    in: sectionText, key: "fake-ip-filter-mode") ?? "blacklist"
                if filterMode != "blacklist" {
                    changes.append("fake-ip-filter-mode=\(filterMode)，"
                        + "未注入 lan/排除域名过滤")
                    if flowHasKey(sectionText, key: "fake-ip-filter") {
                        preserved.append("fake-ip-filter")
                    }
                } else {
                    let outcome = flowFilterOutcome(
                        sectionText, desired: desiredFilter)
                    sectionText = outcome.text
                    if let change = outcome.change { changes.append(change) }
                    if outcome.preserved { preserved.append("fake-ip-filter") }
                    if let insertion = outcome.insertion {
                        insertions.append(insertion)
                    }
                }
            } else if flowHasKey(sectionText, key: "fake-ip-filter") {
                preserved.append("fake-ip-filter")
            }
            if !insertions.isEmpty {
                if let close = sectionText.lastIndex(of: "}") {
                    let inner = sectionText[..<close]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let separator = inner.hasSuffix("{") ? "" : ", "
                    sectionText.insert(
                        contentsOf: separator + insertions.joined(separator: ", "),
                        at: close)
                }
            }
            lines.replaceSubrange(dnsIndex..<sectionEnd,
                                  with: sectionText.components(separatedBy: "\n"))
            return (lines.joined(separator: "\n"), makeNote())
        }

        let isBlock = rest.isEmpty || rest.hasPrefix("#")
            || rest.hasPrefix("&") || rest.hasPrefix("!")
        guard isBlock else {
            // dns: *anchor 之类引用/标量：不冒险改写，明说。
            return (yaml, "DNS 改写（\(mode)）未做：dns 段是引用/标量写法"
                + "（\(rest.prefix(40))），保留订阅原样")
        }

        // 块风格：找直接子键（最小正缩进层，键可带引号、含合并键 <<），
        // 改值/补缺失。子键缩进认错会把补的键嵌进上一键里拼坏 YAML，
        // 故先认全子键再定层级。
        func childKey(_ line: String) -> (indent: Int, key: String, value: String)? {
            let indent = line.prefix(while: { $0 == " " }).count
            guard indent > 0 else { return nil }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("-"), !trimmed.hasPrefix("#") else {
                return nil
            }
            if trimmed.hasPrefix("<<:") {
                return (indent, "<<", String(trimmed.dropFirst(3))
                    .trimmingCharacters(in: .whitespaces))
            }
            var key = ""
            var cursor = trimmed.startIndex
            if let first = trimmed.first, first == "\"" || first == "'" {
                cursor = trimmed.index(after: cursor)
                var found = false
                while cursor < trimmed.endIndex {
                    if trimmed[cursor] == first {
                        found = true
                        cursor = trimmed.index(after: cursor)
                        break
                    }
                    key.append(trimmed[cursor])
                    cursor = trimmed.index(after: cursor)
                }
                guard found else { return nil }
            } else {
                while cursor < trimmed.endIndex {
                    let char = trimmed[cursor]
                    guard char.isASCII,
                          char.isLetter || char.isNumber
                            || char == "-" || char == "_"
                    else { break }
                    key.append(char)
                    cursor = trimmed.index(after: cursor)
                }
            }
            guard !key.isEmpty, cursor < trimmed.endIndex,
                  trimmed[cursor] == ":" else { return nil }
            let after = trimmed.index(after: cursor)
            if after < trimmed.endIndex {
                let next = trimmed[after]
                guard next == " " || next == "\t" else { return nil }
            }
            let value = after < trimmed.endIndex
                ? String(trimmed[after...]).trimmingCharacters(in: .whitespaces)
                : ""
            return (indent, key, value)
        }

        var sectionEnd = topLevelSectionEnd(lines: lines, start: dnsIndex)
        func childIndentAndPresent() -> (indent: Int, present: [String: [Int]]) {
            var indents: [Int] = []
            for index in (dnsIndex + 1)..<sectionEnd {
                if let parsed = childKey(lines[index]) {
                    indents.append(parsed.indent)
                }
            }
            let indent = indents.min() ?? 2
            var present: [String: [Int]] = [:]
            for index in (dnsIndex + 1)..<sectionEnd {
                if let parsed = childKey(lines[index]),
                   parsed.indent == indent {
                    present[parsed.key, default: []].append(index)
                }
            }
            return (indent, present)
        }
        func childSpanEnd(from start: Int, indent: Int) -> Int {
            var index = start + 1
            while index < sectionEnd {
                if let parsed = childKey(lines[index]),
                   parsed.indent == indent {
                    return index
                }
                index += 1
            }
            return sectionEnd
        }

        var (childIndent, present) = childIndentAndPresent()
        // 受管子键重复出现时删掉靠前的整块、只留最后一段：解析器后写
        // 覆盖，只改第一处会被第二处盖回去，改写静默失效。
        var duplicateRanges: [Range<Int>] = []
        for key in managedKeys {
            guard let occurrences = present[key], occurrences.count > 1 else {
                continue
            }
            for start in occurrences.dropLast() {
                duplicateRanges.append(
                    start..<childSpanEnd(from: start, indent: childIndent))
            }
            changes.append("dns 内 \(key) 重复，已只保留最后一段")
        }
        if !duplicateRanges.isEmpty {
            for range in duplicateRanges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
                lines.removeSubrange(range)
                sectionEnd -= range.count
            }
            (childIndent, present) = childIndentAndPresent()
        }
        if present["nameserver-policy"] != nil {
            preserved.append("nameserver-policy")
        }
        let pad = String(repeating: " ", count: childIndent)
        var insertions: [String] = []
        // 行级编辑（替换整块/删行/插入条目）收集后按位置倒序应用，
        // 避免下标漂移。
        var edits: [(range: Range<Int>, replacement: [String])] = []

        for field in scalars {
            if let index = present[field.key]?.last {
                let current = yamlScalarText(childKey(lines[index])?.value ?? "")
                if current != field.value {
                    lines[index] = "\(pad)\(field.key): \(field.value)"
                    changes.append("\(field.key)=\(field.value)")
                }
            } else {
                insertions.append("\(pad)\(field.key): \(field.value)")
                changes.append("补 \(field.key)")
            }
        }
        if mode == "fake-ip" {
            if let index = present["fake-ip-range"]?.last {
                let current = yamlScalarText(childKey(lines[index])?.value ?? "")
                if !fakeIPRangeIsUsable(current) {
                    lines[index] = "\(pad)fake-ip-range: 198.18.0.1/16"
                    changes.append("fake-ip-range 不可用（\(current)），已重置")
                }
            } else {
                insertions.append("\(pad)fake-ip-range: 198.18.0.1/16")
                changes.append("补 fake-ip-range")
            }
        }

        // 列表子键现状：条目（flow 内联/单标量/块条目三形态）、块范围、
        // 条目缩进。空列表与全不可用都按缺失处理。
        func listState(_ key: String) -> (
            present: Bool, span: Range<Int>, entries: [String],
            itemLines: [Int], itemIndent: Int, inline: Bool
        ) {
            guard let index = present[key]?.last else {
                return (false, dnsIndex..<dnsIndex, [], [], childIndent + 2, false)
            }
            let span = index..<childSpanEnd(from: index, indent: childIndent)
            let value = childKey(lines[index])?.value ?? ""
            let valueText = value.split(separator: "#").first
                .map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if valueText.hasPrefix("[") {
                var joined = valueText
                var cursor = index + 1
                while !joined.contains("]") && cursor < span.upperBound {
                    joined += "\n" + lines[cursor]
                    cursor += 1
                }
                return (true, span, flowItems(joined), [],
                        childIndent + 2, true)
            }
            if !valueText.isEmpty {
                return (true, span, [valueText], [], childIndent + 2, true)
            }
            var entries: [String] = []
            var itemLines: [Int] = []
            var itemIndent = childIndent + 2
            for cursor in span.dropFirst() {
                let line = lines[cursor]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed == "-" || trimmed.hasPrefix("- ") else {
                    continue
                }
                if itemLines.isEmpty {
                    itemIndent = line.prefix(while: { $0 == " " }).count
                }
                itemLines.append(cursor)
                entries.append(String(trimmed.dropFirst())
                    .trimmingCharacters(in: .whitespaces))
            }
            return (true, span, entries, itemLines, itemIndent, false)
        }
        func filledBlock(_ key: String, _ items: [String]) -> [String] {
            ["\(pad)\(key):"] + items.map { "\(pad)  - '\($0)'" }
        }

        for list in fillLists {
            let state = listState(list.key)
            if !state.present {
                insertions.append(contentsOf: filledBlock(list.key, list.items))
                changes.append("补 \(list.key)")
                continue
            }
            let usable = state.entries.filter { !nameserverEntryIsUnusable($0) }
            let removed = state.entries.count - usable.count
            if usable.isEmpty {
                edits.append((state.span, filledBlock(list.key, list.items)))
                changes.append(state.entries.isEmpty
                    ? "\(list.key) 为空列表，已回填默认上游"
                    : "\(list.key) 全为不可用上游，已回填默认上游")
            } else if removed > 0 {
                if state.inline {
                    edits.append((state.span, filledBlock(list.key, usable.map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    })))
                } else {
                    for (offset, lineIndex) in state.itemLines.enumerated()
                    where nameserverEntryIsUnusable(state.entries[offset]) {
                        edits.append((lineIndex..<(lineIndex + 1), []))
                    }
                }
                changes.append("\(list.key) 移除不可用上游 \(removed) 条"
                    + "（system/dhcp/回环/隧道地址）")
                preserved.append(list.key)
            } else {
                preserved.append(list.key)
            }
        }

        if mode == "fake-ip" {
            let filterMode = present["fake-ip-filter-mode"]?.last.map {
                yamlScalarText(childKey(lines[$0])?.value ?? "")
            } ?? "blacklist"
            if filterMode != "blacklist" {
                changes.append("fake-ip-filter-mode=\(filterMode)，"
                    + "未注入 lan/排除域名过滤")
                if present["fake-ip-filter"] != nil {
                    preserved.append("fake-ip-filter")
                }
            } else {
                let state = listState("fake-ip-filter")
                if !state.present {
                    insertions.append(contentsOf:
                        filledBlock("fake-ip-filter", desiredFilter))
                    changes.append("补 fake-ip-filter（lan/local"
                        + (excludedDomains.isEmpty ? "" : "+排除域名") + "）")
                } else {
                    let existing = Set(state.entries.map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                            .lowercased()
                    })
                    let missing = desiredFilter.filter { wanted in
                        if existing.contains(wanted.lowercased()) { return false }
                        // +.lan 已覆盖 *.lan（后缀含子域），不重复加。
                        if wanted.hasPrefix("*."),
                           existing.contains("+." + wanted.dropFirst(2)) {
                            return false
                        }
                        return true
                    }
                    if state.entries.isEmpty {
                        edits.append((state.span,
                                      filledBlock("fake-ip-filter", desiredFilter)))
                        changes.append("fake-ip-filter 为空列表，已回填"
                            + "（lan/local+排除域名）")
                    } else if !missing.isEmpty {
                        if state.inline {
                            let merged = state.entries.map {
                                $0.trimmingCharacters(
                                    in: CharacterSet(charactersIn: "\"'"))
                            } + missing
                            edits.append((state.span,
                                          filledBlock("fake-ip-filter", merged)))
                        } else {
                            let insertAt = (state.itemLines.last ?? state.span.lowerBound) + 1
                            let itemPad = String(
                                repeating: " ", count: state.itemIndent)
                            edits.append((insertAt..<insertAt,
                                          missing.map { "\(itemPad)- '\($0)'" }))
                        }
                        changes.append("fake-ip-filter 并入 \(missing.count) 条"
                            + "（lan/local/排除域名）")
                        preserved.append("fake-ip-filter")
                    } else {
                        preserved.append("fake-ip-filter")
                    }
                }
            }
        } else if present["fake-ip-filter"] != nil {
            preserved.append("fake-ip-filter")
        }

        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            lines.replaceSubrange(edit.range, with: edit.replacement)
        }
        if !insertions.isEmpty {
            lines.insert(contentsOf: insertions, at: dnsIndex + 1)
        }
        return (lines.joined(separator: "\n"), makeNote())
    }

    /// flow 列表条目拆分（引号内逗号不拆），条目去引号去空白。
    private static func flowItems(_ text: String) -> [String] {
        guard let open = text.firstIndex(of: "["),
              let close = text.lastIndex(of: "]"), open < close else {
            return []
        }
        let inner = text[text.index(after: open)..<close]
        var items: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        for char in inner {
            if char == "'" && !inDouble { inSingle.toggle() }
            if char == "\"" && !inSingle { inDouble.toggle() }
            if char == "," && !inSingle && !inDouble {
                items.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        items.append(current)
        return items.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }.filter { !$0.isEmpty }
    }

    /// flow 段里 key 的列表值范围（key: [...]，括号配平、引号内不计）。
    private static func flowListRange(
        _ text: String, key: String
    ) -> Range<String.Index>? {
        let pattern = "(?<![A-Za-z-])" + NSRegularExpression.escapedPattern(for: key)
            + "\\s*:\\s*\\["
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
              let matched = Range(match.range, in: text) else {
            return nil
        }
        var depth = 0
        var inSingle = false
        var inDouble = false
        var cursor = text.index(before: matched.upperBound)
        while cursor < text.endIndex {
            let char = text[cursor]
            if char == "'" && !inDouble { inSingle.toggle() }
            if char == "\"" && !inSingle { inDouble.toggle() }
            if !inSingle && !inDouble {
                if char == "[" { depth += 1 }
                if char == "]" {
                    depth -= 1
                    if depth == 0 {
                        return matched.lowerBound..<text.index(after: cursor)
                    }
                }
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    /// flow 上游列表处理：缺失给插入串，空/全不可用回填，混杂移除坏条目。
    private static func flowListOutcome(
        _ text: String, key: String, defaults: [String]
    ) -> (text: String, change: String?, preserved: Bool, insertion: String?) {
        let rendered = defaults.map { "'\($0)'" }.joined(separator: ", ")
        guard flowHasKey(text, key: key) else {
            return (text, "补 \(key)", false, "\(key): [\(rendered)]")
        }
        guard let range = flowListRange(text, key: key) else {
            // 单标量形态（nameserver: 223.5.5.5）：可用则保留，
            // 不可用则整表回填。
            if let value = flowValue(in: text, key: key),
               !nameserverEntryIsUnusable(value) {
                return (text, nil, true, nil)
            }
            let replaced = flowReplaceScalar(
                text, key: key, value: "[\(rendered)]")
            return (replaced, "\(key) 为不可用上游，已回填默认上游", false, nil)
        }
        let entries = flowItems(String(text[range]))
        let usable = entries.filter { !nameserverEntryIsUnusable($0) }
        if usable.isEmpty {
            var result = text
            result.replaceSubrange(range, with: "\(key): [\(rendered)]")
            return (result, entries.isEmpty
                ? "\(key) 为空列表，已回填默认上游"
                : "\(key) 全为不可用上游，已回填默认上游", false, nil)
        }
        if usable.count < entries.count {
            var result = text
            let kept = usable.map { "'\($0)'" }.joined(separator: ", ")
            result.replaceSubrange(range, with: "\(key): [\(kept)]")
            return (result,
                    "\(key) 移除不可用上游 \(entries.count - usable.count) 条"
                    + "（system/dhcp/回环/隧道地址）", true, nil)
        }
        return (text, nil, true, nil)
    }

    /// flow fake-ip-filter 并入 lan/local/排除域名（只补缺失）。
    private static func flowFilterOutcome(
        _ text: String, desired: [String]
    ) -> (text: String, change: String?, preserved: Bool, insertion: String?) {
        let rendered = desired.map { "'\($0)'" }.joined(separator: ", ")
        guard flowHasKey(text, key: "fake-ip-filter") else {
            return (text, "补 fake-ip-filter（lan/local+排除域名）", false,
                    "fake-ip-filter: [\(rendered)]")
        }
        guard let range = flowListRange(text, key: "fake-ip-filter") else {
            return (text, nil, true, nil)
        }
        let entries = flowItems(String(text[range]))
        if entries.isEmpty {
            var result = text
            result.replaceSubrange(
                range, with: "fake-ip-filter: [\(rendered)]")
            return (result, "fake-ip-filter 为空列表，已回填（lan/local+排除域名）",
                    false, nil)
        }
        let existing = Set(entries.map { $0.lowercased() })
        let missing = desired.filter { wanted in
            if existing.contains(wanted.lowercased()) { return false }
            if wanted.hasPrefix("*."),
               existing.contains("+." + wanted.dropFirst(2)) {
                return false
            }
            return true
        }
        guard !missing.isEmpty else { return (text, nil, true, nil) }
        var result = text
        let merged = (entries + missing).map { "'\($0)'" }
            .joined(separator: ", ")
        result.replaceSubrange(range, with: "fake-ip-filter: [\(merged)]")
        return (result, "fake-ip-filter 并入 \(missing.count) 条"
            + "（lan/local/排除域名）", true, nil)
    }

    /// flow 映射里是否有 key（词边界匹配，nameserver 不误命中
    /// direct-nameserver / nameserver-policy）。
    private static func flowHasKey(_ text: String, key: String) -> Bool {
        let pattern = "(?<![A-Za-z-])" + NSRegularExpression.escapedPattern(for: key)
            + "\\s*:"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// flow 映射里把 key 的标量值替换为 value（全部出现：重复键后写
    /// 覆盖，只换第一处会被第二处盖回去）。
    private static func flowReplaceScalar(
        _ text: String, key: String, value: String
    ) -> String {
        let pattern = "((?<![A-Za-z-])"
            + NSRegularExpression.escapedPattern(for: key) + "\\s*:\\s*)[^,}]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: "$1" + value.replacingOccurrences(of: "$", with: "$$"))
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
