import Foundation

// MARK: - 与隧道扩展的通信协议（sendProviderMessage，JSON）
//
// 请求：{"cmd":"status"|"traffic"|"logs"|"proxies"|"select",
//        "group":"<代理组名>","name":"<节点名>"}（group/name 仅 select 用）
// 响应：JSON 对象，必含 "ok": true/false；ok=false 时含 "error" 或 "message"。
//
// 字段名约定（扩展侧按此实现，主 App 侧另做多键名容错，见下方解析）：
//   status  -> {"ok":true,"running":true,"version":"...","mode":"rule"}
//   traffic -> {"ok":true,"upRate":0,"downRate":0,"upTotal":0,"downTotal":0}
//              速率单位 B/s，总量单位 B
//   logs    -> {"ok":true,"logs":["...","..."]}
//              或 [{"time":"...","level":"info","message":"..."}]
//   proxies -> {"ok":true,"groups":[{"name":"...","type":"Selector",
//              "now":"<当前节点>","all":[{"name":"...","type":"...","delay":123}]}]}
//              all 也可以是纯字符串数组 ["节点A","节点B"]
//   select  -> {"ok":true}

enum TunnelCommand: String {
    case status
    case traffic
    case logs
    case proxies
    case select
}

enum TunnelError: LocalizedError {
    case notRunning
    case timeout
    case badResponse
    case core(String)
    case noProfile

    var errorDescription: String? {
        switch self {
        case .notRunning:
            return "隧道未在运行，无法与扩展通信"
        case .timeout:
            return "扩展没有响应（超时）"
        case .badResponse:
            return "扩展返回了无法识别的数据"
        case .core(let message):
            return message
        case .noProfile:
            return "还没有选择配置"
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

struct ProxyNode: Identifiable, Equatable {
    var name: String
    var type: String?
    /// 延迟 ms；扩展未提供时为 nil，界面不显示，不编造。
    var delay: Int?

    var id: String { name }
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
}

// MARK: - 响应解析（容错多键名，扩展侧字段微调不至于全盘失效）

enum ProviderResponse {
    /// 解析响应并校验 ok；ok=false 抛 TunnelError.core(扩展给的原因)。
    static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw TunnelError.badResponse
        }
        if let ok = dict["ok"] as? Bool, !ok {
            let reason = (dict["error"] as? String)
                ?? (dict["message"] as? String)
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
            mode: dict["mode"] as? String
        )
    }

    static func logs(from dict: [String: Any]) -> [String] {
        let raw = (dict["logs"] as? [Any]) ?? (dict["lines"] as? [Any]) ?? []
        return raw.map { item in
            if let line = item as? String { return line }
            if let entry = item as? [String: Any] {
                let time = entry["time"] as? String
                let level = entry["level"] as? String
                let message = (entry["message"] as? String)
                    ?? (entry["msg"] as? String) ?? ""
                return [time, level.map { "[\($0)]" }, message]
                    .compactMap { $0 }
                    .joined(separator: " ")
            }
            return String(describing: item)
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
                    return ProxyNode(name: nodeName)
                }
                guard let nodeDict = node as? [String: Any],
                      let nodeName = nodeDict["name"] as? String else { return nil }
                return ProxyNode(
                    name: nodeName,
                    type: nodeDict["type"] as? String,
                    delay: (nodeDict["delay"] as? NSNumber)?.intValue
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
