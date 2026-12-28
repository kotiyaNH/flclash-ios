import Combine
import Foundation
import SwiftUI

/// 外观模式（工具页设置，深浅色完整）。
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 全局设置与离线预选，存 UserDefaults。
/// 隧道未运行时改模式/节点/核心项只落在这里预选，
/// 启动时经 providerConfiguration 带入扩展；运行时改则另发命令热应用。
@MainActor
final class AppSettings: ObservableObject {
    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    /// 预选/当前出站模式。
    @Published var mode: ProxyMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.mode) }
    }
    /// 预选节点：[代理组名: 节点名]，在线切换也同步记录。
    @Published var selectedProxies: [String: String] {
        didSet {
            if let data = try? JSONEncoder().encode(selectedProxies) {
                defaults.set(data, forKey: Keys.selectedProxies)
            }
        }
    }

    // 核心可控项（settings 命令 / providerConfiguration.settings 同一份键名）
    @Published var ipv6: Bool { didSet { defaults.set(ipv6, forKey: Keys.ipv6) } }
    @Published var sniffing: Bool { didSet { defaults.set(sniffing, forKey: Keys.sniffing) } }
    @Published var allowLan: Bool { didSet { defaults.set(allowLan, forKey: Keys.allowLan) } }
    @Published var unifiedDelay: Bool { didSet { defaults.set(unifiedDelay, forKey: Keys.unifiedDelay) } }
    @Published var tcpConcurrent: Bool { didSet { defaults.set(tcpConcurrent, forKey: Keys.tcpConcurrent) } }
    /// silent | error | warning | info | debug
    @Published var logLevel: String { didSet { defaults.set(logLevel, forKey: Keys.logLevel) } }
    /// 按需连接（NEOnDemandRule，主 App 侧生效，启动/保存时写入 VPN 配置）。
    @Published var onDemand: Bool { didSet { defaults.set(onDemand, forKey: Keys.onDemand) } }
    /// 延迟测试地址，delay 命令 url 参数。
    @Published var delayTestURL: String { didSet { defaults.set(delayTestURL, forKey: Keys.delayTestURL) } }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let appearance = "flclash.appearance"
        static let mode = "flclash.mode"
        static let selectedProxies = "flclash.selectedProxies"
        static let ipv6 = "flclash.ipv6"
        static let sniffing = "flclash.sniffing"
        static let allowLan = "flclash.allowLan"
        static let unifiedDelay = "flclash.unifiedDelay"
        static let tcpConcurrent = "flclash.tcpConcurrent"
        static let logLevel = "flclash.logLevel"
        static let onDemand = "flclash.onDemand"
        static let delayTestURL = "flclash.delayTestURL"
    }

    init() {
        appearance = AppearanceMode(
            rawValue: defaults.string(forKey: Keys.appearance) ?? ""
        ) ?? .system
        mode = ProxyMode(
            rawValue: defaults.string(forKey: Keys.mode) ?? ""
        ) ?? .rule
        if let data = defaults.data(forKey: Keys.selectedProxies),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            selectedProxies = decoded
        } else {
            selectedProxies = [:]
        }
        // 默认值对齐 FlClash 原版：IPv6 开、嗅探开、局域网共享关、
        // 统一延迟开、TCP 并发开、日志 info、按需连接关。
        ipv6 = defaults.object(forKey: Keys.ipv6) as? Bool ?? true
        sniffing = defaults.object(forKey: Keys.sniffing) as? Bool ?? true
        allowLan = defaults.object(forKey: Keys.allowLan) as? Bool ?? false
        unifiedDelay = defaults.object(forKey: Keys.unifiedDelay) as? Bool ?? true
        tcpConcurrent = defaults.object(forKey: Keys.tcpConcurrent) as? Bool ?? true
        logLevel = defaults.string(forKey: Keys.logLevel) ?? "info"
        onDemand = defaults.object(forKey: Keys.onDemand) as? Bool ?? false
        delayTestURL = defaults.string(forKey: Keys.delayTestURL)
            ?? "https://www.gstatic.com/generate_204"
    }

    /// 发给扩展的核心设置平铺字典（settings 命令与启动带入共用）。
    var coreSettingsPayload: [String: Any] {
        [
            "ipv6": ipv6,
            "sniffing": sniffing,
            "allowLan": allowLan,
            "unifiedDelay": unifiedDelay,
            "tcpConcurrent": tcpConcurrent,
            "logLevel": logLevel,
        ]
    }

    func rememberSelection(group: String, name: String) {
        selectedProxies[group] = name
    }
}
