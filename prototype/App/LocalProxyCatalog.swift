import Foundation

// MARK: - 类型显示名（本地配置与核心回读共用）

extension ProxyNode {
    /// 界面显示的类型名；type 为 nil 时 nil。未知类型原样显示，不编造。
    var displayType: String? {
        type.map { LocalProxyCatalog.displayTypeName($0) }
    }
}

extension ProxyGroup {
    var displayType: String? {
        type.map { LocalProxyCatalog.displayTypeName($0) }
    }

    /// 自动组（url-test / fallback / load-balance，含核心回读的
    /// URLTest / Fallback / LoadBalance 写法）：由核心选节点，不能手动切换。
    var isAutomaticGroup: Bool {
        guard let type else { return false }
        let key = LocalProxyCatalog.normalizedTypeKey(type)
        return key == "urltest" || key == "fallback" || key == "loadbalance"
    }
}

/// 本地代理目录：隧道没起来时，直接从当前配置 YAML 里定向扫描
/// proxies / proxy-groups / proxy-providers 三个顶层段，拼出可展示、
/// 可预选的代理组列表。真机故障里订阅导入成功但隧道立即停止，
/// 代理页不能只剩一张「未连接」空卡——节点先给看、能预选，
/// 开启后以核心回读为准（见 merged）。
///
/// 这是定向扫描器，不是完整 YAML 解析器：支持块/流式条目、引号标量、
/// 组 proxies 块/流式列表、include-all(-proxies/-groups) 展开与
/// filter / exclude-filter 正则。锚点/别名/合并键（<<）展开不了，
/// use: 引用的 proxy-provider 节点本地也拿不到——这两类都记 warning
/// 明说，不假装列表完整。重名保留第一份并记 warning。
enum LocalProxyCatalog {

    // MARK: - 显示名

