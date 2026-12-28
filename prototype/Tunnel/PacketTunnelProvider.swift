import Foundation
import Network
import NetworkExtension
import os

/// FlClash iOS Packet Tunnel 扩展（原型第一阶段）。
///
/// 架构约定（与主 App 对齐）：
/// - 主 App com.lalve.livecontainer，扩展 com.lalve.livecontainer.tunnel。
/// - 不依赖 App Group（签名后未生效）：配置 YAML 经
///   NETunnelProviderProtocol.providerConfiguration 下发，键 yaml(String)、name(String)；
///   控制/状态/流量/日志/切节点经 sendProviderMessage 的 JSON 协议（见 handleAppMessage）。
/// - 流量面：setTunnelNetworkSettings 建 utun，dup 出 fd 交 Concord 核心
///   concord_adopt_fd，再以 tun.start {"kind":"inherited"} 让核心用户态栈接管。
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

    private let logger = Logger(subsystem: "com.lalve.livecontainer.tunnel", category: "provider")
    private let core = ConcordCore.shared
    private let stateLock = NSLock()

    private var profileName = ""
    private var startedAt: Date?
    private var tunRunning = false
    /// engine.state 订阅缓存的最新 EngineStatus（原始 JSON 对象）。
    private var engineStatus: [String: Any]?
    /// traffic.watch 缓存的最新 Traffic（up/down/totalUp/totalDown，字节/秒与累计）。
    private var latestTraffic: [String: Any]?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var pathMonitor: NWPathMonitor?
    private var lastPathSignature: String?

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
                core.appendLog("隧道启动失败：\(error.localizedDescription)")
                completionHandler(error)
            }
        }
    }

    private func start(options: [String: NSObject]?) async throws {
        // 1. 读配置：providerConfiguration 为主，startTunnel options 兜底（同键名）。
        let providerConfig = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let yaml = (providerConfig?["yaml"] as? String) ?? (options?["yaml"] as? String)
        let name = (providerConfig?["name"] as? String) ?? (options?["name"] as? String) ?? "FlClash"
        guard let yaml, !yaml.isEmpty else {
            throw TunnelError.missingConfig
        }
        stateLock.lock()
        profileName = name
        stateLock.unlock()

        // 2. 写扩展沙盒 home：核心 core.init 要 home 目录，config.apply 以
        //    whole 源读 profile 文件。geo/规则集/provider 缓存也都落在这里。
        let home = try prepareHome()
        let profileFile = home.appendingPathComponent("profile.yaml")
        try yaml.write(to: profileFile, atomically: true, encoding: .utf8)
        core.appendLog("配置「\(name)」已写入 \(profileFile.path)（\(yaml.utf8.count) 字节）")

        // 3. 启动核心 + 会话握手。concord_start 进程内只真正启动一次，
        //    扩展进程被复用时这里是空转，靠后面的 init/apply 刷新状态。
        try core.startCore()
        let hello = try await core.openSession(clientName: "FlClash iOS Tunnel", clientVersion: "0.1.0")
        if let engine = hello["engine"] as? [String: Any] {
            cacheEngineStatus(engine)
        }
        core.appendLog("core.hello 完成：\(hello["server"] ?? [:])")

        // 4. 初始化 + 应用配置。apply 可能触发 provider/geo 下载，给足超时；
        //    但 startTunnel 本身有系统时限，冷启动大配置的风险见 README。
        _ = try await core.call(method: "core.init", params: ["home": home.path], timeout: 30)
        let applied = try await core.call(
            method: "config.apply",
            params: ["source": ["whole": ["path": profileFile.path]]],
            timeout: 120
        )
        core.appendLog("config.apply 完成：\(String(data: applied, encoding: .utf8) ?? "{}")")

        // 5. 订阅日志/流量/引擎状态，喂 handleAppMessage 的缓存。
        //    订阅失败不拦隧道启动（流量面优先），只记日志。
        await subscribeStreams()

        // 6. 下发系统网络设置（默认路由 + DNS 全匹配 + MTU，IPv4/IPv6 双栈）。
        try await setTunnelNetworkSettings(makeNetworkSettings())
        core.appendLog("setTunnelNetworkSettings 完成")

        // 7. 拿 utun fd：packetFlow 的 socket.fileDescriptor 是业界通行做法
        //    （WireGuard/sing-box 同款 KVC）。fd 所有权归 packetFlow，必须 dup
        //    一份再交核心——concord_adopt_fd 接管并负责关闭交过去的那份。
        let rawFD = try tunnelFileDescriptor()
        let dupFD = dup(rawFD)
        guard dupFD >= 0 else {
            throw TunnelError.duplicateFDFailed(errno: errno)
        }
        let handle = core.adoptFD(dupFD)
        guard handle != 0 else {
            // 核心未启动时 fd 已被核心关闭，无需再 close。
            throw TunnelError.adoptFDFailed
        }

        // 8. 核心接管 TUN。tun.start 成功即引擎进入 running（核心内部
        //    start_admitted 连带 reconcile listeners），无需再 engine.start。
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
        stateLock.unlock()
        startMemoryPressureMonitor()
        startPathMonitor()
        core.appendLog("隧道已启动（配置「\(name)」，MTU \(TunnelNet.mtu)，双栈默认路由）")
    }

    private func makeNetworkSettings() -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: TunnelNet.ipv4Address)

        let ipv4 = NEIPv4Settings(addresses: [TunnelNet.ipv4Address], subnetMasks: [TunnelNet.ipv4Mask])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        // v1 不设 excludedRoutes：局域网流量也进隧道，由规则 DIRECT 放行，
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

    private func tunnelFileDescriptor() throws -> Int32 {
        guard let value = packetFlow.value(forKeyPath: "socket.fileDescriptor") as? NSNumber else {
            throw TunnelError.tunnelFDUnavailable
        }
        let fd = value.int32Value
        guard fd >= 0 else { throw TunnelError.tunnelFDUnavailable }
        return fd
    }

    private func prepareHome() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let home = base.appendingPathComponent("concord-home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        // geo 种子：CI 把 Country.mmdb / GeoSite.dat 平铺进 appex 根，
        // 首启拷进 home（核心从 home 根读），已存在不覆盖（保留核心自更新的）。
        for seed in ["Country.mmdb", "GeoSite.dat", "ASN.mmdb", "geoip.metadb"] {
            let dest = home.appendingPathComponent(seed)
            if FileManager.default.fileExists(atPath: dest.path) { continue }
            let name = (seed as NSString).deletingPathExtension
            let ext = (seed as NSString).pathExtension
            if let src = Bundle.main.url(forResource: name, withExtension: ext) {
                try? FileManager.default.copyItem(at: src, to: dest)
            }
        }
        return home
    }

    private func subscribeStreams() async {
        // 日志：log.watch 事件 LogEntry{level,time,text} 进环形缓冲。
        do {
            _ = try await core.callStream(
                method: "log.watch",
                params: ["level": "info", "credit": 16],
                timeout: 10
            ) { [weak self] events in
                for event in events {
                    guard let object = (try? JSONSerialization.jsonObject(with: event)) as? [String: Any],
                          let text = object["text"] as? String else { continue }
                    let level = object["level"] as? String ?? "info"
                    self?.core.appendLog("[\(level)] \(text)")
                }
            }
        } catch {
            core.appendLog("log.watch 订阅失败：\(error.localizedDescription)")
        }
        // 流量：traffic.watch 首响应 snapshot 即当前 Traffic，事件每秒一批。
        do {
            let stream = try await core.callStream(
                method: "traffic.watch",
                params: ["intervalMs": 1000, "credit": 16],
                timeout: 10
            ) { [weak self] events in
                if let last = events.last,
                   let object = (try? JSONSerialization.jsonObject(with: last)) as? [String: Any] {
                    self?.cacheTraffic(object)
                }
            }
            if let snapshot = stream.snapshot,
               let object = (try? JSONSerialization.jsonObject(with: snapshot)) as? [String: Any] {
                cacheTraffic(object)
            }
        } catch {
            core.appendLog("traffic.watch 订阅失败：\(error.localizedDescription)")
        }
        // 引擎状态：engine.state snapshot + 变更事件。
        do {
            let stream = try await core.callStream(
                method: "engine.state",
                params: ["credit": 16],
                timeout: 10
            ) { [weak self] events in
                if let last = events.last,
                   let object = (try? JSONSerialization.jsonObject(with: last)) as? [String: Any] {
                    self?.cacheEngineStatus(object)
                }
            }
            if let snapshot = stream.snapshot,
               let object = (try? JSONSerialization.jsonObject(with: snapshot)) as? [String: Any] {
                cacheEngineStatus(object)
            }
        } catch {
            core.appendLog("engine.state 订阅失败：\(error.localizedDescription)")
        }
    }

    // MARK: 停止与生命周期

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        core.appendLog("stopTunnel（reason rawValue=\(reason.rawValue)）")
        stopMonitors()
        stateLock.lock()
        tunRunning = false
        startedAt = nil
        stateLock.unlock()
        Task {
            // 尽力而为、短超时：系统给 stop 的时间有限，卡住会被强杀。
            // tun.stop 在 host_owns_tun 平台清 adopted fd 并关 TUN；
            // engine.stop 再停 listeners。核心进程无停止 API，靠系统回收扩展进程。
            _ = try? await core.call(method: "tun.stop", params: [:], timeout: 2)
            _ = try? await core.call(method: "engine.stop", params: [:], timeout: 2)
            core.closeSession()
            completionHandler()
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        // 睡前主动释放可回收内存，降低被系统回收的概率；不等结果。
        Task { _ = try? await core.call(method: "core.releaseMemory", params: [:], timeout: 2) }
        completionHandler()
    }

    override func wake() {
        core.appendLog("wake")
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
            // 与 concord_memory_pressure 口径对齐：0 无、2 warning、3 critical。
            let level: Int32 = event.contains(.critical) ? 3 : (event.contains(.warning) ? 2 : 0)
            self.core.setMemoryPressure(level: level)
            if level > 0 {
                self.core.appendLog("内存压力 level=\(level)，已通知核心收缩")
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
            guard let self else { return }
            // 以接口集合+状态为签名，变化才通知核心（Wi-Fi/蜂窝切换等）：
            // network.update 让核心关掉旧网络上的连接并重置解析器连接。
            let signature = path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",")
                + "|\(path.status)"
            self.stateLock.lock()
            let changed = self.lastPathSignature != nil && self.lastPathSignature != signature
            let running = self.tunRunning
            self.lastPathSignature = signature
            self.stateLock.unlock()
            guard changed, running else { return }
            self.core.appendLog("物理网络变化（\(signature)），通知核心 network.update")
            Task {
                _ = try? await self.core.call(
                    method: "network.update",
                    params: ["interfaceChanged": true],
                    timeout: 5
                )
            }
        }
        pathMonitor = monitor
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    private func stopMonitors() {
        stopMemoryPressureMonitor()
        pathMonitor?.cancel()
        pathMonitor = nil
        stateLock.lock()
        lastPathSignature = nil
        stateLock.unlock()
    }

    // MARK: 主 App 消息协议
    //
    // 请求：{"cmd":"status"|"traffic"|"logs"|"proxies"|"select",
    //        "group":"…","name":"…","limit":200}
    // 响应：{"ok":true, …字段平铺在顶层…} 或 {"ok":false,"error":"…"}
    //（与主 App Models.swift 约定一致：status/traffic 字段在顶层，
    //  logs 为 {"logs":[…]}，proxies 为核心 proxy.groups 原样含 groups 键）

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
        guard let request = (try? JSONSerialization.jsonObject(with: messageData)) as? [String: Any],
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
                let limit = (request["limit"] as? NSNumber)?.intValue ?? 200
                return Self.response(ok: true, result: ["logs": core.recentLogs(limit: limit)])
            case "proxies":
                let data = try await core.call(method: "proxy.groups", params: [:], timeout: 10)
                return Self.response(ok: true, result: try Self.jsonObject(data))
            case "select":
                guard let group = request["group"] as? String,
                      let name = request["name"] as? String else {
                    return Self.response(ok: false, error: "select 需要 group 与 name")
                }
                // 核心口径：proxy.select {group, proxy}，proxy 为空串表示清除选择。
                let data = try await core.call(
                    method: "proxy.select",
                    params: ["group": group, "proxy": name],
                    timeout: 10
                )
                return Self.response(ok: true, result: try Self.jsonObject(data))
            default:
                return Self.response(ok: false, error: "未知 cmd：\(cmd)")
            }
        } catch {
            return Self.response(ok: false, error: error.localizedDescription)
        }
    }

    private func statusObject() -> [String: Any] {
        stateLock.lock()
        defer { stateLock.unlock() }
        var status: [String: Any] = [
            "running": tunRunning,
            "coreStarted": core.isCoreStarted,
            "name": profileName,
            "mtu": TunnelNet.mtu,
        ]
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

    private static func jsonObject(_ data: Data) throws -> Any {
        try JSONSerialization.jsonObject(with: data)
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

    // MARK: 缓存

    private func cacheEngineStatus(_ status: [String: Any]) {
        stateLock.lock()
        engineStatus = status
        stateLock.unlock()
    }

    private func cacheTraffic(_ traffic: [String: Any]) {
        stateLock.lock()
        latestTraffic = traffic
        stateLock.unlock()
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

enum TunnelError: LocalizedError {
    case missingConfig
    case tunnelFDUnavailable
    case duplicateFDFailed(errno: Int32)
    case adoptFDFailed

    var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "providerConfiguration 缺少 yaml 配置"
        case .tunnelFDUnavailable:
            return "拿不到 utun fd（packetFlow socket.fileDescriptor 不可用）"
        case .duplicateFDFailed(let code):
            return "dup utun fd 失败（errno=\(code)）"
        case .adoptFDFailed:
            return "concord_adopt_fd 返回 0（核心未启动）"
        }
    }
}
