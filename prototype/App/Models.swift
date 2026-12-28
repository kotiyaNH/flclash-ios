import Foundation

// MARK: - 与隧道扩展的命令契约（sendProviderMessage，JSON）
//
// 请求：{"cmd": <命令名>, ...参数}
//   status                 -> {running, version?, mode?, connectionCount?}
//   traffic                -> {upRate, downRate, upTotal, downTotal}（B/s、B）
//   logs                   -> {logs: [String] | [{time, level, message}]}
//   proxies                -> {groups: [{name, type, now, all: [{name, type, delay}]}]}
//   select  {group, name}  -> {}
//   mode    {mode?}        -> {mode}；无参查询，带参设置 rule|global|direct
//   connections            -> {connections: [{id, host, destinationPort, network,
//                              type, chains, rule, upload, download, start}]}
//   closeConnection {id}   -> {}
//   closeAllConnections    -> {}
//   delay   {group?, name?, url?, timeout?}
//                          -> {results: {节点名: ms}}（-1 超时、-2 失败）
//                              或 {name, delay} 单条
//   settings {...}         -> {}；核心可控项热应用，失败回 {error}
// 响应平铺顶层 JSON；错误 {"error": "..."}。旧版 {"ok": false} 一并兼容。
// 隧道未运行时主 App 不发消息、明确报错，不假装生效；
// 模式/节点/设置可离线预选，启动时经 providerConfiguration 带入
// （configYAML / mode / selectedProxies / settings）。

enum TunnelCommand: String {
    case status
    case traffic
    case logs
    case proxies
    case select
    case mode
    case connections
    case closeConnection
    case closeAllConnections
    case delay
    case settings
}

enum TunnelError: LocalizedError {
    case notRunning
    case timeout
    case badResponse
    case core(String)
    case noProfile
    case configTooLarge(bytes: Int)

    var errorDescription: String? {
        switch self {
        case .notRunning:
            return "隧道未在运行，先在首页开启后再操作"
        case .timeout:
            return "扩展没有响应（超时）"
        case .badResponse:
            return "扩展返回了无法识别的数据"
        case .core(let message):
            return message
        case .noProfile:
            return "还没有选择配置"
        case .configTooLarge(let bytes):
            return "配置体积过大（\(Format.bytes(Int64(bytes)))），"
                + "经 VPN 偏好设置传给扩展会失败，请精简规则后重试"
        }
    }
}

/// 出站模式，与核心 mode 一一对应。
enum ProxyMode: String, CaseIterable, Identifiable {
    case rule
    case global
    case direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rule: return "规则"
        case .global: return "全局"
        case .direct: return "直连"
        }
    }

    var icon: String {
        switch self {
        case .rule: return "list.bullet.rectangle"
        case .global: return "globe"
        case .direct: return "arrow.right.circle"
        }
    }
}

/// 流量快照：速率 B/s，总量 B。
struct TrafficSnapshot: Equatable {
    var upRate: Int64 = 0
    var downRate: Int64 = 0
    var upTotal: Int64 = 0
    var downTotal: Int64 = 0

    static let zero = TrafficSnapshot()
}

/// 流量曲线采样点（每秒一个，保留最近 60 个）。
struct TrafficSample: Identifiable, Equatable {
    var id: Int
    var upRate: Int64
    var downRate: Int64
}

struct ProxyNode: Identifiable, Equatable {
    var name: String
    var type: String?
    /// 延迟 ms；nil 未测，-1 超时，-2 失败（与核心 delay.test 约定一致）。
    var delay: Int?

    var id: String { name }

    var delayText: String? {
        guard let delay else { return nil }
        if delay == -1 { return "超时" }
        if delay < 0 { return "失败" }
        return "\(delay) ms"
    }
}

struct ProxyGroup: Identifiable, Equatable {
    var name: String
    var type: String?
    /// 当前选中的节点名。
    var now: String?
    var nodes: [ProxyNode]

