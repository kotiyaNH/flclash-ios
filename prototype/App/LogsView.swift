import SwiftUI

struct LogsView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var autoRefresh = true

    var body: some View {
        PageScaffold(title: "日志") {
            HStack(spacing: 12) {
                Toggle("自动刷新", isOn: $autoRefresh)
                    .fixedSize()
                Spacer()
                Button {
                    load()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!tunnel.isConnected || isLoading)
            }

            if !tunnel.isConnected {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("隧道未连接")
                            .font(.headline)
                        Text("日志来自运行中的核心，先在首页开启。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if tunnel.logs.isEmpty {
                Card {
                    Text(isLoading ? "正在读取日志…" : "核心还没有输出日志。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                Card {
                    // 新日志在下，默认滚到底；行数已在 TunnelManager 截到最近 500 行。
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(tunnel.logs.enumerated()), id: \.offset) { index, line in
                                    Text(line)
                                        .font(.system(.caption, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(index)
                                }
                            }
                        }
                        .frame(minHeight: 320, maxHeight: 520)
                        .onChange(of: tunnel.logs.count) { _, count in
                            if count > 0 {
                                proxy.scrollTo(count - 1, anchor: .bottom)
                            }
                        }
                        .onAppear {
                            if !tunnel.logs.isEmpty {
                                proxy.scrollTo(tunnel.logs.count - 1, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .task(id: autoRefresh) {
            // 自动刷新只在本页可见且开关打开时跑，离开页面自动取消。
            guard autoRefresh else { return }
            while !Task.isCancelled {
                if tunnel.isConnected {
                    await loadAsync()
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .onChange(of: tunnel.isConnected) { _, connected in
            if connected {
                load()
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
            try await tunnel.refreshLogs()
            errorText = nil
        } catch {
            errorText = "读取日志失败：\(error.localizedDescription)"
        }
        isLoading = false
    }
}