    /// vless→VLESS、anytls→AnyTLS、hysteria2→Hysteria2、
    /// select/selector→手动选择、url-test→自动选择、fallback→故障转移、
    /// load-balance→负载均衡；DIRECT/REJECT 等内置名原样大写；
    /// 其余未知类型原样返回（核心回读的 Shadowsocks/Vmess 等不改写）。
    static func displayTypeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        switch normalizedTypeKey(trimmed) {
        case "vless": return "VLESS"
        case "anytls": return "AnyTLS"
        case "hysteria2", "hy2": return "Hysteria2"
        case "select", "selector": return "手动选择"
        case "urltest": return "自动选择"
        case "fallback": return "故障转移"
        case "loadbalance": return "负载均衡"
        case "direct": return "DIRECT"
        case "reject": return "REJECT"
        case "rejectdrop": return "REJECT-DROP"
        case "pass": return "PASS"
        case "compatible": return "COMPATIBLE"
        default: return trimmed
        }
    }

    /// 类型键归一：小写并去掉 - _ 空格，让 url-test / URLTest 同键。
    static func normalizedTypeKey(_ raw: String) -> String {
        raw.lowercased().filter { $0 != "-" && $0 != "_" && $0 != " " }
    }

    // MARK: - 解析

    /// 解析配置 YAML，返回代理组列表与警告清单。
    /// 组顺序按配置内顺序，合成的 GLOBAL（配置没写时）放最后；
    /// 节点顺序按组内书写顺序，include-all 展开按配置顺序补在显式成员后。
    /// 完全读不到节点/组/provider 时 groups 为空，调用方展示空卡。
    static func parse(yaml: String) -> (groups: [ProxyGroup], warnings: [String]) {
        var warnings: [String] = []
        func warn(_ text: String) {
            if !warnings.contains(text) { warnings.append(text) }
        }

        let sections = splitSections(yaml)
        if sections.hasAnchorOrMerge {
            warn("配置含 YAML 锚点/别名或合并键（<<），本地列表可能展开不完整，开启后以核心为准")
        }

        // 节点表（重名保留第一份）
        var proxies: [RawProxy] = []
        var proxyNames: Set<String> = []
        var proxyTypeByName: [String: String] = [:]
        var unnamedProxies = 0
        for entry in sections.proxyEntries {
            guard let name = entry.scalar("name"), !name.isEmpty else {
                unnamedProxies += 1
                continue
            }
            if proxyNames.contains(name) {
                warn("节点「\(name)」重名，本地列表保留第一份")
                continue
            }
            let type = entry.scalar("type")
            proxies.append(RawProxy(name: name, type: type))
            proxyNames.insert(name)
            if let type { proxyTypeByName[name] = type }
        }
        if unnamedProxies > 0 {
            warn("有 \(unnamedProxies) 个节点没读到 name，本地列表已跳过（可能用了锚点合并）")
        }

        // provider 名单（只认名字，节点要等核心加载）
        var providerNames: [String] = []
        for name in sections.providerNames {
            if providerNames.contains(name) {
                warn("proxy-provider「\(name)」重名，本地列表保留第一份")
            } else {
                providerNames.append(name)
            }
        }

        // 组表（重名保留第一份）
        var rawGroups: [RawGroup] = []
        var groupNames: Set<String> = []
        var unnamedGroups = 0
        for entry in sections.groupEntries {
            guard let name = entry.scalar("name"), !name.isEmpty else {
                unnamedGroups += 1
                continue
            }
            if groupNames.contains(name) {
                warn("代理组「\(name)」重名，本地列表保留第一份")
                continue
            }
            groupNames.insert(name)
            rawGroups.append(RawGroup(
                name: name,
                type: entry.scalar("type"),
                members: entry.lists["proxies"] ?? [],
                useProviders: entry.lists["use"] ?? [],
                includeAll: entry.bool("include-all"),
                includeAllProxies: entry.bool("include-all-proxies"),
                includeAllGroups: entry.bool("include-all-groups"),
                filter: entry.scalar("filter"),
                excludeFilter: entry.scalar("exclude-filter")
            ))
            if proxyNames.contains(name) {
                warn("「\(name)」同时是节点名和代理组名，本地列表按代理组引用处理")
            }
        }
        if unnamedGroups > 0 {
            warn("有 \(unnamedGroups) 个代理组没读到 name，本地列表已跳过（可能用了锚点合并）")
        }

        // 什么都没有：明确空结果，不合成 GLOBAL 凑数。
        if proxies.isEmpty && rawGroups.isEmpty && providerNames.isEmpty {
            return (groups: [], warnings: warnings)
        }

        let builtins: Set<String> = ["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"]
        var unknownMembers: [String] = []

        func nodeType(for member: String) -> String? {
            if builtins.contains(member) { return member }
            if groupNames.contains(member) { return "代理组" }
            if proxyNames.contains(member) { return proxyTypeByName[member] }
            return nil
        }

        func makeNodes(groupName: String, members: [String]) -> [ProxyNode] {
            var seen: Set<String> = []
            var nodes: [ProxyNode] = []
            for member in members {
                if member == groupName {
                    warn("代理组「\(groupName)」引用了自己，本地列表已去掉这一项")
                    continue
                }
                if seen.contains(member) { continue }
                seen.insert(member)
                let type = nodeType(for: member)
                let known = builtins.contains(member)
                    || groupNames.contains(member)
                    || proxyNames.contains(member)
                if !known && !unknownMembers.contains(member) {
                    unknownMembers.append(member)
                }
                nodes.append(ProxyNode(name: member, type: type, delay: nil))
            }
            return nodes
        }

        var groups: [ProxyGroup] = []
        for raw in rawGroups {
            var members = raw.members
            // include-all 展开：filter / exclude-filter 只作用于展开部分，
            // 不过滤显式写在 proxies 里的成员（与核心语义一致）。
            var included: [String] = []
            if raw.includeAll || raw.includeAllProxies {
                included += proxies.map { $0.name }
            }
            if raw.includeAll || raw.includeAllGroups {
                included += rawGroups.map { $0.name }.filter { $0 != raw.name }
            }
            if !included.isEmpty {
                included = applyFilter(
                    included, filter: raw.filter,
                    excludeFilter: raw.excludeFilter,
                    groupName: raw.name, warn: warn
                )
                members += included
            }
            if !raw.useProviders.isEmpty {
                let missing = raw.useProviders.filter { !providerNames.contains($0) }
                if missing.isEmpty {
                    warn("代理组「\(raw.name)」的节点来自 proxy-provider（\(raw.useProviders.joined(separator: "、"))），本地展开不了，开启后由核心加载")
                } else {
                    warn("代理组「\(raw.name)」use 的 proxy-provider「\(missing.joined(separator: "、"))」在配置里没找到，本地展开不了它的节点")
                }
            }
            groups.append(ProxyGroup(
                name: raw.name, type: raw.type, now: nil,
                nodes: makeNodes(groupName: raw.name, members: members)
            ))
        }

        // 合成 GLOBAL：配置没写时补一个手动组，成员为全部组+节点+内置，
        // 全局模式下才有得选。配置写了 GLOBAL 就用它自己的定义。
        if !groupNames.contains("GLOBAL") {
            var members = rawGroups.map { $0.name }
            members += proxies.map { $0.name }
            members += ["DIRECT", "REJECT"]
            groups.append(ProxyGroup(
                name: "GLOBAL", type: "select", now: nil,
                nodes: makeNodes(groupName: "GLOBAL", members: members)
            ))
        }

        if !unknownMembers.isEmpty {
            let shown = unknownMembers.prefix(5).joined(separator: "、")
            let suffix = unknownMembers.count > 5
                ? " 等 \(unknownMembers.count) 个" : ""
            warn("有成员在配置里找不到对应节点/组：\(shown)\(suffix)（可能来自 proxy-provider，或配置写错了名字）")
        }

        return (groups: groups, warnings: warnings)
    }

    /// filter / exclude-filter 正则过滤展开成员；正则写坏时不过滤并警告，
    /// 不让本地列表因为一条坏正则整组变空。
    private static func applyFilter(
        _ names: [String], filter: String?, excludeFilter: String?,
        groupName: String, warn: (String) -> Void
    ) -> [String] {
        var result = names
        if let filter, !filter.isEmpty {
            if let regex = try? NSRegularExpression(pattern: filter) {
                result = result.filter { matches(regex, $0) }
            } else {
                warn("代理组「\(groupName)」的 filter 正则本地解析不了，未做过滤")
            }
        }
        if let excludeFilter, !excludeFilter.isEmpty {
            if let regex = try? NSRegularExpression(pattern: excludeFilter) {
                result = result.filter { !matches(regex, $0) }
            } else {
                warn("代理组「\(groupName)」的 exclude-filter 正则本地解析不了，未做过滤")
            }
        }
        return result
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(
            in: text, range: NSRange(text.startIndex..., in: text)
        ) != nil
    }

    // MARK: - 在线/本地合并

    /// 决定代理页实际展示的列表：
    /// - 已连接且在线非空：以在线为准，本地只补在线缺失的节点/组 type；
    /// - 已连接但在线为空（核心没回读到组）：用本地列表兜底；
    /// - 未连接：本地为准，now 取预选（须是组成员才认），
    ///   手动组无有效预选取首成员，自动组 now 为 nil，延迟一律 nil。
    static func merged(
        online: [ProxyGroup], local: [ProxyGroup],
        selections: [String: String], connected: Bool
    ) -> [ProxyGroup] {
        if connected && !online.isEmpty {
            var localNodeType: [String: String] = [:]
            var localGroupType: [String: String] = [:]
            for group in local {
                if let type = group.type, localGroupType[group.name] == nil {
                    localGroupType[group.name] = type
                }
                for node in group.nodes {
                    if let type = node.type, localNodeType[node.name] == nil {
                        localNodeType[node.name] = type
                    }
                }
            }
            return online.map { group in
                var copy = group
                if copy.type == nil || copy.type?.isEmpty == true {
                    copy.type = localGroupType[group.name]
                }
                copy.nodes = group.nodes.map { node in
                    var nodeCopy = node
                    if nodeCopy.type == nil || nodeCopy.type?.isEmpty == true {
                        nodeCopy.type = localNodeType[node.name]
                    }
                    return nodeCopy
                }
                return copy
            }
        }
        return local.map { group in
            var copy = group
            copy.nodes = group.nodes.map { node in
                var nodeCopy = node
                nodeCopy.delay = nil
                return nodeCopy
            }
            if group.isAutomaticGroup {
                copy.now = nil
            } else if let preselected = selections[group.name],
                      group.nodes.contains(where: { $0.name == preselected }) {
                copy.now = preselected
            } else {
                copy.now = group.nodes.first?.name
            }
            return copy
        }
    }

    // MARK: - 内部数据

    private struct RawProxy {
        var name: String
        var type: String?
    }

    private struct RawGroup {
        var name: String
        var type: String?
        var members: [String]
        var useProviders: [String]
        var includeAll: Bool
        var includeAllProxies: Bool
        var includeAllGroups: Bool
        var filter: String?
        var excludeFilter: String?
    }

    /// 一条块/流式条目里定向提取的字段（只留关心的键）。
    private struct RawEntry {
        var scalars: [String: String] = [:]
        var lists: [String: [String]] = [:]

        func scalar(_ key: String) -> String? {
            guard let raw = scalars[key] else { return nil }
            return LocalProxyCatalog.unquote(raw)
        }

        func bool(_ key: String) -> Bool {
            guard let value = scalar(key)?.lowercased() else { return false }
            return value == "true" || value == "yes" || value == "on" || value == "1"
        }
    }

    private struct Line {
        var indent: Int
        var text: String
    }

    private struct Sections {
        var proxyEntries: [RawEntry] = []
        var groupEntries: [RawEntry] = []
        var providerNames: [String] = []
        var hasAnchorOrMerge = false
    }

    private enum Section {
        case proxies
        case groups
        case providers
        case other
    }

    private static let proxyKeys: Set<String> = ["name", "type"]
    private static let groupKeys: Set<String> = [
        "name", "type", "proxies", "use",
        "include-all", "include-all-proxies", "include-all-groups",
        "filter", "exclude-filter",
    ]
    private static let listKeys: Set<String> = ["proxies", "use"]

    // MARK: - 顶层分段

    /// 按顶层键切段，只留三个目标段的行；顶层流式值
    /// （proxies: [{...}]）单独收集后按流式解析。
    private static func splitSections(_ yaml: String) -> Sections {
        let normalized = yaml
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var buckets: [Section: [Line]] = [.proxies: [], .groups: [], .providers: []]
        var inlineFlow: [Section: String] = [:]
        var current: Section = .other
        var flowDepth = 0
        var hasAnchorOrMerge = false

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = makeLine(rawLine)
            if line.text.isEmpty { continue }
            if line.indent == 0 && (line.text == "---" || line.text == "...") {
                continue
            }
            // 流式值跨行续行：整行归当前段，不按顶层键误判。
            if flowDepth > 0 {
                if current != .other {
                    buckets[current, default: []].append(line)
                    if detectsAnchorOrMerge(line.text) { hasAnchorOrMerge = true }
                }
                flowDepth = max(0, flowDepth + bracketDelta(line.text))
                continue
            }
            if line.indent == 0, !isDash(line.text),
               let pair = splitKeyValue(line.text) {
                let key = (unquote(pair.key) ?? pair.key).lowercased()
                switch key {
                case "proxies": current = .proxies
                case "proxy-groups": current = .groups
                case "proxy-providers": current = .providers
                default: current = .other
                }
                if current != .other {
                    if detectsAnchorOrMerge(line.text) { hasAnchorOrMerge = true }
                    let value = stripAnchorAndTag(pair.value)
                    if value.hasPrefix("[") || value.hasPrefix("{") {
                        inlineFlow[current] = value
                        flowDepth = max(0, bracketDelta(value))
                    }
                    // value 为空/纯锚点：块式内容在后续行里。
                }
                continue
            }
            if current != .other {
                buckets[current, default: []].append(line)
                if detectsAnchorOrMerge(line.text) { hasAnchorOrMerge = true }
                // 条目/字段的流式值跨行（- {name: ... / proxies: [A,）：
                // 括号未闭合时后续行按续行处理。
                if startsFlowValue(line.text) {
                    flowDepth = max(0, bracketDelta(line.text))
                }
            }
        }

        var sections = Sections()
        sections.hasAnchorOrMerge = hasAnchorOrMerge
        sections.proxyEntries = entries(
            lines: buckets[.proxies] ?? [], inlineFlow: inlineFlow[.proxies],
            knownKeys: proxyKeys
        )
        sections.groupEntries = entries(
            lines: buckets[.groups] ?? [], inlineFlow: inlineFlow[.groups],
            knownKeys: groupKeys
        )
        sections.providerNames = providerNames(
            lines: buckets[.providers] ?? [], inlineFlow: inlineFlow[.providers]
        )
        return sections
    }

    private static func makeLine(_ raw: String) -> Line {
        var indent = 0
        var rest = raw[...]
        while let first = rest.first, first == " " || first == "\t" {
            indent += first == "\t" ? 2 : 1
            rest = rest.dropFirst()
        }
        let text = stripComment(String(rest))
            .trimmingCharacters(in: .whitespaces)
        return Line(indent: indent, text: text)
    }

    // MARK: - 条目解析（块式序列 + 流式）

    private static func entries(
        lines: [Line], inlineFlow: String?, knownKeys: Set<String>
    ) -> [RawEntry] {
        if let inlineFlow {
            // 顶层流式：[{...}, {...}]，续行已在 lines 里。
            let joined = ([inlineFlow] + lines.map { $0.text })
                .joined(separator: " ")
            return flowEntries(joined, knownKeys: knownKeys)
        }
        return blockEntries(lines, knownKeys: knownKeys)
    }

    /// 块式序列条目：
    ///   - name: A
    ///     type: vless
    /// 组内 proxies/use 的块列表成员行单独收集，不误认成新条目。
    private static func blockEntries(
        _ lines: [Line], knownKeys: Set<String>
    ) -> [RawEntry] {
        guard let entryIndent = lines.first(where: { isDash($0.text) })?.indent else {
            return []
        }
        var result: [RawEntry] = []
        var pendingListKey: String?
        var index = 0

        func applyField(_ text: String) {
            guard !result.isEmpty, let pair = splitKeyValue(text) else { return }
            let key = (unquote(pair.key) ?? pair.key).lowercased()
            if key == "<<" { return }
            guard knownKeys.contains(key) else {
                pendingListKey = nil
                return
            }
            let entryIndex = result.count - 1
            if listKeys.contains(key) {
                let value = stripAnchorAndTag(pair.value)
                if value.isEmpty {
                    pendingListKey = key
                    if result[entryIndex].lists[key] == nil {
                        result[entryIndex].lists[key] = []
                    }
                } else if value.hasPrefix("[") {
                    pendingListKey = nil
                    if result[entryIndex].lists[key] == nil {
                        result[entryIndex].lists[key] = flowScalars(value)
                    }
                } else {
                    pendingListKey = nil
                    if result[entryIndex].lists[key] == nil,
                       let single = unquote(value) {
                        result[entryIndex].lists[key] = [single]
                    }
                }
            } else {
                pendingListKey = nil
                // 同名字段保留第一份：嵌套映射里偶然出现的 name/type
                // 不覆盖条目自己的。
                if result[entryIndex].scalars[key] == nil {
                    result[entryIndex].scalars[key] = pair.value
                }
            }
        }

        while index < lines.count {
            let line = lines[index]
            index += 1
            if isDash(line.text) {
                let content = stripAnchorAndTag(dashContent(line.text))
                // 正在收集组 proxies/use 成员：标量行都是成员，
                // 即使缩进与条目 dash 齐平（YAML 允许）。
                if let listKey = pendingListKey, !result.isEmpty,
                   line.indent >= entryIndent,
                   !content.hasPrefix("{"),
                   splitKeyValue(content) == nil || isQuoted(content) {
                    if let member = unquote(content), !member.isEmpty {
                        result[result.count - 1].lists[listKey, default: []]
                            .append(member)
                    }
                    continue
                }
                if line.indent == entryIndent {
                    if content.isEmpty {
                        result.append(RawEntry())
                        pendingListKey = nil
                        continue
                    }
                    if content.hasPrefix("{") {
                        var flowText = content
                        while bracketDelta(flowText) > 0, index < lines.count {
                            flowText += " " + lines[index].text
                            index += 1
                        }
                        result.append(flowEntry(flowText, knownKeys: knownKeys))
                        pendingListKey = nil
                        continue
                    }
                    if splitKeyValue(content) != nil {
                        result.append(RawEntry())
                        pendingListKey = nil
                        applyField(content)
                        continue
                    }
                    if content.hasPrefix("*") {
                        result.append(RawEntry())
                        pendingListKey = nil
                        continue
                    }
                    // 与条目齐平的纯标量：多半是某个嵌套列表的成员，忽略。
                    continue
                }
                // 更深的 dash：嵌套列表（alpn 等），与目标字段无关。
                continue
            }
            // 非 dash 行：条目字段。只认已知键，避免嵌套映射串字段；
            // 缩进须深于条目 dash，齐平的键属于别的结构。
            if line.indent > entryIndent {
                // proxies/use 流式列表跨行续行已在分段时并入，
                // 这里若值以 [ 开头但未闭合，把后续行拼上再解析。
                if let pair = splitKeyValue(line.text),
                   listKeys.contains((unquote(pair.key) ?? pair.key).lowercased()),
                   stripAnchorAndTag(pair.value).hasPrefix("["),
                   bracketDelta(line.text) > 0 {
                    var joined = line.text
                    while bracketDelta(joined) > 0, index < lines.count {
                        joined += " " + lines[index].text
                        index += 1
                    }
                    applyField(joined)
                    continue
                }
                applyField(line.text)
            }
        }
        return result
    }

    /// 流式条目列表 [{...}, {...}]。
    private static func flowEntries(
        _ text: String, knownKeys: Set<String>
    ) -> [RawEntry] {
        let trimmed = stripAnchorAndTag(text)
        guard trimmed.hasPrefix("[") else { return [] }
        let inner = dropOuter(trimmed, open: "[", close: "]")
        return splitTopLevel(inner).compactMap { part in
            let item = stripAnchorAndTag(part)
            if item.hasPrefix("*") { return RawEntry() }
            guard item.hasPrefix("{") else { return nil }
            return flowEntry(item, knownKeys: knownKeys)
        }
    }

    /// 单个流式映射 {name: A, type: vless, proxies: [B, C]}。
    private static func flowEntry(
        _ text: String, knownKeys: Set<String>
    ) -> RawEntry {
        var entry = RawEntry()
        let inner = dropOuter(
            text.trimmingCharacters(in: .whitespaces), open: "{", close: "}"
        )
        for part in splitTopLevel(inner) {
            guard let pair = splitFlowKeyValue(part) else { continue }
            let key = (unquote(pair.key) ?? pair.key).lowercased()
            guard knownKeys.contains(key) else { continue }
            if listKeys.contains(key) {
                let value = stripAnchorAndTag(pair.value)
                if value.hasPrefix("[") {
                    entry.lists[key] = flowScalars(value)
                } else if let single = unquote(value) {
                    entry.lists[key] = [single]
                }
            } else if entry.scalars[key] == nil {
                entry.scalars[key] = pair.value
            }
        }
        return entry
    }

    /// proxy-providers 的名字：块式映射的顶层键，或流式映射的键。
    private static func providerNames(
        lines: [Line], inlineFlow: String?
    ) -> [String] {
        if let inlineFlow {
            let joined = ([inlineFlow] + lines.map { $0.text })
                .joined(separator: " ")
            let inner = dropOuter(
                stripAnchorAndTag(joined), open: "{", close: "}"
            )
            return splitTopLevel(inner).compactMap { part in
                guard let pair = splitFlowKeyValue(part) else { return nil }
                return unquote(pair.key)
            }
        }
        let keyLines = lines.filter { !isDash($0.text) && splitKeyValue($0.text) != nil }
        guard let providerIndent = keyLines.map({ $0.indent }).min() else {
            return []
        }
        return keyLines
            .filter { $0.indent == providerIndent }
            .compactMap { line in
                splitKeyValue(line.text).flatMap { unquote($0.key) }
            }
    }

    // MARK: - 标量与文本工具

    /// 去引号/锚点/标签；别名（*xxx）本地解不了，返回 nil。
    static func unquote(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        text = stripAnchorAndTag(text)
        if text.hasPrefix("*") {
            let token = text.split(separator: " ").first.map(String.init) ?? text
            if token.count > 1,
               token.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                return nil
            }
        }
        if text.hasPrefix("'") {
            var result = ""
            var rest = text.dropFirst()
            while let first = rest.first {
                if first == "'" {
                    if rest.dropFirst().first == "'" {
                        result.append("'")
                        rest = rest.dropFirst(2)
                        continue
                    }
                    break
                }
                result.append(first)
                rest = rest.dropFirst()
            }
            return result
        }
        if text.hasPrefix("\"") {
            var result = ""
            var rest = text.dropFirst()
            while let first = rest.first {
                if first == "\"" { break }
                if first == "\\" {
                    let after = rest.dropFirst()
                    guard let escaped = after.first else { break }
                    switch escaped {
                    case "n": result.append("\n"); rest = after.dropFirst()
                    case "t": result.append("\t"); rest = after.dropFirst()
                    case "r": result.append("\r"); rest = after.dropFirst()
                    case "\"": result.append("\""); rest = after.dropFirst()
                    case "\\": result.append("\\"); rest = after.dropFirst()
                    case "/": result.append("/"); rest = after.dropFirst()
                    case "u", "U":
                        // \uXXXX / \UXXXXXXXX（节点名 emoji），含代理对。
                        let digits = escaped == "U" ? 8 : 4
                        let hex = after.dropFirst().prefix(digits)
                        if hex.count == digits,
                           hex.allSatisfy({ $0.isHexDigit }),
                           let value = UInt32(hex, radix: 16) {
                            if (0xD800...0xDBFF).contains(value) {
                                let tail = after.dropFirst(1 + digits)
                                let lowHex = tail.dropFirst(2).prefix(4)
                                if tail.hasPrefix("\\u"), lowHex.count == 4,
                                   let low = UInt32(lowHex, radix: 16),
                                   (0xDC00...0xDFFF).contains(low),
                                   let scalar = Unicode.Scalar(
                                       0x10000 + ((value - 0xD800) << 10)
                                           + (low - 0xDC00)) {
                                    result.append(Character(scalar))
                                    rest = tail.dropFirst(6)
                                } else {
                                    result.append(escaped)
                                    rest = after.dropFirst()
                                }
                            } else if let scalar = Unicode.Scalar(value) {
                                result.append(Character(scalar))
                                rest = after.dropFirst(1 + digits)
                            } else {
                                result.append(escaped)
                                rest = after.dropFirst()
                            }
                        } else {
                            result.append(escaped)
                            rest = after.dropFirst()
                        }
                    default:
                        result.append(escaped)
                        rest = after.dropFirst()
                    }
                    continue
                }
                result.append(first)
                rest = rest.dropFirst()
            }
            return result
        }
        return text.isEmpty ? nil : text
    }

    /// 去掉值前面的锚点（&name）与标签（!!str 等），剩下的才是值本身。
    private static func stripAnchorAndTag(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        while true {
            if text.hasPrefix("&") || text.hasPrefix("!") {
                let parts = text.split(separator: " ", maxSplits: 1)
                if parts.count == 2 {
                    text = String(parts[1]).trimmingCharacters(in: .whitespaces)
                    continue
                }
                return ""
            }
            return text
        }
    }

    private static func isQuoted(_ text: String) -> Bool {
        text.hasPrefix("'") || text.hasPrefix("\"")
    }

    private static func isDash(_ text: String) -> Bool {
        text == "-" || text.hasPrefix("- ")
    }

    private static func dashContent(_ text: String) -> String {
        if text == "-" { return "" }
        return String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    /// 块式键值切分：键可带引号；普通键以「: 」或行尾「:」为界，
    /// 值里的冒号（https://、a:b）不误切。纯标量返回 nil。
    private static func splitKeyValue(
        _ text: String
    ) -> (key: String, value: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if isQuoted(trimmed) {
            // 引号键："name": 值 / 'name': 值
            let quote = trimmed.first!
            var index = trimmed.index(after: trimmed.startIndex)
            while index < trimmed.endIndex {
                if trimmed[index] == quote {
                    // 单引号内 '' 是转义，跳过。
                    let next = trimmed.index(after: index)
                    if quote == "'", next < trimmed.endIndex,
                       trimmed[next] == "'" {
                        index = trimmed.index(after: next)
                        continue
                    }
                    break
                }
                if quote == "\"", trimmed[index] == "\\" {
                    index = trimmed.index(after: index)
                    if index < trimmed.endIndex {
                        index = trimmed.index(after: index)
                    }
                    continue
                }
                index = trimmed.index(after: index)
            }
            guard index < trimmed.endIndex else { return nil }
            let key = String(trimmed[..<trimmed.index(after: index)])
            var rest = trimmed[trimmed.index(after: index)...]
                .trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix(":") else { return nil }
            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            return (key: key, value: rest)
        }
        var searchStart = trimmed.startIndex
        while let colon = trimmed[searchStart...].firstIndex(of: ":") {
            let after = trimmed.index(after: colon)
            if after == trimmed.endIndex || trimmed[after] == " " {
                let key = String(trimmed[..<colon])
                    .trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                let value = after == trimmed.endIndex
                    ? ""
                    : String(trimmed[trimmed.index(after: after)...])
                        .trimmingCharacters(in: .whitespaces)
                return (key: key, value: value)
            }
            searchStart = after
        }
        return nil
    }

    /// 流式映射里的一段键值：第一个顶层冒号为界（值可含 https:// 等）。
    private static func splitFlowKeyValue(
        _ part: String
    ) -> (key: String, value: String)? {
        let trimmed = part.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var depth = 0
        var quote: Character?
        var previous: Character?
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let char = trimmed[index]
            if let active = quote {
                if active == "\"", char == "\\" {
                    index = trimmed.index(after: index)
                    if index < trimmed.endIndex {
                        index = trimmed.index(after: index)
                    }
                    previous = char
                    continue
                }
                if char == active { quote = nil }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
            } else if char == "[" || char == "{" {
                depth += 1
            } else if char == "]" || char == "}" {
                depth -= 1
            } else if char == ":", depth == 0 {
                let key = String(trimmed[..<index])
                    .trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                let value = String(trimmed[trimmed.index(after: index)...])
                    .trimmingCharacters(in: .whitespaces)
                return (key: key, value: value)
            }
            previous = char
            index = trimmed.index(after: index)
        }
        return nil
    }

    /// 流式标量列表 [A, 'B C', "D"] -> [A, B C, D]。
    private static func flowScalars(_ text: String) -> [String] {
        let inner = dropOuter(
            stripAnchorAndTag(text), open: "[", close: "]"
        )
        return splitTopLevel(inner).compactMap { part in
            let item = part.trimmingCharacters(in: .whitespaces)
            if item.isEmpty || item.hasPrefix("{") || item.hasPrefix("[") {
                return nil
            }
            return unquote(item)
        }
    }

    /// 去掉最外层一对括号（取配平的闭合位置，尾随内容丢弃）。
    private static func dropOuter(
        _ text: String, open: Character, close: Character
    ) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == open else { return trimmed }
        var depth = 0
        var quote: Character?
        var previous: Character?
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let char = trimmed[index]
            if let active = quote {
                if active == "\"", char == "\\" {
                    index = trimmed.index(after: index)
                    if index < trimmed.endIndex {
                        index = trimmed.index(after: index)
                    }
                    previous = char
                    continue
                }
                if char == active { quote = nil }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
            } else if char == open {
                depth += 1
            } else if char == close {
                depth -= 1
                if depth == 0 {
                    return String(trimmed[trimmed.index(after: trimmed.startIndex)..<index])
                }
            }
            previous = char
            index = trimmed.index(after: index)
        }
        // 未闭合：能拿多少拿多少。
        return String(trimmed.dropFirst())
    }

    /// 按顶层逗号切分（引号与嵌套括号内的逗号不切）。
    private static func splitTopLevel(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var quote: Character?
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if let active = quote {
                current.append(char)
                if active == "\"", char == "\\" {
                    let next = text.index(after: index)
                    if next < text.endIndex {
                        current.append(text[next])
                        index = text.index(after: next)
                        previous = char
                        continue
                    }
                } else if char == active {
                    quote = nil
                }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
                current.append(char)
            } else if char == "[" || char == "{" {
                depth += 1
                current.append(char)
            } else if char == "]" || char == "}" {
                depth -= 1
                current.append(char)
            } else if char == ",", depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(char)
            }
            previous = char
            index = text.index(after: index)
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty || !parts.isEmpty {
            parts.append(current)
        }
        return parts
    }

    /// 引号只在标量起始位置算引号（Bob's 里的撇号不算）。
    private static func isQuoteStart(_ previous: Character?) -> Bool {
        guard let previous else { return true }
        return previous == " " || previous == ":" || previous == "-"
            || previous == "[" || previous == "{" || previous == ","
    }

    /// 去掉行尾注释：引号外的「 #」起为注释。
    private static func stripComment(_ text: String) -> String {
        var quote: Character?
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if let active = quote {
                if active == "\"", char == "\\" {
                    index = text.index(after: index)
                    if index < text.endIndex {
                        index = text.index(after: index)
                    }
                    previous = char
                    continue
                }
                if char == active { quote = nil }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
            } else if char == "#",
                      previous == nil || previous == " " || previous == "\t" {
                return String(text[..<index])
            }
            previous = char
            index = text.index(after: index)
        }
        return text
    }

    /// 一行里 [] {} 的净增减（引号内不算）。
    private static func bracketDelta(_ text: String) -> Int {
        var delta = 0
        var quote: Character?
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if let active = quote {
                if active == "\"", char == "\\" {
                    index = text.index(after: index)
                    if index < text.endIndex {
                        index = text.index(after: index)
                    }
                    previous = char
                    continue
                }
                if char == active { quote = nil }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
            } else if char == "[" || char == "{" {
                delta += 1
            } else if char == "]" || char == "}" {
                delta -= 1
            }
            previous = char
            index = text.index(after: index)
        }
        return delta
    }

    /// 这一行是否以流式值开头（条目 - {… 或字段 key: [… / {…），
    /// 用于跨行续行判定；普通标量里的括号不算。
    private static func startsFlowValue(_ text: String) -> Bool {
        if isDash(text) {
            let content = dashContent(text)
            return content.hasPrefix("{") || content.hasPrefix("[")
        }
        if let pair = splitKeyValue(text) {
            let value = stripAnchorAndTag(pair.value)
            return value.hasPrefix("[") || value.hasPrefix("{")
        }
        return false
    }

    /// 锚点/别名/合并键探测（只在目标段内；引号内容先抹掉防误报，
    /// filter 正则行跳过别名探测，.* 不是别名）。
    private static func detectsAnchorOrMerge(_ text: String) -> Bool {
        let scrubbed = scrubQuoted(text)
        if scrubbed.contains("<<:") || scrubbed.contains("<< :") {
            return true
        }
        if matchesPattern("(?:^|[\\s:\\-\\[{,])&[A-Za-z0-9_-]+", in: scrubbed) {
            return true
        }
        let lower = scrubbed.lowercased()
        if lower.hasPrefix("filter:") || lower.hasPrefix("exclude-filter:") {
            return false
        }
        return matchesPattern("(?:^|[\\s:\\-\\[{,])\\*[A-Za-z0-9_-]+", in: scrubbed)
    }

    private static func matchesPattern(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return false
        }
        return matches(regex, text)
    }

    /// 把引号内的内容抹成空格（长度不变），供锚点探测用。
    private static func scrubQuoted(_ text: String) -> String {
        var result = ""
        var quote: Character?
        var previous: Character?
        for char in text {
            if let active = quote {
                result.append(char == active ? char : " ")
                if char == active { quote = nil }
            } else if (char == "'" || char == "\""), isQuoteStart(previous) {
                quote = char
                result.append(char)
            } else {
                result.append(char)
            }
            previous = char
        }
        return result
    }
}
