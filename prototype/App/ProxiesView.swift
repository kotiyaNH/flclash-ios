import SwiftUI

/// 代理页（原版）：代理组卡片可折叠，节点两列网格，
/// 延迟色阶绿<100/黄<300/红、超时灰，选中态 primaryContainer。
/// 隧道未运行时只展示已预选并明确提示需先开启，不假装可测速/切换。
struct ProxiesView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var settings: AppSettings
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var switchingKey: String?
    @State private var testingKey: String?
    @State private var searchText = ""
    @State private var collapsed: Set<String> = []

    var body: some View {
        PageScaffold(title: "代理") {
            if tunnel.isConnected {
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
            if !tunnel.isConnected {
                offlineCard
            } else if tunnel.proxyGroups.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(isLoading ? "正在读取代理组…" : "还没有读到代理组")
                            .font(.headline)
                        Button("重新读取") { load() }
                            .buttonStyle(.bordered)
                            .disabled(isLoading)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    TextField("搜索组或节点", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    Button {
                        load()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("重新读取代理组")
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

    private var offlineCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("隧道未连接")
                    .font(.headline)
                Text("代理组和节点来自运行中的核心。先在首页开启，"
                     + "再回来切换节点和测速。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if settings.selectedProxies.isEmpty {
                    Text("还没有预选节点，开启后在组里点选即可，"
                         + "选择会被记住并在下次开启时带入。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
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
        guard !query.isEmpty else { return tunnel.proxyGroups }
        return tunnel.proxyGroups.compactMap { group in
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
                            if let type = group.type {
                                TagChip(text: type)
                            }
                        }
                        Text(group.now ?? "未选择")
                            .font(.caption)
                            .foregroundStyle(Theme.primary)
                            .lineLimit(1)
                    }
                    Spacer()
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
                    if !group.isSelectable {
                        Text("这一组由核心自动选择，不能手动切换。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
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
                    if let type = node.type {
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
