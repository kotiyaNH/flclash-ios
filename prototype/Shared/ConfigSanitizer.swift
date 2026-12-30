import Foundation

/// 订阅配置清洗报告。只含计数与顶层键名，不含节点名/地址/密码，
/// 可安全进日志与状态响应（droppedGroups 例外含组名，diagnosticText 只报其个数）。
struct ConfigReport: Codable, Equatable {
    var proxyCount: Int = 0
    var usableProxyCount: Int = 0
    var unsupportedTypes: [String: Int] = [:]
    var duplicateProxyCount: Int = 0
    var providerCount: Int = 0
    var ruleProviderCount: Int = 0
    var groupCount: Int = 0
    var droppedGroups: [String] = []
    var ruleCount: Int = 0
    var droppedRules: Int = 0
    /// 被改写的引用数：provider 的 path 改写计入此项（规则本身只删不改）。
    var rewrittenRules: Int = 0
    var removedTopLevelKeys: [String] = []
    var topLevelKeys: [String] = []
    var originalBytes: Int = 0
    var sanitizedBytes: Int = 0
    var aggressive: Bool = false
    /// 喂核心 YAML 里 sniffer.enable 的定版值（process 传了 sniffing 时
    /// 必有值；未传且非 aggressive 时为 nil，表示订阅原样未动）。
    /// Optional 是为兼容旧版报告 JSON 解码（缺键不抛错）。
    var snifferEnable: Bool?
    /// sniffer 段处理方式：injected（无段注入规范段）/
    /// subscription-preserved（保留订阅字段只定版 enable）/
    /// subscription+sniff-map（订阅段缺 sniff 协议表，补规范表）/
    /// aggressive-canonical（降级时整段换规范段）/
    /// replaced-uneditable（别名/标量等不可编辑形态整段替换）/
    /// unparsed-unchanged（文档无法切段，未能定版，调用方须警告）。
    var snifferAction: String?

    /// 被跳过的节点数（重名、未知类型、无名等不可用节点）。
    var skippedCount: Int {
        return max(0, proxyCount - usableProxyCount)
    }

    var summary: String {
        var text = "节点 \(proxyCount)（可用 \(usableProxyCount)"
        if skippedCount > 0 { text += "，跳过 \(skippedCount)" }
        text += "），组 \(groupCount)"
        if !droppedGroups.isEmpty { text += "（删组 \(droppedGroups.count)）" }
        text += "，规则 \(ruleCount)"
        if droppedRules > 0 { text += "（删 \(droppedRules)）" }
        text += "，provider \(providerCount)/\(ruleProviderCount)"
        if let snifferEnable {
            text += "，嗅探\(snifferEnable ? "开" : "关")"
            if let snifferAction { text += "（\(snifferAction)）" }
        }
        if !removedTopLevelKeys.isEmpty {
            text += "，移除顶层键 " + removedTopLevelKeys.joined(separator: ",")
        }
        if aggressive { text += "，激进降级" }
        return text
    }

    /// 诊断文本：只含计数/键名/类型名，绝不含节点名、地址、密码、组名。
    var diagnosticText: String {
        var lines: [String] = []
        lines.append("aggressive=\(aggressive) bytes=\(originalBytes)->\(sanitizedBytes)")
        lines.append("topLevelKeys=" + topLevelKeys.joined(separator: ","))
        lines.append("removedTopLevelKeys=" + removedTopLevelKeys.joined(separator: ","))
        lines.append("proxies=\(proxyCount) usable=\(usableProxyCount) skipped=\(skippedCount) duplicates=\(duplicateProxyCount)")
        if !unsupportedTypes.isEmpty {
            let parts = unsupportedTypes.keys.sorted().map { key in
                return "\(key):\(unsupportedTypes[key] ?? 0)"
            }
            lines.append("unsupportedTypes=" + parts.joined(separator: ","))
        }
        lines.append("providers=\(providerCount) ruleProviders=\(ruleProviderCount)")
        lines.append("groups=\(groupCount) droppedGroups=\(droppedGroups.count)")
        lines.append("rules=\(ruleCount) droppedRules=\(droppedRules) rewritten=\(rewrittenRules)")
        if let snifferEnable {
            lines.append("snifferEnable=\(snifferEnable) snifferAction=\(snifferAction ?? "-")")
        }
        return lines.joined(separator: "\n")
    }
}

struct SanitizedConfig {
    var yaml: String
    var report: ConfigReport
    /// 清洗后保留且类型受支持的节点名集合（供 selection 过滤）。
    var usableNames: Set<String>
}

/// 订阅 YAML 行式清洗（纯 Foundation，不引第三方库）。
///
/// 两级：
/// - 一级（默认）：删与 iOS 隧道冲突的顶层段（tun/listeners/外部控制等，
///   含 mesh/mitm——iOS 扩展载不了 tsnet、MITM 限额极小且宿主未接，
///   订阅自带这两段只会让核心空转/报错，剥离并记 removedTopLevelKeys）、
///   本地监听端口归零、allow-lan/geo-auto-update 关、dns.listen 删、
///   节点重名保留首个、删 PROCESS-*/UID 规则、provider 绝对/穿越 path 改写。
///   节点不按类型过滤（anytls/vless/hysteria2 等上游支持的类型原样保留，
///   个别不支持的节点由核心单独搁置，不整份失败）。
/// - 二级（aggressive，apply 仍失败时降级重试）：另删 proxy-providers/
///   rule-providers 段与 RULE-SET 规则、未知类型节点、组内 use: 行
///   （因此变空的组整组删除并连带清理引用它的组员/规则）。
///
/// sniffer 定版（sniffing 参数，settings.sniffing 的唯一落点）：
/// 上游 Concord 的 config.patch 没有 sniffing/sniffer 字段（对照
/// app/lib/core/api/core_api.dart 的 ConfigPatch 与 mapping.dart 的
/// configPatchOf，嗅探只经 recipe 把 sniffer 段写进 profile YAML），
/// 所以开/关都必须落到喂核心 YAML 的 sniffer.enable，不靠 patch 猜字段。
/// - 传了 sniffing（一级）：订阅已有 sniffer 段时只定版 enable，
///   其余字段（override-destination/force-dns-mapping/parse-pure-ip/
///   force-domain/skip-*/sniff.HTTP|TLS|QUIC 端口）原样保留；开且段内
///   缺 sniff 协议表时补规范表（enable 无协议表可能等于没开）；无段时
///   在文末注入规范段；关时同样只定版 enable=false，字段保留待再开。
/// - 传了 sniffing（aggressive）：订阅 sniffer 段整段换规范段——降级
///   重试要排除的正是订阅段本身可能畸形，但开/关仍按 settings 定版，
///   不再无条件关掉。
/// - 未传 sniffing（主 App 导入预检）：一级原样不动；aggressive 沿旧
///   口径把 enable=true 改 false。
///
/// 解析不确定（无顶层键、flow 列表跨行无法配平、锚点引用条目等）时
/// 保守原文直通该段，报告计数尽力。无任何改动时原文逐字直通。
enum ConfigSanitizer {

    /// 上游 Concord 支持的代理类型白名单（小写）。一级只用于统计可用数，
    /// 二级才真正删除白名单外的节点。
    static let supportedTypes: Set<String> = [
        "ss", "ssr", "vmess", "vless", "trojan", "hysteria", "hysteria2",
        "tuic", "anytls", "wireguard", "http", "socks5", "snell", "mieru",
        "ssh", "direct", "reject", "dns",
    ]

    private static let conflictKeys: Set<String> = [
        "tun", "listeners", "inbounds", "tunnels",
        "external-controller", "external-controller-tls",
        "external-ui", "external-ui-url", "secret",
        "find-process-mode", "routing-mark", "interface-name",
        "bind-address", "authentication", "skip-auth-prefixes",
        "lan-allowed-ips", "lan-disallowed-ips", "iptables", "experimental",
        // mesh（Tailscale/tsnet 扩展内不可用）与 mitm（宿主未接、
        // 扩展内存限额下不可用）：整段剥离，两级都删。
        "mesh", "mitm",
    ]

    private static let portKeys: Set<String> = [
        "mixed-port", "port", "socks-port", "redir-port", "tproxy-port",
    ]