    var id: String { name }
    /// 只有 Selector 类组可手动切换；URLTest/Fallback 等由核心自动选。
    var isSelectable: Bool {
        guard let type else { return true }
        return type.lowercased().contains("select")
    }
}

struct CoreStatus: Equatable {
    var running: Bool
    var version: String?
    var mode: String?
    var connectionCount: Int?
}

/// 一条活动连接（connections 命令）。
struct ConnectionInfo: Identifiable, Equatable {
    var id: String
    var host: String
    var destinationPort: String?
    var network: String?
    var type: String?
    /// 代理链，如 ["节点A", "组名"]，界面显示首个。
    var chains: [String]
    var rule: String?
    var upload: Int64
    var download: Int64
    var start: String?

    var title: String {
        if let destinationPort, !destinationPort.isEmpty {
            return "\(host):\(destinationPort)"
        }
        return host
    }
}

struct LogEntry: Identifiable, Equatable {
    var id: Int
    var time: String?
    var level: String?
    var message: String

    var line: String {
        [time, level.map { "[\($0)]" }, message]
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

// MARK: - 响应解析（容错多键名，扩展侧字段微调不至于全盘失效）

enum ProviderResponse {
    /// 解析响应；顶层带 error 或 ok=false 时抛 TunnelError.core。
    static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw TunnelError.badResponse
        }
        if let reason = dict["error"] as? String, !reason.isEmpty {
            throw TunnelError.core(reason)
        }
        if let ok = dict["ok"] as? Bool, !ok {
            let reason = (dict["message"] as? String)
                ?? "扩展返回失败，但没说明原因"
            throw TunnelError.core(reason)
        }
        return dict
    }

    static func traffic(from dict: [String: Any]) -> TrafficSnapshot {
        TrafficSnapshot(
            upRate: int64(dict, ["upRate", "upSpeed", "uploadSpeed", "up", "upload"]),
            downRate: int64(dict, ["downRate", "downSpeed", "downloadSpeed", "down", "download"]),
            upTotal: int64(dict, ["upTotal", "totalUp", "uploadTotal", "upBytes"]),
            downTotal: int64(dict, ["downTotal", "totalDown", "downloadTotal", "downBytes"])
        )
    }

    static func coreStatus(from dict: [String: Any]) -> CoreStatus {
        CoreStatus(
            running: (dict["running"] as? Bool) ?? true,
            version: dict["version"] as? String,
            mode: dict["mode"] as? String,
            connectionCount: (dict["connectionCount"] as? NSNumber)?.intValue
                ?? (dict["connections"] as? NSNumber)?.intValue
        )
    }

    static func mode(from dict: [String: Any]) -> ProxyMode? {
        guard let raw = dict["mode"] as? String else { return nil }
        return ProxyMode(rawValue: raw.lowercased())
    }

    static func logs(from dict: [String: Any]) -> [LogEntry] {
        let raw = (dict["logs"] as? [Any]) ?? (dict["lines"] as? [Any]) ?? []
        return raw.enumerated().map { index, item in
            if let line = item as? String {
                return LogEntry(id: index, time: nil, level: nil, message: line)
            }
            if let entry = item as? [String: Any] {
                return LogEntry(
                    id: index,
                    time: entry["time"] as? String,
                    level: entry["level"] as? String,
                    message: (entry["message"] as? String)
                        ?? (entry["msg"] as? String) ?? ""
                )
            }
            return LogEntry(id: index, time: nil, level: nil,
                            message: String(describing: item))
        }
    }

