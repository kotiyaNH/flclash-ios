import SwiftUI

/// 代理页（原版）：代理组卡片可折叠，节点两列网格，
/// 延迟色阶绿<100/黄<300/红、超时灰，选中态 primaryContainer。
///
/// 列表来源（LocalProxyCatalog.merged 合并）：
/// - 已连接且核心回读到组：以在线为准（可切换/测速），本地补 type；
/// - 已连接但核心没回读到组、或隧道未连接：显示当前配置内解析出的
///   本地节点并明确横幅说明，点节点只做预选（开启时带入），
///   测速按钮隐藏，不假装能测；
/// - 无配置或本地也零组：才显示空卡说明原因。
struct ProxiesView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var settings: AppSettings
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var switchingKey: String?
    @State private var testingKey: String?
    @State private var searchText = ""
    @State private var collapsed: Set<String> = []

    /// 在线列表可用（已连接且核心回读非空）时才允许切换/测速。
    private var usingOnline: Bool {
        tunnel.isConnected && !tunnel.proxyGroups.isEmpty
    }

    private var displayGroups: [ProxyGroup] {
        LocalProxyCatalog.merged(
            online: tunnel.proxyGroups,
            local: profiles.localGroups,
            selections: settings.selectedProxies,
            connected: tunnel.isConnected
        )
    }

    var body: some View {
        PageScaffold(title: "代理") {
            if usingOnline {
                Button {
                    testAll()
                } label: {
                    if testingKey == "__all__" {
                        ProgressView()
                    } else {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                    }
                }
                .disabled(testingKey != nil)
                .accessibilityLabel("全部测速")
            }
        } content: {
            if displayGroups.isEmpty {
                emptyCard
            } else {
                if !usingOnline {
                    offlineBanner
                }
                HStack(spacing: 8) {
                    TextField("搜索组或节点", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    if tunnel.isConnected {
                        Button {
                            load()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(isLoading)
                        .accessibilityLabel("重新读取代理组")
                    }
                }
                ForEach(filteredGroups) { group in
                    groupCard(group)
                }
                if filteredGroups.isEmpty {
                    Text("没有匹配「\(searchText)」的组或节点。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
            }
        }
        .onAppear {
            if tunnel.isConnected, tunnel.proxyGroups.isEmpty {
                load()
            }
        }
        .onChange(of: tunnel.isConnected) { _, connected in
            if connected {
                load()
            }
        }
    }

    /// 离线/在线回读为空时的横幅：说明现在看的是配置内节点、
    /// 点选只是预选，并展示本地解析警告（列表可能不完整的原因）。
    private var offlineBanner: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text(tunnel.isConnected
                     ? "还没读到核心代理组，先显示配置内节点"
                     : "隧道未连接，显示配置内节点，可预选")
                    .font(.headline)
                Text(bannerDetail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                warningsList
                if tunnel.isConnected {
                    Button(isLoading ? "正在读取…" : "重新读取核心代理组") {
                        load()
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
                }
            }
        }
    }

    private var bannerDetail: String {
        let profileName = profiles.selected?.name
        if tunnel.isConnected {
            return "下面是当前配置\(profileName.map { "「\($0)」" } ?? "")里解析出的节点。"
                + "核心回读恢复后自动换成在线列表；现在点选只记预选，"
                + "重新开启时带入。测速要等在线列表恢复。"
        }
        return "下面是当前配置\(profileName.map { "「\($0)」" } ?? "")里解析出的节点。"
            + "点手动组的节点即预选，开启时带入核心；自动组开启后由核心选。"
            + "测速要在开启后进行。"
    }

    @ViewBuilder
    private var warningsList: some View {
        if !profiles.localParseWarnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(
                    Array(profiles.localParseWarnings.prefix(6).enumerated()),
                    id: \.offset
                ) { _, warning in
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }
                if profiles.localParseWarnings.count > 6 {
                    Text("还有 \(profiles.localParseWarnings.count - 6) 条本地解析提示")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                }
            }
        }
    }

    /// 无配置或零组才到这里，原因说清，不留白。
    private var emptyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                if profiles.selected == nil {
                    Text("还没有配置")
                        .font(.headline)
                    Text("先去「配置」页导入订阅或粘贴 YAML，"
                         + "导入后这里会显示配置内的代理组和节点，"
                         + "未开启隧道也能预选。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if tunnel.isConnected {
                    Text(isLoading ? "正在读取代理组…" : "还没有读到代理组")
                        .font(.headline)
                    Text("核心还没回读到代理组，当前配置本地也没解析出组。"
                         + "可重新读取；若一直为空，去「配置」页看预检结果"
                         + "或复制诊断排查。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    warningsList
                    Button("重新读取") { load() }
                        .buttonStyle(.bordered)
                        .disabled(isLoading)
                } else {
                    Text("当前配置里没读到代理组")
                        .font(.headline)
                    Text("本地解析没找到可展示的组/节点。"
                         + "若节点全在 proxy-provider 里，要开启隧道后"
                         + "由核心加载才看得到；也可去「配置」页看预检结果"
                         + "或复制诊断排查。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    warningsList
                }
                if !settings.selectedProxies.isEmpty {
                    Text("已预选（开启时带入核心）：")
                        .font(.callout.weight(.medium))
                    ForEach(settings.selectedProxies.keys.sorted(), id: \.self) { group in
                        HStack(spacing: 8) {
                            Text(group).font(.callout).lineLimit(1)
                            Spacer()
                            Text(settings.selectedProxies[group] ?? "—")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Theme.primary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private var filteredGroups: [ProxyGroup] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return displayGroups }
        return displayGroups.compactMap { group in
            if group.name.localizedCaseInsensitiveContains(query) {
                return group
            }
            let nodes = group.nodes.filter {
                $0.name.localizedCaseInsensitiveContains(query)
            }
            guard !nodes.isEmpty else { return nil }
            var copy = group
            copy.nodes = nodes
            return copy
        }
    }

    /// 组头第二行：手动组显示当前/预选节点；自动组区分说明，
    /// 离线时明说开启后才选，不显示假的当前节点。
    private func groupSubtitle(_ group: ProxyGroup) -> String {
        if group.isAutomaticGroup {
            if usingOnline {
                return group.now ?? "由核心自动选择"
            }
            return tunnel.isConnected
                ? "自动选择（等核心回读）"
                : "开启后由核心自动选择"
        }
        if let now = group.now {
            return usingOnline ? now : "预选：\(now)"
        }
        return group.nodes.isEmpty ? "暂无可用节点" : "未选择"
    }

    private func groupCard(_ group: ProxyGroup) -> some View {
        let isCollapsed = collapsed.contains(group.name)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(group.name)
                                .font(.headline)
                                .lineLimit(1)
                            if let type = group.displayType {
                                TagChip(text: type)
                            }
                        }
                        Text(groupSubtitle(group))
                            .font(.caption)
                            .foregroundStyle(group.now == nil
                                             ? Color.secondary : Theme.primary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if usingOnline {
                        Button {
                            testGroup(group)
                        } label: {
                            if testingKey == group.name {
                                ProgressView()
                            } else {
                                Image(systemName: "bolt")
                            }
                        }
                        .disabled(testingKey != nil)
                        .accessibilityLabel("测速 \(group.name)")
                    }
                    Button {
                        if isCollapsed {
                            collapsed.remove(group.name)
                        } else {
                            collapsed.insert(group.name)
                        }
                    } label: {
                        Image(systemName: isCollapsed
                              ? "chevron.down" : "chevron.up")
                    }
                    .accessibilityLabel(isCollapsed ? "展开" : "折叠")
                }

                if !isCollapsed {
                    if group.isAutomaticGroup {
                        Text(usingOnline
                             ? "这一组由核心自动选择，不能手动切换。"
                             : "自动组不能预选，开启后核心按规则自动挑节点。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !group.isSelectable {
                        Text("这一组不能手动切换。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if group.nodes.isEmpty {
                        Text("这一组本地没有可展示的节点"
                             + (usingOnline ? "。" : "，开启后由核心加载。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 8),
                                      GridItem(.flexible(), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(group.nodes) { node in
                                nodeCell(group: group, node: node)
                            }
                        }
                    }
                }
            }
        }
    }

    private func nodeCell(group: ProxyGroup, node: ProxyNode) -> some View {
        let isCurrent = group.now == node.name
        let key = "\(group.name)\u{1F}\(node.name)"
        return Button {
            select(group: group, node: node)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(node.name)
                        .font(.callout.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent
                                         ? Theme.onPrimaryContainer : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if switchingKey == key {
                        ProgressView()
                    } else if isCurrent {
                        Image(systemName: "checkmark")
                            .font(.caption.bold())
                            .foregroundStyle(Theme.primary)
                    }
                }
                HStack(spacing: 6) {
                    if let type = node.displayType {
                        Text(type)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let delayText = node.delayText {
                        Text(delayText)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.delayColor(node.delay))
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            .background(isCurrent ? Theme.primaryContainer : Theme.cardInner)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isCurrent ? Theme.primary : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!group.isSelectable || isCurrent || switchingKey != nil)
    }

    private func load() {
        errorText = nil
        isLoading = true
        Task {
            do {
                try await tunnel.refreshProxies()
            } catch {
                errorText = "读取代理组失败：\(error.localizedDescription)"
            }
            isLoading = false
        }
    }

    private func select(group: ProxyGroup, node: ProxyNode) {
        errorText = nil
        // 离线（或在线回读为空、看的是本地列表）：只记预选，
        // 不发核心命令、不假装已切换。
        guard usingOnline else {
            settings.rememberSelection(group: group.name, name: node.name)
            return
        }
        switchingKey = "\(group.name)\u{1F}\(node.name)"
        Task {
            do {
                try await tunnel.selectNode(group: group.name, name: node.name)
                settings.rememberSelection(group: group.name, name: node.name)
            } catch {
                errorText = "切换失败：\(error.localizedDescription)"
            }
            switchingKey = nil
        }
    }

    private func testGroup(_ group: ProxyGroup) {
        errorText = nil
        testingKey = group.name
        Task {
            do {
                let results = try await tunnel.testDelay(
                    group: group.name, url: settings.delayTestURL
                )
                if results.isEmpty {
                    errorText = "「\(group.name)」测速没有返回结果"
                }
            } catch {
                errorText = "测速失败：\(error.localizedDescription)"
            }
            testingKey = nil
        }
    }

    private func testAll() {
        errorText = nil
        testingKey = "__all__"
        Task {
            do {
                let results = try await tunnel.testDelay(url: settings.delayTestURL)
                if results.isEmpty {
                    errorText = "全部测速没有返回结果"
                }
            } catch {
                errorText = "测速失败：\(error.localizedDescription)"
            }
            testingKey = nil
        }
    }
}