    static func process(
        _ yaml: String, aggressive: Bool = false, sniffing: Bool? = nil
    ) -> SanitizedConfig {
        var report = ConfigReport()
        report.aggressive = aggressive
        report.originalBytes = yaml.utf8.count
        report.sanitizedBytes = report.originalBytes

        let rawLines = yaml.components(separatedBy: "\n")
        var lines: [String] = []
        lines.reserveCapacity(rawLines.count)
        for line in rawLines {
            if line.hasSuffix("\r") {
                lines.append(String(line.dropLast()))
            } else {
                lines.append(line)
            }
        }

        // 切顶层段：indent 0 的 key: 行开启新段。
        struct Section {
            var key: String
            var value: String
            var start: Int
            var end: Int // 不含
        }
        var sections: [Section] = []
        var preambleEnd = lines.count
        var index = 0
        while index < lines.count {
            if let parsed = topLevelKey(lines[index]) {
                if sections.isEmpty { preambleEnd = index }
                sections.append(Section(key: parsed.key, value: parsed.value,
                                        start: index, end: lines.count))
                if sections.count >= 2 {
                    sections[sections.count - 2].end = index
                }
            }
            index += 1
        }
        if sections.isEmpty {
            // 解析不确定（空文件/纯 flow 文档/非 YAML）：原文直通。
            // sniffing 定版落不下去必须在报告里明说，不能假装已生效。
            if sniffing != nil {
                report.snifferAction = "unparsed-unchanged"
            }
            return SanitizedConfig(yaml: yaml, report: report, usableNames: [])
        }
        for section in sections {
            if !report.topLevelKeys.contains(section.key) {
                report.topLevelKeys.append(section.key)
            }
        }

        // MARK: 第一遍分析：节点（去重/未知类型）、组（激进删组级联）
        //
        // 先分析后输出，因为段序任意：rules 可能在 proxy-groups 之前，
        // 删组后要连带删引用它的规则，输出时必须已知道删了哪些组。

        struct ProxyEntry {
            var sectionIndex: Int
            var lineRange: Range<Int> // 块风格条目行范围；flow 列表时为单行占位
            var flowItemIndex: Int // >=0 表示 flow 列表第几项，块风格为 -1
            var name: String?
            var type: String?
            var remove: Bool = false
        }
        var proxyEntries: [ProxyEntry] = []
        var seenNames: Set<String> = []
        var usableNames: Set<String> = []
        var removedProxyNames: Set<String> = []

        for (sectionIndex, section) in sections.enumerated() {
            guard section.key == "proxies" else { continue }
            let entries = parseListEntries(lines: lines, sectionStart: section.start,
                                           sectionEnd: section.end, sectionValue: section.value)
            for entry in entries {
                var item = ProxyEntry(sectionIndex: sectionIndex,
                                      lineRange: entry.lineRange,
                                      flowItemIndex: entry.flowItemIndex,
                                      name: entry.name, type: entry.type)
                report.proxyCount += 1
                let typeKey = (entry.type ?? "").lowercased()
                let supported = supportedTypes.contains(typeKey)
                if !supported {
                    let bucket = typeKey.isEmpty ? "unknown" : typeKey
                    report.unsupportedTypes[bucket] = (report.unsupportedTypes[bucket] ?? 0) + 1
                }
                if let name = entry.name, !name.isEmpty {
                    if seenNames.contains(name) {
                        report.duplicateProxyCount += 1
                        item.remove = true
                    } else {
                        seenNames.insert(name)
                        if aggressive && !supported {
                            item.remove = true
                            removedProxyNames.insert(name)
                        } else if supported {
                            usableNames.insert(name)
                            report.usableProxyCount += 1
                        }
                    }
                } else if aggressive && !supported {
                    item.remove = true
                }
                proxyEntries.append(item)
            }
        }

        // 组分析（仅激进需要删组级联；一级只计数）。
        struct GroupInfo {
            var sectionIndex: Int
            var lineRange: Range<Int>
            var flowItemIndex: Int
            var name: String?
            var members: [String] = []
            var hasUse: Bool = false
            var hasProxiesKey: Bool = false
            var drop: Bool = false
        }
        var groups: [GroupInfo] = []
        for (sectionIndex, section) in sections.enumerated() {
            guard section.key == "proxy-groups" else { continue }
            let entries = parseListEntries(lines: lines, sectionStart: section.start,
                                           sectionEnd: section.end, sectionValue: section.value)
            for entry in entries {
                report.groupCount += 1
                var info = GroupInfo(sectionIndex: sectionIndex,
                                     lineRange: entry.lineRange,
                                     flowItemIndex: entry.flowItemIndex,
                                     name: entry.name)
                if entry.flowItemIndex >= 0 {
                    let text = entry.flowText
                    info.hasUse = flowFieldPresent(text, field: "use")
                        || flowFieldPresent(text, field: "include-all-providers")
                    if flowFieldPresent(text, field: "include-all-proxies") {
                        // 成员来自 proxies 本身，激进模式下仍有成员，不算空组。
                        info.hasProxiesKey = true
                    }
                    if let proxiesText = flowFieldRaw(text, field: "proxies") {
                        info.hasProxiesKey = true
                        info.members = flowScalarList(proxiesText)
                    }
                } else {
                    let detail = groupBlockDetail(lines: lines, range: entry.lineRange)
                    info.members = detail.members
                    info.hasUse = detail.hasUse
                    info.hasProxiesKey = detail.hasProxiesKey
                }
                groups.append(info)
            }
        }
        var droppedGroupNames: Set<String> = []
        if aggressive {
            // 级联：组员全被删（未知节点/已删组）或只靠 use 撑着的组整组删，
            // 删组又可能让引用它的组变空，迭代到稳定。
            var changed = true
            while changed {
                changed = false
                for i in groups.indices where !groups[i].drop {
                    let remaining = groups[i].members.filter { member in
                        return !removedProxyNames.contains(member)
                            && !droppedGroupNames.contains(member)
                    }
                    let emptyAfter = remaining.isEmpty
                        && (groups[i].hasUse || !groups[i].members.isEmpty
                            || !groups[i].hasProxiesKey)
                    if emptyAfter {
                        groups[i].drop = true
                        changed = true
                        if let name = groups[i].name, !name.isEmpty {
                            droppedGroupNames.insert(name)
                            if !report.droppedGroups.contains(name) {
                                report.droppedGroups.append(name)
                            }
                        }
                    }
                }
            }
        }

        // MARK: 第二遍输出
        var changedAny = false
        var snifferSectionCount = 0
        var snifferActions: [String] = []
        var output: [String] = []
        output.append(contentsOf: lines[0..<preambleEnd])

        for (sectionIndex, section) in sections.enumerated() {
            let key = section.key
            let sectionLines = Array(lines[section.start..<section.end])

            if conflictKeys.contains(key)
                || (aggressive && (key == "proxy-providers" || key == "rule-providers")) {
                if key == "proxy-providers" {
                    report.providerCount += countMapEntries(sectionLines)
                }
                if key == "rule-providers" {
                    report.ruleProviderCount += countMapEntries(sectionLines)
                }
                if !report.removedTopLevelKeys.contains(key) {
                    report.removedTopLevelKeys.append(key)
                }
                changedAny = true
                continue
            }

            switch key {
            case "proxies":
                let entries = proxyEntries.filter { $0.sectionIndex == sectionIndex }
                let emitted = emitListSection(
                    lines: lines, sectionStart: section.start, sectionEnd: section.end,
                    sectionValue: section.value, key: key,
                    removeLineRanges: entries.filter { $0.flowItemIndex < 0 && $0.remove }
                        .map { $0.lineRange },
                    removeFlowItems: Set(entries.filter { $0.flowItemIndex >= 0 && $0.remove }
                        .map { $0.flowItemIndex }),
                    transformFlowItem: nil,
                    transformBlockLines: nil
                )
                if emitted.changed { changedAny = true }
                output.append(contentsOf: emitted.lines)

            case "proxy-groups":
                let sectionGroups = groups.filter { $0.sectionIndex == sectionIndex }
                var transformBlock: ((Range<Int>, [String]) -> [String])? = nil
                var transformFlow: ((Int, String) -> String)? = nil
                if aggressive {
                    let dead = removedProxyNames.union(droppedGroupNames)
                    transformBlock = { range, blockLines in
                        return pruneGroupBlock(lines: blockLines, deadMembers: dead)
                    }
                    transformFlow = { _, item in
                        var text = removeFlowField(item, field: "use")
                        text = removeFlowField(text, field: "include-all-providers")
                        if let proxiesText = flowFieldRaw(text, field: "proxies") {
                            let kept = flowScalarList(proxiesText).filter { !dead.contains($0) }
                            text = replaceFlowField(text, field: "proxies",
                                                    rawValue: "[" + kept.map { yamlScalar($0) }
                                                        .joined(separator: ", ") + "]")
                        }
                        return text
                    }
                }
                let emitted = emitListSection(
                    lines: lines, sectionStart: section.start, sectionEnd: section.end,
                    sectionValue: section.value, key: key,
                    removeLineRanges: sectionGroups.filter { $0.flowItemIndex < 0 && $0.drop }
                        .map { $0.lineRange },
                    removeFlowItems: Set(sectionGroups.filter { $0.flowItemIndex >= 0 && $0.drop }
                        .map { $0.flowItemIndex }),
                    transformFlowItem: transformFlow,
                    transformBlockLines: transformBlock
                )
                if emitted.changed { changedAny = true }
                output.append(contentsOf: emitted.lines)

            case "rules":
                let emitted = emitRules(
                    lines: lines, sectionStart: section.start, sectionEnd: section.end,
                    sectionValue: section.value, aggressive: aggressive,
                    deadTargets: removedProxyNames.union(droppedGroupNames),
                    report: &report
                )
                if emitted.changed { changedAny = true }
                output.append(contentsOf: emitted.lines)

            case "proxy-providers", "rule-providers":
                let count = countMapEntries(sectionLines)
                if key == "proxy-providers" {
                    report.providerCount += count
                } else {
                    report.ruleProviderCount += count
                }
                let emitted = rewriteProviderPaths(sectionLines: sectionLines, report: &report)
                if emitted.changed { changedAny = true }
                output.append(contentsOf: emitted.lines)

            case "dns":
                let dnsValue = section.value.trimmingCharacters(in: .whitespaces)
                if dnsValue.hasPrefix("{"), flowFieldPresent(dnsValue, field: "listen") {
                    output.append("dns: " + removeFlowField(dnsValue, field: "listen"))
                    output.append(contentsOf: sectionLines.dropFirst())
                    changedAny = true
                    continue
                }
                var kept: [String] = []
                for line in sectionLines {
                    if let parsed = indentedKey(line), parsed.key == "listen" {
                        changedAny = true
                        continue
                    }
                    kept.append(line)
                }
                output.append(contentsOf: kept)

            case "sniffer":
                // 重复 sniffer 段逐段定版：核心取首段还是末段不确定，
                // 每段 enable 都定版则任一口径结果一致。
                snifferSectionCount += 1
                let emitted = emitSnifferSection(
                    sectionLines: sectionLines, sectionValue: section.value,
                    aggressive: aggressive, sniffing: sniffing)
                if emitted.changed { changedAny = true }
                if let action = emitted.action, !snifferActions.contains(action) {
                    snifferActions.append(action)
                }
                output.append(contentsOf: emitted.lines)

            default:
                if portKeys.contains(key) {
                    if let port = intScalar(section.value), port != 0 {
                        output.append(key + ": 0")
                        output.append(contentsOf: sectionLines.dropFirst())
                        changedAny = true
                    } else {
                        output.append(contentsOf: sectionLines)
                    }
                } else if key == "allow-lan" || key == "geo-auto-update" {
                    if boolScalar(section.value) == true {
                        output.append(key + ": false")
                        output.append(contentsOf: sectionLines.dropFirst())
                        changedAny = true
                    } else {
                        output.append(contentsOf: sectionLines)
                    }
                } else {
                    output.append(contentsOf: sectionLines)
                }
            }
        }

        // sniffer 定版收尾：无段注入规范段（开/关都写明，不靠核心默认
        // 猜——订阅无段时核心默认关，用户开嗅探必须有段才生效，用户关
        // 嗅探写明 enable:false 也防核心默认口径变化）。
        if let sniffing {
            report.snifferEnable = sniffing
            if snifferSectionCount == 0 {
                let canonical = canonicalSnifferLines(enable: sniffing)
                // 文档以 "..." 结尾时插到它之前，否则新段落在文档外。
                if let lastIndex = output.lastIndex(where: {
                    !$0.trimmingCharacters(in: .whitespaces).isEmpty
                }), output[lastIndex].trimmingCharacters(in: .whitespaces) == "..." {
                    output.insert(contentsOf: canonical, at: lastIndex)
                } else {
                    output.append(contentsOf: canonical)
                }
                changedAny = true
                snifferActions.append("injected")
            }
            if !snifferActions.isEmpty {
                report.snifferAction = snifferActions.joined(separator: ",")
            }
        } else if aggressive {
            // 未传 sniffing 的 aggressive 沿旧口径强制关（见 emitSnifferSection）。
            report.snifferEnable = false
            report.snifferAction = snifferSectionCount == 0
                ? "absent-default-off" : snifferActions.joined(separator: ",")
        }

        if !changedAny {
            // 无其它改动也要解双引号 \U/\u 转义（见 decodeDoubleQuotedEscapes），
            // 否则节点名 emoji 在核心/界面显示成 U0001F500 字面量。
            let decoded = decodeDoubleQuotedEscapes(yaml)
            report.sanitizedBytes = decoded.utf8.count
            return SanitizedConfig(yaml: decoded, report: report, usableNames: usableNames)
        }
        var result = output.joined(separator: "\n")
        if yaml.hasSuffix("\n") && !result.hasSuffix("\n") {
            result += "\n"
        }
        result = decodeDoubleQuotedEscapes(result)
        report.sanitizedBytes = result.utf8.count
        return SanitizedConfig(yaml: result, report: report, usableNames: usableNames)
    }