    static func proxyGroups(from dict: [String: Any]) -> [ProxyGroup] {
        let rawGroups = (dict["groups"] as? [Any])
            ?? (dict["proxies"] as? [Any])
            ?? []
        return rawGroups.compactMap { item in
            guard let group = item as? [String: Any],
                  let name = group["name"] as? String else { return nil }
            let rawNodes = (group["all"] as? [Any])
                ?? (group["nodes"] as? [Any])
                ?? (group["proxies"] as? [Any])
                ?? []
            let nodes: [ProxyNode] = rawNodes.compactMap { node in
                if let nodeName = node as? String {
                    return ProxyNode(name: nodeName, type: nil, delay: nil)
                }
                guard let nodeDict = node as? [String: Any],
                      let nodeName = nodeDict["name"] as? String else { return nil }
                return ProxyNode(
                    name: nodeName,
                    type: nodeDict["type"] as? String,
                    delay: (nodeDict["delay"] as? NSNumber)?.intValue
                        ?? (nodeDict["value"] as? NSNumber)?.intValue
                )
            }
            return ProxyGroup(
                name: name,
                type: group["type"] as? String,
                now: (group["now"] as? String)
                    ?? (group["selected"] as? String)
                    ?? (group["current"] as? String),
                nodes: nodes
            )
        }
    }

    static func connections(from dict: [String: Any]) -> [ConnectionInfo] {
        let raw = (dict["connections"] as? [Any]) ?? []
        return raw.enumerated().compactMap { index, item in
            guard let conn = item as? [String: Any] else { return nil }
            let metadata = conn["metadata"] as? [String: Any] ?? [:]
            func str(_ keys: [String]) -> String? {
                for key in keys {
                    if let value = conn[key] as? String, !value.isEmpty { return value }
                    if let value = metadata[key] as? String, !value.isEmpty { return value }
                    if let value = conn[key] as? NSNumber { return value.stringValue }
                    if let value = metadata[key] as? NSNumber { return value.stringValue }
                }
                return nil
            }
            let host = str(["host", "destinationIP", "dst", "destination"]) ?? "未知目标"
            let chains = (conn["chains"] as? [Any])?.compactMap { $0 as? String } ?? []
            return ConnectionInfo(
                id: str(["id"]) ?? "conn-\(index)",
                host: host,
                destinationPort: str(["destinationPort", "dstPort", "port"]),
                network: str(["network"]),
                type: str(["type"]),
                chains: chains,
                rule: str(["rule"]),
                upload: int64(conn, ["upload", "up"]),
                download: int64(conn, ["download", "down"]),
                start: str(["start", "startTime"])
            )
        }
    }

    /// delay 响应 -> [节点名: ms]。兼容 results 字典 / delays 数组 / 单条。
    static func delays(from dict: [String: Any]) -> [String: Int] {
        var result: [String: Int] = [:]
        if let results = dict["results"] as? [String: Any] {
            for (name, value) in results {
                if let number = value as? NSNumber {
                    result[name] = number.intValue
                } else if let entry = value as? [String: Any],
                          let number = (entry["delay"] as? NSNumber)
                            ?? (entry["value"] as? NSNumber) {
                    result[name] = number.intValue
                }
            }
        }
        if let list = (dict["delays"] as? [Any]) ?? (dict["results"] as? [Any]) {
            for item in list {
                guard let entry = item as? [String: Any],
                      let name = entry["name"] as? String,
                      let number = (entry["delay"] as? NSNumber)
                        ?? (entry["value"] as? NSNumber) else { continue }
                result[name] = number.intValue
            }
        }
        if result.isEmpty,
           let name = dict["name"] as? String,
           let number = (dict["delay"] as? NSNumber) ?? (dict["value"] as? NSNumber) {
            result[name] = number.intValue
        }
        return result
    }

    private static func int64(_ dict: [String: Any], _ keys: [String]) -> Int64 {
        for key in keys {
            if let number = dict[key] as? NSNumber {
                return number.int64Value
            }
        }
        return 0
    }
}

// MARK: - 格式化

enum Format {
    /// 字节数 -> "1.23 MB"
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .binary)
    }

    /// 速率 B/s -> "1.23 MB/s"
    static func rate(_ value: Int64) -> String {
        bytes(value) + "/s"
    }
}
