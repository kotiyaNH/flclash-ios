import SwiftUI

/// 连接列表（原版工具-连接）：目标、代理链、规则、上下行，
/// 可断开单个/全部。隧道未运行时明确提示，不显示假数据。
struct ConnectionsView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var closingID: String?
    @State private var searchText = ""
    @State private var autoRefresh = true

    var body: some View {
        Group {
            if !tunnel.isConnected {
                ScrollView {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("隧道未连接")
                                .font(.headline)
                            Text("连接列表来自运行中的核心，先在首页开启。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
            } else {
                List {
                    Section {
                        HStack {
                            Toggle("自动刷新", isOn: $autoRefresh)
                            Spacer()
                            Button("断开全部", role: .destructive) {
                                closeAll()
                            }
                            .disabled(tunnel.connections.isEmpty || closingID != nil)
                        }
                    }
                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.callout)
                                .foregroundStyle(Theme.error)
                        }
                    }
                    Section("活动连接 \(filtered.count)") {
                        if filtered.isEmpty {
                            Text(isLoading ? "正在读取…" : "暂无活动连接")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(filtered) { connection in
                            connectionRow(connection)
                        }
                    }
                }
                .searchable(text: $searchText, prompt: "搜索目标或代理链")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("连接")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!tunnel.isConnected || isLoading)
                .accessibilityLabel("刷新连接")
            }
        }
        .task(id: autoRefresh) {
            guard autoRefresh else { return }
            while !Task.isCancelled {
                if tunnel.isConnected {
                    await loadAsync()
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private var filtered: [ConnectionInfo] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return tunnel.connections }
        return tunnel.connections.filter { connection in
            connection.host.localizedCaseInsensitiveContains(query)
                || connection.chains.contains {
                    $0.localizedCaseInsensitiveContains(query)
                }
        }
    }

    private func connectionRow(_ connection: ConnectionInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(connection.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let network = connection.network {
                        TagChip(text: network.uppercased())
                    }
                    if let type = connection.type {
                        TagChip(text: type)
                    }
                    if let chain = connection.chains.first {
                        Text(chain)
                            .font(.caption)
                            .foregroundStyle(Theme.primary)
                            .lineLimit(1)
                    }
                }
                if let rule = connection.rule {
                    Text("规则 \(rule)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("↑ \(Format.bytes(connection.upload))  ↓ \(Format.bytes(connection.download))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                close(connection)
            } label: {
                if closingID == connection.id {
                    ProgressView()
                } else {
                    Image(systemName: "xmark.circle")
                }
            }
            .disabled(closingID != nil)
            .accessibilityLabel("断开 \(connection.title)")
        }
        .swipeActions(edge: .trailing) {
            Button("断开", role: .destructive) {
                close(connection)
            }
        }
    }

    private func load() {
        Task { await loadAsync() }
    }

    private func loadAsync() async {
        guard tunnel.isConnected, !isLoading else { return }
        isLoading = true
        do {
            try await tunnel.refreshConnections()
            errorText = nil
        } catch {
            errorText = "读取连接失败：\(error.localizedDescription)"
        }
        isLoading = false
    }

    private func close(_ connection: ConnectionInfo) {
        errorText = nil
        closingID = connection.id
        Task {
            do {
                try await tunnel.closeConnection(id: connection.id)
            } catch {
                errorText = "断开失败：\(error.localizedDescription)"
            }
            closingID = nil
        }
    }

    private func closeAll() {
        errorText = nil
        closingID = "__all__"
        Task {
            do {
                try await tunnel.closeAllConnections()
            } catch {
                errorText = "断开全部失败：\(error.localizedDescription)"
            }
            closingID = nil
        }
    }
}