    // MARK: sniffer 段定版

    /// 规范 sniffer 段。字段与默认值对齐上游 Sniffer 模型
    /// （app/lib/models/clash_config.dart：override-destination /
    /// force-dns-mapping / parse-pure-ip 默认 true）；协议端口用
    /// mihomo/Concord 通行默认（HTTP 80、8080-8880，TLS/QUIC 443、8443），
    /// 端口写字符串（上游 SnifferConfig.ports 是 [String]）。
    /// 关时只写 enable:false，不带协议表，免得核心仍预解析首包。
    private static func canonicalSnifferLines(enable: Bool) -> [String] {
        if !enable {
            return ["sniffer:", "  enable: false"]
        }
        return [
            "sniffer:",
            "  enable: true",
            "  override-destination: true",
            "  force-dns-mapping: true",
            "  parse-pure-ip: true",
            "  sniff:",
            "    HTTP:",
            "      ports: [\"80\", \"8080-8880\"]",
            "    TLS:",
            "      ports: [\"443\", \"8443\"]",
            "    QUIC:",
            "      ports: [\"443\", \"8443\"]",
        ]
    }

    private static let canonicalSniffFlowMap =
        "{HTTP: {ports: [\"80\", \"8080-8880\"]}, "
        + "TLS: {ports: [\"443\", \"8443\"]}, "
        + "QUIC: {ports: [\"443\", \"8443\"]}}"

