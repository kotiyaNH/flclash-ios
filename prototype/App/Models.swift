import Foundation

// MARK: - 与隧道扩展的命令契约（sendProviderMessage，JSON）
//
// 请求：{"cmd": <命令名>, ...参数}
//   status                 -> {running, version?, mode?, connectionCount?,
//                              stage?, stageTitle?, attemptID?, lastError?,
//                              lastErrorStage?, previousAttempt?, startupLogTail?}
//   traffic                -> {upRate, downRate, upTotal, downTotal}（B/s、B）
//   logs                   -> {logs: [String] | [{time, level, message}],
//                              startupLogs?: [String]}
//   proxies                -> {groups: [{name, type, now, all: [{name, type, delay}]}]
//                              | {组名: {type, now, all, order}}}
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
// （configYAML / name / mode / selectedProxies / settings /
//  attemptID / sanitized）。attemptID 每次开启新生成，扩展在 status
// 与启动失败 error 里回带，主 App 靠它把失败证据对到本次尝试；
// 启动失败 error 的 domain 为扩展 ID + ".start"，code 为阶段序号，
// 描述带 "[attempt:<id> stage:<raw>]" 前缀。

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
    /// 扩展当前启动阶段 raw 值（connecting 探针期间也有）。
    var stage: String?
    /// 阶段的人话标题，界面直接展示。
    var stageTitle: String?
    /// 核心拒绝配置等非致命错误：隧道 connected 但核心以空配置保活时带原因。
    var lastError: String?
    var lastErrorStage: String?
    /// 扩展回带的本次尝试 ID，与主 App 发出的一致才算对上。
    var attemptID: String?
}

/// 一次开启失败的定版记录：首页失败卡与日志页都读它，
/// 落盘后 App 重启也能回看上次为什么没连上。
struct TunnelFailure: Codable, Equatable {
    /// 失败阶段 raw 值（扩展 stage / error 前缀里的 stage），未知为 nil。
    var stage: String?
    /// 阶段人话标题，如「隧道已连接但配置被核心拒绝」。
    var stageTitle: String
    /// 原因全文（可选中、可复制，不截断）。
    var message: String
    var at: Date
    /// 证据来源：disconnectError（扩展干净失败）/ crash（崩溃或被回收）/
    /// notStarted（扩展没起来）/ dropped（连上后掉线）/
    /// fallback（connected 但配置被拒）/ startRequest（保存或发出请求就失败）。
    var source: String
    var attemptID: String?

    /// 「复制详情」用的纯文本：标题、时间、阶段、尝试 ID、原因齐全。
    var copyText: String {
        var lines = [
            "FlClash 开启失败：\(stageTitle)",
            "时间：\(Format.dateTime(at))",
        ]
        if let stage {
            lines.append("阶段：\(stage)")
        }
        if let attemptID {
            lines.append("尝试 ID：\(attemptID)")
        }
        lines.append("原因：\(message)")
        return lines.joined(separator: "\n")
    }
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
                ?? (dict["connections"] as? NSNumber)?.intValue,
            stage: nonEmptyString(dict["stage"]),
            stageTitle: nonEmptyString(dict["stageTitle"]),
            lastError: nonEmptyString(dict["lastError"]),
            lastErrorStage: nonEmptyString(dict["lastErrorStage"]),
            attemptID: nonEmptyString(dict["attemptID"])
        )
    }

    /// status 响应里的启动日志尾巴（connecting 探针/connected 都可能带）。
    static func startupLogTail(from dict: [String: Any]) -> [String] {
        stringLines(dict["startupLogTail"])
    }

    /// logs 响应里的启动日志全量段。
    static func startupLogs(from dict: [String: Any]) -> [String] {
        stringLines(dict["startupLogs"])
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let text = value as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return text
    }

    /// [String] 直收；单字符串按行拆；字典行取 message/msg。
    private static func stringLines(_ value: Any?) -> [String] {
        if let lines = value as? [Any] {
            return lines.compactMap { item in
                if let line = item as? String { return line }
                if let entry = item as? [String: Any] {
                    return (entry["message"] as? String)
                        ?? (entry["msg"] as? String)
                }
                return nil
            }
        }
        if let text = value as? String, !text.isEmpty {
            return text.components(separatedBy: "\n")
        }
        return []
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

    /// 兼容两种形态：数组 [{name, type, now, all}] 与字典
    /// {组名: {type, now, all, order}}（字典形按 order 升序，
    /// 无 order 的排后面并按组名稳定排序）。
    static func proxyGroups(from dict: [String: Any]) -> [ProxyGroup] {
        if let rawGroups = (dict["groups"] as? [Any])
            ?? (dict["proxies"] as? [Any]) {
            return rawGroups.compactMap { item in
                guard let group = item as? [String: Any],
                      let name = group["name"] as? String else { return nil }
                return proxyGroup(name: name, from: group)
            }
        }
        if let groupDict = (dict["groups"] as? [String: Any])
            ?? (dict["proxies"] as? [String: Any]) {
            let entries: [(order: Int, name: String, group: ProxyGroup)] =
                groupDict.compactMap { key, value in
                    guard let group = value as? [String: Any] else { return nil }
                    let name = (group["name"] as? String) ?? key
                    let order = (group["order"] as? NSNumber)?.intValue
                        ?? Int.max
                    return (order: order, name: name,
                            group: proxyGroup(name: name, from: group))
                }
            return entries
                .sorted { lhs, rhs in
                    if lhs.order != rhs.order { return lhs.order < rhs.order }
                    return lhs.name < rhs.name
                }
                .map { $0.group }
        }
        return []
    }

    private static func proxyGroup(
        name: String, from group: [String: Any]
    ) -> ProxyGroup {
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

    /// 失败时间 -> "2026年12月29日 15:43:08"（跟随系统地区）。
    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }
}
