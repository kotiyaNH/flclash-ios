import SwiftUI

struct ProxiesView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var switchingKey: String?
    @State private var searchText = ""

    var body: some View {
        PageScaffold(title: "代理") {
            if !tunnel.isConnected {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("隧道未连接")
                            .font(.headline)
                        Text("代理组和节点来自运行中的核心，先在首页开启，再回来切换节点。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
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
                HStack {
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
                    .foregroundStyle(.red)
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
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(group.name)
                        .font(.headline)
                    if let type = group.type {
                        Text(type)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let now = group.now {
                        Text(now)
                            .font(.callout.bold())
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                    }
                }

                if !group.isSelectable {
                    Text("这一组由核心自动选择，不能手动切换。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(group.nodes) { node in
                    nodeRow(group: group, node: node)
                }
            }
        }
    }

    private func nodeRow(group: ProxyGroup, node: ProxyNode) -> some View {
        let isCurrent = group.now == node.name
        let key = "\(group.name)\u{1F}\(node.name)"
        return Button {
            select(group: group, node: node)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isCurrent ? Theme.accent : Color.secondary)
                Text(node.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let type = node.type {
                    Text(type)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if switchingKey == key {
                    ProgressView()
                } else if let delay = node.delay {
                    Text("\(delay) ms")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 4)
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
            } catch {
                errorText = "切换失败：\(error.localizedDescription)"
            }
            switchingKey = nil
        }
    }
}