    /// 单个 sniffer 段定版。sniffing 非 nil 时 enable 必等于它；
    /// sniffing 为 nil 只在 aggressive 时被调用到强制关逻辑，
    /// 一级原样返回。订阅字段保留口径见 process 的 sniffer 说明。
    private static func emitSnifferSection(
        sectionLines: [String], sectionValue: String,
        aggressive: Bool, sniffing: Bool?
    ) -> (lines: [String], changed: Bool, action: String?) {
        guard let sniffing else {
            if !aggressive {
                return (sectionLines, false, nil)
            }
            // 旧口径：仅把 enable=true 改 false，其余不动。
            let forced = emitSnifferSection(
                sectionLines: sectionLines, sectionValue: sectionValue,
                aggressive: false, sniffing: false)
            // 段里本来就关/无 enable 时 forced 会补 enable:false，
            // 那是无害的明示，仍算 aggressive 关。
            return (forced.lines, forced.changed, "aggressive-off")
        }
        if aggressive {
            // 降级重试：订阅段可能正是 apply 被拒的原因，整段换规范段，
            // 但开/关按 settings 定版，不无条件关。
            let canonical = canonicalSnifferLines(enable: sniffing)
            // 段尾空行保留，免得与下一段粘连观感变差（YAML 无碍）。
            var trailingBlanks: [String] = []
            for line in sectionLines.reversed() {
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    trailingBlanks.append(line)
                } else {
                    break
                }
            }
            let lines = canonical + trailingBlanks
            return (lines, lines != sectionLines, "aggressive-canonical")
        }

        var value = sectionValue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") { value = "" }

        // flow 风格：sniffer: {enable: …, sniff: {…}}（可跨行，段内配平）
        if value.hasPrefix("{") {
            var joined = value
            var cursor = 1
            while !flowBalanced(joined) && cursor < sectionLines.count {
                joined += "\n" + sectionLines[cursor]
                cursor += 1
            }
            guard flowBalanced(joined) else {
                // flow 不配平：整段换规范段，定版优先于保留畸形段。
                return (canonicalSnifferLines(enable: sniffing), true,
                        "replaced-uneditable")
            }
            var text = joined
            var action = "subscription-preserved"
            if flowFieldPresent(text, field: "enable") {
                text = replaceFlowField(
                    text, field: "enable",
                    rawValue: sniffing ? "true" : "false")
            } else {
                text = insertFlowField(
                    text, field: "enable",
                    rawValue: sniffing ? "true" : "false")
            }
            if sniffing && !flowFieldPresent(text, field: "sniff") {
                text = insertFlowField(
                    text, field: "sniff", rawValue: canonicalSniffFlowMap)
                action = "subscription+sniff-map"
            }
            var lines = ["sniffer: " + text]
            if cursor < sectionLines.count {
                lines.append(contentsOf: sectionLines[cursor...])
            }
            return (lines, lines != sectionLines, action)
        }

        // 别名/标量/null 等不可编辑形态：整段换规范段（定版优先；
        // 别名指向的锚点段本身在别处，不受影响）。
        let isAnchor = value.hasPrefix("&")
        if !value.isEmpty && !isAnchor {
            return (canonicalSnifferLines(enable: sniffing), true,
                    "replaced-uneditable")
        }

