import SwiftUI
import UIKit

/// 日志（原版工具-日志）：级别筛选、搜索、自动刷新、复制、清空本地视图。
/// 日志来自运行中的核心；未连接时明确提示。
struct LogsView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @State private var errorText: String?
    @State private var isLoading = false
    @State private var autoRefresh = true
    @State private var searchText = ""
    @State private var levelFilter = "all"

    private let levels: [(value: String, title: String)] = [
        ("all", "全部"), ("error", "错误"), ("warning", "警告"),
        ("info", "信息"), ("debug", "调试"),
    ]

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Toggle("自动刷新", isOn: $autoRefresh)
                    .fixedSize()
                Spacer()
                Menu {
                    ForEach(levels, id: \.value) { level in
                        Button {
                            levelFilter = level.value
                        } label: {
                            if levelFilter == level.value {
                                Label(level.title, systemImage: "checkmark")
                            } else {
                                Text(level.title)
                            }
                        }
                    }
                } label: {
                    Label(
                        levels.first { $0.value == levelFilter }?.title ?? "全部",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!tunnel.isConnected || isLoading)
                .accessibilityLabel("刷新日志")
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
            } else if filtered.isEmpty {
                Card {
                    Text(isLoading ? "正在读取日志…" : "没有符合条件的日志。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(padding: 12) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(filtered) { entry in
                                    logLine(entry)
                                }
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .onChange(of: filtered.count) { _, _ in
                            if let last = filtered.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                        .onAppear {
                            if let last = filtered.last {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
            }
        }
        .padding(16)
        .background(Theme.background)
        .navigationTitle("日志")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索日志")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        UIPasteboard.general.string =
                            filtered.map { $0.line }.joined(separator: "\n")
                    } label: {
                        Label("复制当前日志", systemImage: "doc.on.doc")
                    }
                    .disabled(filtered.isEmpty)
                    Button(role: .destructive) {
                        tunnel.clearLogsLocally()
                    } label: {
                        Label("清空本地视图", systemImage: "trash")
                    }
                    .disabled(tunnel.logs.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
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
        .onChange(of: tunnel.isConnected) { _, connected in
            if connected {
                load()
            }
        }
    }

    private var filtered: [LogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return tunnel.logs.filter { entry in
            if levelFilter != "all" {
                let level = (entry.level ?? "").lowercased()
                // 核心可能回 warn 而非 warning，做等价处理；
                // 无级别的纯文本行只在「全部」下出现。
                let matches = level == levelFilter
                    || (levelFilter == "warning" && level == "warn")
                if !matches { return false }
            }
            if !query.isEmpty,
               !entry.line.localizedCaseInsensitiveContains(query) {
                return false
            }
            return true
        }
    }

    private func logLine(_ entry: LogEntry) -> some View {
        Text(entry.line)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(levelColor(entry.level))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(entry.id)
    }

    private func levelColor(_ level: String?) -> Color {
        switch (level ?? "").lowercased() {
        case "error", "fatal": return Theme.error
        case "warning", "warn": return Color(red: 0xB2 / 255, green: 0x6A / 255, blue: 0)
        default: return Color.primary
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