        // 块风格：子键层级 = 段内缩进键的最小缩进。嵌套 sniff.TLS
        // 的 override-destination 等更深层键不误认成段级 enable。
        var childIndent: Int? = nil
        for line in sectionLines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = indentWidth(line)
            if indent > 0 && indentedKey(line) != nil {
                if childIndent == nil || indent < (childIndent ?? Int.max) {
                    childIndent = indent
                }
            }
        }
        guard let level = childIndent else {
            // 空段（sniffer: 后无子键）：整段换规范段。
            return (canonicalSnifferLines(enable: sniffing), true,
                    "replaced-uneditable")
        }
        var lines: [String] = []
        var changed = false
        var sawEnable = false
        var sawSniff = false
        for (offset, line) in sectionLines.enumerated() {
            if offset > 0, indentWidth(line) == level,
               let parsed = indentedKey(line) {
                if parsed.key == "sniff" { sawSniff = true }
                if parsed.key == "enable" {
                    sawEnable = true
                    if boolScalar(parsed.value) != sniffing {
                        lines.append(
                            String(repeating: " ", count: level)
                            + "enable: " + (sniffing ? "true" : "false"))
                        changed = true
                        continue
                    }
                }
            }
            lines.append(line)
        }
        var action = "subscription-preserved"
        if !sawEnable {
            lines.insert(
                String(repeating: " ", count: level)
                    + "enable: " + (sniffing ? "true" : "false"),
                at: 1)
            changed = true
        }
        if sniffing && !sawSniff {
            // 补规范协议表，插在段尾空行之前。
            var insertAt = lines.count
            while insertAt > 1
                && lines[insertAt - 1]
                    .trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt -= 1
            }
            let pad = String(repeating: " ", count: level)
            let sniffLines = [
                pad + "sniff:",
                pad + "  HTTP:",
                pad + "    ports: [\"80\", \"8080-8880\"]",
                pad + "  TLS:",
                pad + "    ports: [\"443\", \"8443\"]",
                pad + "  QUIC:",
                pad + "    ports: [\"443\", \"8443\"]",
            ]
            lines.insert(contentsOf: sniffLines, at: insertAt)
            changed = true
            action = "subscription+sniff-map"
        }
        return (lines, changed, action)
    }

    // MARK: 列表段解析（proxies / proxy-groups 共用）

    private struct ListEntry {
        var lineRange: Range<Int>
        var flowItemIndex: Int
        var flowText: String
        var name: String?
        var type: String?
    }

    /// 解析块风格条目（- name: …）与 flow 列表（key: [{…}, {…}] / - {…}）。
    /// 锚点引用条目（- *anchor）解析不出 name/type，按未知类型计数但不删
    /// （一级）；激进时 type 未知会被删，属预期降级。
    private static func parseListEntries(
        lines: [String], sectionStart: Int, sectionEnd: Int, sectionValue: String
    ) -> [ListEntry] {
        // flow 列表：key: [ … ]（可跨行，段内配平）
        let value = sectionValue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("[") {
            var joined = value
            var cursor = sectionStart + 1
            while !flowBalanced(joined) && cursor < sectionEnd {
                joined += "\n" + lines[cursor]
                cursor += 1
            }
            if flowBalanced(joined), let inner = flowListInner(joined) {
                let items = splitFlowItems(inner)
                var entries: [ListEntry] = []
                for (offset, item) in items.enumerated() {
                    let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { continue }
                    entries.append(ListEntry(
                        lineRange: sectionStart..<(sectionStart + 1),
                        flowItemIndex: offset,
                        flowText: text,
                        name: flowField(text, field: "name"),
                        type: flowField(text, field: "type")
                    ))
                }
                return entries
            }
            return []
        }
        if !value.isEmpty && !value.hasPrefix("&") {
            // proxies: *alias 等不确定形态：不解析、不动。
            // &anchor 后跟块条目仍可正常解析。
            return []
        }

        // 块风格：以最小 dash 缩进为条目层级。
        var dashIndent: Int? = nil
        var starts: [Int] = []
        var i = sectionStart + 1
        while i < sectionEnd {
            if let dash = dashLine(lines[i]) {
                if dashIndent == nil { dashIndent = dash.indent }
                if dash.indent == dashIndent { starts.append(i) }
            }
            i += 1
        }
        var entries: [ListEntry] = []
        for (offset, start) in starts.enumerated() {
            let end = offset + 1 < starts.count ? starts[offset + 1] : sectionEnd
            let range = start..<end
            let fields = blockEntryFields(lines: lines, range: range)
            entries.append(ListEntry(lineRange: range, flowItemIndex: -1, flowText: "",
                                     name: fields.name, type: fields.type))
        }
        return entries
    }

    /// 块条目的 name/type：条目键层级（dash 后内容列）上的键才算，
    /// 嵌套段（ws-opts.headers 等）里的同名键不误认。
    private static func blockEntryFields(
        lines: [String], range: Range<Int>
    ) -> (name: String?, type: String?) {
        guard let first = dashLine(lines[range.lowerBound]) else {
            return (nil, nil)
        }
        let content = first.content
        if content.hasPrefix("{") {
            let joined = lines[range].joined(separator: "\n")
            return (flowField(joined, field: "name"), flowField(joined, field: "type"))
        }
        var name: String? = nil
        var type: String? = nil
        var keyIndent: Int? = nil
        if !content.isEmpty {
            keyIndent = first.contentColumn
            if let parsed = keyValue(content) {
                if parsed.key == "name" { name = unquote(parsed.value) }
                if parsed.key == "type" { type = unquote(parsed.value) }
            }
        }
        var i = range.lowerBound + 1
        while i < range.upperBound {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                let indent = indentWidth(line)
                if keyIndent == nil { keyIndent = indent }
                if indent == keyIndent, let parsed = indentedKey(line) {
                    if parsed.key == "name" && name == nil { name = unquote(parsed.value) }
                    if parsed.key == "type" && type == nil { type = unquote(parsed.value) }
                }
            }
            i += 1
        }
        return (name, type)
    }

    /// 块风格组的成员/use 探测。
    private static func groupBlockDetail(
        lines: [String], range: Range<Int>
    ) -> (members: [String], hasUse: Bool, hasProxiesKey: Bool) {
        var members: [String] = []
        var hasUse = false
        var hasProxiesKey = false
        guard let first = dashLine(lines[range.lowerBound]) else {
            return (members, hasUse, hasProxiesKey)
        }
        var keyIndent: Int? = first.content.isEmpty ? nil : first.contentColumn
        var inProxiesList = false
        var proxiesDashIndent: Int? = nil

        func handleKey(_ key: String, _ value: String) {
            if key == "use" || key == "include-all-providers" {
                hasUse = true
                inProxiesList = false
            } else if key == "include-all-proxies" {
                hasProxiesKey = true
                inProxiesList = false
            } else if key == "proxies" {
                hasProxiesKey = true
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("[") {
                    members.append(contentsOf: flowScalarList(trimmed))
                    inProxiesList = false
                } else {
                    inProxiesList = true
                    proxiesDashIndent = nil
                }
            } else {
                inProxiesList = false
            }
        }

        if !first.content.isEmpty, let parsed = keyValue(first.content) {
            handleKey(parsed.key, parsed.value)
        }
        var i = range.lowerBound + 1
        while i < range.upperBound {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                let indent = indentWidth(line)
                if keyIndent == nil { keyIndent = indent }
                if indent == keyIndent, let parsed = indentedKey(line) {
                    handleKey(parsed.key, parsed.value)
                } else if inProxiesList, let dash = dashLine(line) {
                    if proxiesDashIndent == nil { proxiesDashIndent = dash.indent }
                    if dash.indent == proxiesDashIndent {
                        let member = unquote(dash.content)
                        if let member = member, !member.isEmpty {
                            members.append(member)
                        }
                    }
                }
            }
            i += 1
        }
        return (members, hasUse, hasProxiesKey)
    }

    /// 激进模式下修剪块风格组：删 use/include-all-providers 键及其子列表、
    /// 删已失效组员行。返回新行数组（与输入等长或更短）。
    private static func pruneGroupBlock(lines: [String], deadMembers: Set<String>) -> [String] {
        guard let first = lines.first, let dash = dashLine(first) else {
            return lines
        }
        var keyIndent: Int? = dash.content.isEmpty ? nil : dash.contentColumn
        var output: [String] = []
        var skippingUseChildren = false
        var inProxiesList = false
        var proxiesDashIndent: Int? = nil

        for (offset, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if offset == 0 {
                // 首行可能是 "- use: [...]" / "- proxies: [a, b]" / "- name: X"
                if let parsed = keyValue(dash.content) {
                    if parsed.key == "use" || parsed.key == "include-all-providers" {
                        // 键在首行：整行只剩 dash，后续子列表一并跳过。
                        output.append(String(repeating: " ", count: dash.indent) + "-")
                        skippingUseChildren = true
                        continue
                    }
                    if parsed.key == "proxies" {
                        let value = parsed.value.trimmingCharacters(in: .whitespaces)
                        if value.hasPrefix("[") {
                            let kept = flowScalarList(value).filter { !deadMembers.contains($0) }
                            output.append(String(repeating: " ", count: dash.indent)
                                + "- proxies: [" + kept.map { yamlScalar($0) }
                                    .joined(separator: ", ") + "]")
                            continue
                        }
                        inProxiesList = true
                    }
                }
                output.append(line)
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                if !skippingUseChildren { output.append(line) }
                continue
            }
            let indent = indentWidth(line)
            if keyIndent == nil { keyIndent = indent }
            if indent == keyIndent, let parsed = indentedKey(line) {
                skippingUseChildren = false
                inProxiesList = false
                if parsed.key == "use" || parsed.key == "include-all-providers" {
                    skippingUseChildren = true
                    continue
                }
                if parsed.key == "proxies" {
                    let value = parsed.value.trimmingCharacters(in: .whitespaces)
                    if value.hasPrefix("[") {
                        let kept = flowScalarList(value).filter { !deadMembers.contains($0) }
                        output.append(String(repeating: " ", count: indent)
                            + "proxies: [" + kept.map { yamlScalar($0) }
                                .joined(separator: ", ") + "]")
                        continue
                    }
                    inProxiesList = true
                    proxiesDashIndent = nil
                }
                output.append(line)
                continue
            }
            if skippingUseChildren {
                // use 的子列表/子键缩进大于键层级，整段跳过。
                if let keyIndent = keyIndent, indent > keyIndent {
                    continue
                }
                skippingUseChildren = false
            }
            if inProxiesList, let memberDash = dashLine(line) {
                if proxiesDashIndent == nil { proxiesDashIndent = memberDash.indent }
                if memberDash.indent == proxiesDashIndent,
                   let member = unquote(memberDash.content),
                   deadMembers.contains(member) {
                    continue
                }
            }
            output.append(line)
        }
        return output
    }

    // MARK: 列表段输出

    private static func emitListSection(
        lines: [String], sectionStart: Int, sectionEnd: Int, sectionValue: String,
        key: String,
        removeLineRanges: [Range<Int>],
        removeFlowItems: Set<Int>,
        transformFlowItem: ((Int, String) -> String)?,
        transformBlockLines: ((Range<Int>, [String]) -> [String])?
    ) -> (lines: [String], changed: Bool) {
        let sectionLines = Array(lines[sectionStart..<sectionEnd])
        let value = sectionValue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("[") {
            // flow 列表：有删/改才重建单行，否则原样。
            var joined = value
            var cursor = sectionStart + 1
            while !flowBalanced(joined) && cursor < sectionEnd {
                joined += "\n" + lines[cursor]
                cursor += 1
            }
            guard flowBalanced(joined), let inner = flowListInner(joined) else {
                return (sectionLines, false)
            }
            let items = splitFlowItems(inner)
            var kept: [String] = []
            var changed = false
            for (offset, item) in items.enumerated() {
                let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                if removeFlowItems.contains(offset) {
                    changed = true
                    continue
                }
                var newText = text
                if let transformFlowItem = transformFlowItem {
                    newText = transformFlowItem(offset, text)
                    if newText != text { changed = true }
                }
                kept.append(newText)
            }
            if !changed { return (sectionLines, false) }
            // 段内 flow 列表之后若还有内容（注释等）一并保留在重建行之后。
            var rebuilt = [key + ": [" + kept.joined(separator: ", ") + "]"]
            if cursor < sectionEnd {
                rebuilt.append(contentsOf: lines[cursor..<sectionEnd])
            }
            return (rebuilt, true)
        }

        // 块风格：按条目范围删/改，段内其余行原样。
        let removeSet = Set(removeLineRanges.flatMap { Array($0) })
        var output: [String] = []
        var changed = false
        var i = sectionStart
        while i < sectionEnd {
            if removeSet.contains(i) {
                changed = true
                i += 1
                continue
            }
            if let transformBlockLines = transformBlockLines,
               let range = entryRangeContaining(i, lines: lines,
                                               sectionStart: sectionStart,
                                               sectionEnd: sectionEnd),
               range.lowerBound == i {
                let block = Array(lines[range])
                let newBlock = transformBlockLines(range, block)
                if newBlock != block { changed = true }
                output.append(contentsOf: newBlock)
                i = range.upperBound
                continue
            }
            output.append(lines[i])
            i += 1
        }
        return (output, changed)
    }

    /// 块列表中包含某行的条目范围（transform 逐条目应用用）。
    private static func entryRangeContaining(
        _ lineIndex: Int, lines: [String], sectionStart: Int, sectionEnd: Int
    ) -> Range<Int>? {
        var dashIndent: Int? = nil
        var starts: [Int] = []
        var i = sectionStart + 1
        while i < sectionEnd {
            if let dash = dashLine(lines[i]) {
                if dashIndent == nil { dashIndent = dash.indent }
                if dash.indent == dashIndent { starts.append(i) }
            }
            i += 1
        }
        for (offset, start) in starts.enumerated() {
            let end = offset + 1 < starts.count ? starts[offset + 1] : sectionEnd
            if lineIndex >= start && lineIndex < end {
                return start..<end
            }
        }
        return nil
    }

    // MARK: rules 段

    private static func emitRules(
        lines: [String], sectionStart: Int, sectionEnd: Int, sectionValue: String,
        aggressive: Bool, deadTargets: Set<String>, report: inout ConfigReport
    ) -> (lines: [String], changed: Bool) {
        // 0 保留 / 1 删除 / 2 改写为 MATCH,DIRECT（兜底规则不删，保直连兜底）
        func ruleAction(_ ruleText: String) -> Int {
            let fields = ruleText.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = fields.first else { return 0 }
            let type = first.uppercased()
            if type == "PROCESS-NAME" || type == "PROCESS-PATH" || type == "UID" {
                return 1
            }
            if aggressive && type == "RULE-SET" {
                return 1
            }
            if aggressive && !deadTargets.isEmpty && fields.count >= 2 {
                // 目标在第 3 段起（MATCH 在第 2 段）；命中已删组/节点则删规则，
                // 否则核心会因目标不存在整份拒绝。MATCH 例外改写 DIRECT。
                let targetFields = type == "MATCH" ? Array(fields.dropFirst())
                    : Array(fields.dropFirst(2))
                for field in targetFields where deadTargets.contains(field) {
                    return type == "MATCH" ? 2 : 1
                }
            }
            return 0
        }

        let sectionLines = Array(lines[sectionStart..<sectionEnd])
        let value = sectionValue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("[") {
            var joined = value
            var cursor = sectionStart + 1
            while !flowBalanced(joined) && cursor < sectionEnd {
                joined += "\n" + lines[cursor]
                cursor += 1
            }
            guard flowBalanced(joined), let inner = flowListInner(joined) else {
                return (sectionLines, false)
            }
            var kept: [String] = []
            var changed = false
            for item in splitFlowItems(inner) {
                let text = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                report.ruleCount += 1
                let ruleText = unquote(text) ?? text
                let action = ruleAction(ruleText)
                if action == 1 {
                    report.droppedRules += 1
                    changed = true
                } else if action == 2 {
                    report.rewrittenRules += 1
                    changed = true
                    kept.append("'MATCH,DIRECT'")
                } else {
                    kept.append(text)
                }
            }
            if !changed { return (sectionLines, false) }
            var rebuilt = ["rules: [" + kept.joined(separator: ", ") + "]"]
            if cursor < sectionEnd {
                rebuilt.append(contentsOf: lines[cursor..<sectionEnd])
            }
            return (rebuilt, true)
        }

        var output: [String] = []
        var changed = false
        var dashIndent: Int? = nil
        var i = sectionStart
        while i < sectionEnd {
            let line = lines[i]
            if i > sectionStart, let dash = dashLine(line) {
                if dashIndent == nil { dashIndent = dash.indent }
                if dash.indent == dashIndent {
                    report.ruleCount += 1
                    let ruleText = unquote(dash.content) ?? dash.content
                    let action = ruleAction(ruleText)
                    if action == 1 {
                        report.droppedRules += 1
                        changed = true
                        i += 1
                        continue
                    }
                    if action == 2 {
                        report.rewrittenRules += 1
                        changed = true
                        output.append(String(repeating: " ", count: dash.indent)
                            + "- MATCH,DIRECT")
                        i += 1
                        continue
                    }
                }
            }
            output.append(line)
            i += 1
        }
        return (output, changed)
    }

    // MARK: providers 段

    /// map 风格条目数：段内最小正缩进层级上的键个数。
    private static func countMapEntries(_ sectionLines: [String]) -> Int {
        var minIndent: Int? = nil
        for line in sectionLines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = indentWidth(line)
            if indent > 0 && indentedKey(line) != nil {
                if minIndent == nil || indent < (minIndent ?? Int.max) {
                    minIndent = indent
                }
            }
        }
        guard let level = minIndent else { return 0 }
        var count = 0
        for line in sectionLines.dropFirst() {
            if indentWidth(line) == level && indentedKey(line) != nil {
                count += 1
            }
        }
        return count
    }

    /// provider path 绝对路径或含 .. 穿越时改写为 ./providers/<名>.yaml
    /// （相对核心 home，扩展沙盒内可写；原绝对路径在 iOS 上必然不可写）。
    private static func rewriteProviderPaths(
        sectionLines: [String], report: inout ConfigReport
    ) -> (lines: [String], changed: Bool) {
        var minIndent: Int? = nil
        for line in sectionLines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = indentWidth(line)
            if indent > 0 && indentedKey(line) != nil {
                if minIndent == nil || indent < (minIndent ?? Int.max) {
                    minIndent = indent
                }
            }
        }
        guard let level = minIndent else { return (sectionLines, false) }

        var output: [String] = []
        var changed = false
        var currentName = "provider"
        var entryIndex = 0
        for (offset, line) in sectionLines.enumerated() {
            if offset == 0 {
                output.append(line)
                continue
            }
            let indent = indentWidth(line)
            if indent == level, let parsed = indentedKey(line) {
                entryIndex += 1
                currentName = parsed.key
                // flow 风格条目：name: {type: http, path: /abs, …}
                let value = parsed.value.trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("{"), let path = flowField(value, field: "path"),
                   needsPathRewrite(path) {
                    let newPath = "./providers/" + safeFileName(currentName, index: entryIndex) + ".yaml"
                    let newValue = replaceFlowField(value, field: "path",
                                                    rawValue: yamlScalar(newPath))
                    output.append(String(repeating: " ", count: indent)
                        + parsed.key + ": " + newValue)
                    report.rewrittenRules += 1
                    changed = true
                    continue
                }
                output.append(line)
                continue
            }
            if indent > level, let parsed = indentedKey(line), parsed.key == "path",
               let path = unquote(parsed.value), needsPathRewrite(path) {
                let newPath = "./providers/" + safeFileName(currentName, index: entryIndex) + ".yaml"
                output.append(String(repeating: " ", count: indent)
                    + "path: " + yamlScalar(newPath))
                report.rewrittenRules += 1
                changed = true
                continue
            }
            output.append(line)
        }
        return (output, changed)
    }

    private static func needsPathRewrite(_ path: String) -> Bool {
        if path.hasPrefix("/") || path.hasPrefix("~/") || path.hasPrefix("~") {
            return true
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for part in parts where part == ".." {
            return true
        }
        return false
    }

    private static func safeFileName(_ name: String, index: Int) -> String {
        var result = ""
        for character in name {
            if character.isLetter || character.isNumber
                || character == "-" || character == "_" || character == "." {
                result.append(character)
            } else {
                result.append("-")
            }
        }
        while result.hasPrefix(".") || result.hasPrefix("-") {
            result = String(result.dropFirst())
        }
        if result.isEmpty || result == ".." {
            return "provider-\(index)"
        }
        return result
    }

    // MARK: 行级小工具

    private static func indentWidth(_ line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    /// indent 0 的 key: 行。键字符集收紧，避免把正文/URL 误认成顶层段。
    private static func topLevelKey(_ line: String) -> (key: String, value: String)? {
        guard !line.isEmpty, indentWidth(line) == 0 else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") || trimmed.hasPrefix("-")
            || trimmed == "---" || trimmed == "..." {
            return nil
        }
        return keyValue(line)
    }

    private static func indentedKey(_ line: String) -> (key: String, value: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") || trimmed.hasPrefix("- ") || trimmed == "-" {
            return nil
        }
        return keyValue(trimmed)
    }

    /// 解析 "key: value"（key 可带引号；冒号后须为空格或行尾，
    /// 避免把 a:b 这种标量误认成键值）。
    private static func keyValue(_ text: String) -> (key: String, value: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        var key = ""
        var rest = ""
        if trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") {
            let quote = trimmed.first ?? "\""
            var escaped = false
            var found: String.Index? = nil
            var cursor = trimmed.index(after: trimmed.startIndex)
            while cursor < trimmed.endIndex {
                let character = trimmed[cursor]
                if escaped {
                    escaped = false
                } else if character == "\\" && quote == "\"" {
                    escaped = true
                } else if character == quote {
                    found = cursor
                    break
                }
                cursor = trimmed.index(after: cursor)
            }
            guard let endQuote = found else { return nil }
            key = String(trimmed[trimmed.index(after: trimmed.startIndex)..<endQuote])
            rest = String(trimmed[trimmed.index(after: endQuote)...])
                .trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix(":") else { return nil }
            rest = String(rest.dropFirst())
        } else {
            guard let colon = trimmed.firstIndex(of: ":") else { return nil }
            key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            if key.isEmpty { return nil }
            for character in key {
                let ok = character.isLetter || character.isNumber
                    || character == "-" || character == "_" || character == "."
                if !ok { return nil }
            }
            rest = String(trimmed[trimmed.index(after: colon)...])
        }
        if !rest.isEmpty && !rest.hasPrefix(" ") && !rest.hasPrefix("\t") {
            return nil
        }
        return (key, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func dashLine(
        _ line: String
    ) -> (indent: Int, content: String, contentColumn: Int)? {
        let indent = indentWidth(line)
        let rest = String(line.dropFirst(indent))
        if rest == "-" {
            return (indent, "", indent + 2)
        }
        guard rest.hasPrefix("- ") || rest.hasPrefix("-\t") else { return nil }
        var column = indent + 1
        var content = String(rest.dropFirst())
        while content.hasPrefix(" ") || content.hasPrefix("\t") {
            content = String(content.dropFirst())
            column += 1
        }
        return (indent, content, column)
    }

    /// YAML 标量去引号/去行尾注释。空值返回 nil。
    private static func unquote(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        if text.hasPrefix("\"") && text.count >= 2 {
            // 双引号：取到配对引号，处理 YAML 转义，含 \UXXXXXXXX /
            // \uXXXX（节点名 emoji 常见写法，旧版只吃掉反斜杠留下
            // U0001F500 字面量，组员名与核心真名对不上）。
            let chars = Array(text)
            var result = ""
            var index = 1
            while index < chars.count {
                let character = chars[index]
                if character == "\"" {
                    return result
                }
                if character == "\\", index + 1 < chars.count {
                    let escaped = chars[index + 1]
                    if escaped == "U" || escaped == "u" {
                        let digits = escaped == "U" ? 8 : 4
                        if let decoded = decodeUnicodeEscape(
                            chars, at: index, digits: digits) {
                            result.append(decoded.character)
                            index = decoded.nextIndex
                            continue
                        }
                    }
                    switch escaped {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    case "r": result.append("\r")
                    default: result.append(escaped)
                    }
                    index += 2
                    continue
                }
                result.append(character)
                index += 1
            }
            return result
        }
        if text.hasPrefix("'") && text.count >= 2 {
            var result = ""
            var cursor = text.index(after: text.startIndex)
            while cursor < text.endIndex {
                let character = text[cursor]
                if character == "'" {
                    let next = text.index(after: cursor)
                    if next < text.endIndex && text[next] == "'" {
                        result.append("'")
                        cursor = text.index(after: next)
                        continue
                    }
                    return result
                }
                result.append(character)
                cursor = text.index(after: cursor)
            }
            return result
        }
        // 无引号：行尾 " #注释" 剥掉。
        if let hash = text.range(of: " #") {
            text = String(text[..<hash.lowerBound])
                .trimmingCharacters(in: .whitespaces)
        }
        if text.isEmpty || text == "~" || text.lowercased() == "null" {
            return nil
        }
        return text
    }

    /// 解一个 \UXXXXXXXX / \uXXXX 转义（chars[at] 为反斜杠），
    /// 含 \u 高低代理对合并。非法 hex/标量返回 nil，调用方原样保留，
    /// 不误伤普通文本里恰好长得像转义的内容。
    private static func decodeUnicodeEscape(
        _ chars: [Character], at start: Int, digits: Int
    ) -> (character: Character, nextIndex: Int)? {
        let hexStart = start + 2
        guard hexStart + digits <= chars.count else { return nil }
        let hex = String(chars[hexStart..<(hexStart + digits)])
        guard hex.allSatisfy({ $0.isHexDigit }),
              let value = UInt32(hex, radix: 16) else { return nil }
        // 高代理：须紧跟 \uDC00–\uDFFF 低代理才合并，落单不解。
        if (0xD800...0xDBFF).contains(value) {
            let lowStart = hexStart + digits
            guard digits == 4, lowStart + 6 <= chars.count,
                  chars[lowStart] == "\\", chars[lowStart + 1] == "u" else {
                return nil
            }
            let lowHex = String(chars[(lowStart + 2)..<(lowStart + 6)])
            guard lowHex.allSatisfy({ $0.isHexDigit }),
                  let low = UInt32(lowHex, radix: 16),
                  (0xDC00...0xDFFF).contains(low) else { return nil }
            let combined = 0x10000 + ((value - 0xD800) << 10) + (low - 0xDC00)
            guard let scalar = Unicode.Scalar(combined) else { return nil }
            return (Character(scalar), lowStart + 6)
        }
        guard let scalar = Unicode.Scalar(value) else { return nil }
        return (Character(scalar), hexStart + digits)
    }

    /// 把 YAML 双引号标量里的 \U/\u 转义改写成真字符（仍保留双引号）。
    /// 核心 YAML 解析器若不认 \U 转义，节点名会显示 U0001F500 字面量；
    /// 在清洗输出阶段解掉，核心与界面拿到的都是真 emoji。
    /// 只动双引号标量（YAML 转义语义所在），单引号/普通文本里的
    /// 反斜杠是字面量，一律不碰；\\U（转义过的反斜杠）不解；
    /// 解出引号/反斜杠/控制字符时保留原转义，防改坏 YAML。
    static func decodeDoubleQuotedEscapes(_ yaml: String) -> String {
        guard yaml.contains("\\U") || yaml.contains("\\u") else { return yaml }
        return yaml.components(separatedBy: "\n").map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") { return line }
            let chars = Array(line)
            var result = ""
            var index = 0
            while index < chars.count {
                let character = chars[index]
                // 引号须在标量起始位置（行首或 : - [ { , 之后），
                // 普通文本中间的引号不算双引号标量。
                let previous = result.last(where: { $0 != " " && $0 != "\t" })
                let atScalarStart = previous == nil
                    || [":", "-", "[", "{", ","].contains(previous!)
                guard character == "\"", atScalarStart else {
                    result.append(character)
                    index += 1
                    continue
                }
                // 扫描到配对引号，段内解转义；无配对则整行原样。
                var segment = "\""
                var cursor = index + 1
                var closed = false
                while cursor < chars.count {
                    let current = chars[cursor]
                    if current == "\"" {
                        segment.append(current)
                        cursor += 1
                        closed = true
                        break
                    }
                    if current == "\\", cursor + 1 < chars.count {
                        let escaped = chars[cursor + 1]
                        if escaped == "U" || escaped == "u" {
                            let digits = escaped == "U" ? 8 : 4
                            if let decoded = decodeUnicodeEscape(
                                chars, at: cursor, digits: digits),
                               let scalar = decoded.character.unicodeScalars.first,
                               scalar.value >= 0x20,
                               decoded.character != "\"",
                               decoded.character != "\\" {
                                segment.append(decoded.character)
                                cursor = decoded.nextIndex
                                continue
                            }
                        }
                        // 其它转义（含 \\ 与非法 \U）原样保留两字符。
                        segment.append(current)
                        segment.append(escaped)
                        cursor += 2
                        continue
                    }
                    segment.append(current)
                    cursor += 1
                }
                if closed {
                    result += segment
                    index = cursor
                } else {
                    result.append(character)
                    index += 1
                }
            }
            return result
        }.joined(separator: "\n")
    }

    private static func boolScalar(_ raw: String) -> Bool? {
        guard let value = unquote(raw)?.lowercased() else { return nil }
        if value == "true" || value == "yes" || value == "on" { return true }
        if value == "false" || value == "no" || value == "off" { return false }
        return nil
    }

    private static func intScalar(_ raw: String) -> Int? {
        guard let value = unquote(raw) else { return nil }
        return Int(value)
    }

    /// 输出标量：含特殊字符时加单引号（内部单引号双写）。
    private static func yamlScalar(_ value: String) -> String {
        var needsQuote = value.isEmpty
        for character in value {
            if character == ":" || character == "#" || character == ","
                || character == "[" || character == "]" || character == "{"
                || character == "}" || character == "'" || character == "\""
                || character == " " {
                needsQuote = true
                break
            }
        }
        if !needsQuote { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    // MARK: flow 风格小工具（{k: v, …} / [a, b]，尊重引号与嵌套）

    private static func flowBalanced(_ text: String) -> Bool {
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        for character in text {
            if let active = quote {
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
            } else if character == "{" || character == "[" {
                depth += 1
            } else if character == "}" || character == "]" {
                depth -= 1
                if depth < 0 { return false }
            }
        }
        return depth == 0 && quote == nil
    }

    private static func flowListInner(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[") else { return nil }
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex {
            let character = trimmed[cursor]
            if let active = quote {
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "[" || character == "{" {
                depth += 1
            } else if character == "]" || character == "}" {
                depth -= 1
                if depth == 0 {
                    let innerStart = trimmed.index(after: trimmed.startIndex)
                    return String(trimmed[innerStart..<cursor])
                }
            }
            cursor = trimmed.index(after: cursor)
        }
        return nil
    }

    private static func splitFlowItems(_ inner: String) -> [String] {
        var items: [String] = []
        var current = ""
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        for character in inner {
            if let active = quote {
                current.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == "{" || character == "[" {
                depth += 1
                current.append(character)
            } else if character == "}" || character == "]" {
                depth -= 1
                current.append(character)
            } else if character == "," && depth == 0 {
                items.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(current)
        }
        return items
    }

    /// flow map 里某字段的原始值文本（不去引号），找不到返回 nil。
    private static func flowFieldRaw(_ text: String, field: String) -> String? {
        // 在顶层（depth<=1）找 field: ，避免命中嵌套 map 的同名字段。
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            if let active = quote {
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
                cursor = text.index(after: cursor)
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                cursor = text.index(after: cursor)
                continue
            }
            if character == "{" || character == "[" {
                depth += 1
                cursor = text.index(after: cursor)
                continue
            }
            if character == "}" || character == "]" {
                depth -= 1
                cursor = text.index(after: cursor)
                continue
            }
            if depth <= 1 && (character.isLetter || character == "-") {
                // 读一个键名 token
                var token = ""
                var scan = cursor
                while scan < text.endIndex {
                    let c = text[scan]
                    if c.isLetter || c.isNumber || c == "-" || c == "_" {
                        token.append(c)
                        scan = text.index(after: scan)
                    } else {
                        break
                    }
                }
                var after = scan
                while after < text.endIndex && text[after] == " " {
                    after = text.index(after: after)
                }
                if token == field && after < text.endIndex && text[after] == ":" {
                    let valueStart = text.index(after: after)
                    return flowValueText(text, from: valueStart)
                }
                cursor = scan
                continue
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    /// 从 flow 值起点读到顶层逗号/闭合括号为止。
    private static func flowValueText(_ text: String, from start: String.Index) -> String {
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        var cursor = start
        var result = ""
        while cursor < text.endIndex {
            let character = text[cursor]
            if let active = quote {
                result.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
                cursor = text.index(after: cursor)
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                result.append(character)
            } else if character == "{" || character == "[" {
                depth += 1
                result.append(character)
            } else if character == "}" || character == "]" {
                if depth == 0 { break }
                depth -= 1
                result.append(character)
            } else if character == "," && depth == 0 {
                break
            } else {
                result.append(character)
            }
            cursor = text.index(after: cursor)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func flowField(_ text: String, field: String) -> String? {
        guard let raw = flowFieldRaw(text, field: field) else { return nil }
        return unquote(raw)
    }

    private static func flowFieldPresent(_ text: String, field: String) -> Bool {
        return flowFieldRaw(text, field: field) != nil
    }

    /// flow 标量列表 [a, 'b c', …] → [String]。
    private static func flowScalarList(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), let inner = flowListInner(trimmed) else {
            if let single = unquote(trimmed) { return [single] }
            return []
        }
        var result: [String] = []
        for item in splitFlowItems(inner) {
            let piece = item.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.isEmpty { continue }
            if let value = unquote(piece) {
                result.append(value)
            }
        }
        return result
    }

    /// 删除 flow map 里的某字段（含相邻逗号）。找不到原样返回。
    private static func removeFlowField(_ text: String, field: String) -> String {
        guard let range = flowFieldRange(text, field: field) else { return text }
        var result = text
        result.removeSubrange(range)
        // 清理删除后可能留下的 "{, " / ", }" / ", ,"
        result = result.replacingOccurrences(of: "{,", with: "{")
        result = result.replacingOccurrences(of: "{ ,", with: "{")
        result = result.replacingOccurrences(of: ",}", with: "}")
        result = result.replacingOccurrences(of: ", }", with: "}")
        result = result.replacingOccurrences(of: ", ,", with: ",")
        return result
    }

    /// 在 flow map 开头插入字段（调用方保证字段不存在）。
    private static func insertFlowField(
        _ text: String, field: String, rawValue: String
    ) -> String {
        guard let brace = text.firstIndex(of: "{") else { return text }
        let after = text.index(after: brace)
        let rest = String(text[after...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if rest == "}" || rest.isEmpty {
            return "{"
                + field + ": " + rawValue + "}"
        }
        return "{" + field + ": " + rawValue + ", "
            + String(text[after...]).trimmingCharacters(in: .whitespaces)
    }

    private static func replaceFlowField(
        _ text: String, field: String, rawValue: String
    ) -> String {
        guard let range = flowFieldRange(text, field: field) else { return text }
        var result = text
        result.replaceSubrange(range, with: field + ": " + rawValue)
        return result
    }

    /// flow map 字段 "field: value" 在原文中的范围（不含逗号）。
    private static func flowFieldRange(
        _ text: String, field: String
    ) -> Range<String.Index>? {
        var depth = 0
        var quote: Character? = nil
        var escaped = false
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            if let active = quote {
                if escaped {
                    escaped = false
                } else if character == "\\" && active == "\"" {
                    escaped = true
                } else if character == active {
                    quote = nil
                }
                cursor = text.index(after: cursor)
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                cursor = text.index(after: cursor)
                continue
            }
            if character == "{" || character == "[" {
                depth += 1
                cursor = text.index(after: cursor)
                continue
            }
            if character == "}" || character == "]" {
                depth -= 1
                cursor = text.index(after: cursor)
                continue
            }
            if depth <= 1 && (character.isLetter || character == "-") {
                var token = ""
                var scan = cursor
                while scan < text.endIndex {
                    let c = text[scan]
                    if c.isLetter || c.isNumber || c == "-" || c == "_" {
                        token.append(c)
                        scan = text.index(after: scan)
                    } else {
                        break
                    }
                }
                var after = scan
                while after < text.endIndex && text[after] == " " {
                    after = text.index(after: after)
                }
                if token == field && after < text.endIndex && text[after] == ":" {
                    let valueStart = text.index(after: after)
                    let value = flowValueText(text, from: valueStart)
                    // 值在原文中的结束位置：从 valueStart 跳过空白后走 value 长度。
                    var valueBegin = valueStart
                    while valueBegin < text.endIndex
                        && (text[valueBegin] == " " || text[valueBegin] == "\t") {
                        valueBegin = text.index(after: valueBegin)
                    }
                    let valueEnd = text.index(valueBegin, offsetBy: value.count,
                                              limitedBy: text.endIndex) ?? text.endIndex
                    // 连同前面的 ", " 一起删（若有），避免留双逗号；
                    // replace 时调用方会写回 "field: value"，多删的逗号需补回，
                    // 故这里只返回字段本体范围，逗号清理交给 removeFlowField。
                    return cursor..<valueEnd
                }
                cursor = scan
                continue
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}
