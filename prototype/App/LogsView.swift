import SwiftUI
import UIKit

/// 日志（原版工具-日志）：级别筛选、搜索、自动刷新、复制、清空本地视图。
/// 未连接不整页替换：顶部横幅说明状态，下面照常显示启动日志段
/// （本次/上次）与已缓存核心日志，失败时证据就在这一页。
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
                .disabled(!canRefresh || isLoading)
                .accessibilityLabel("刷新日志")
            }

            if !tunnel.isConnected {
                // 横幅只占一小块，下面的启动日志/缓存日志照常显示。
                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tunnel.status == .connecting
                             ? "连接中，正在等扩展启动日志…"
                             : "隧道未连接")
                            .font(.headline)
                        if let failure = tunnel.lastFailure {
                            Text("上次失败：\(failure.stageTitle)")
                                .font(.callout)
                                .foregroundStyle(Theme.error)
                                .textSelection(.enabled)
                        }
                        Text("下方是启动日志与已缓存的核心日志；"
                             + "实时日志需先在首页开启。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Card(padding: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            if !filteredStartupLogs.isEmpty {
                                sectionTitle(tunnel.startupLogsTitle)
                                ForEach(
                                    Array(filteredStartupLogs.enumerated()),
                                    id: \.offset
                                ) { _, line in
                                    startupLine(line)
                                }
                            }
                            sectionTitle(tunnel.isConnected
                                         ? "核心日志"
                                         : "核心日志（已缓存）")
                            if filtered.isEmpty {
                                Text(emptyCoreText)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 4)
                            } else {
                                ForEach(filtered) { entry in
                                    logLine(entry)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .onChange(of: filtered.count) { _, _ in
                        if tunnel.isConnected, let last = filtered.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                    .onAppear {
                        if tunnel.isConnected, let last = filtered.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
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
                        UIPasteboard.general.string = copyText
                    } label: {
                        Label("复制当前日志", systemImage: "doc.on.doc")
                    }
                    .disabled(filtered.isEmpty
                              && filteredStartupLogs.isEmpty)
                    Button(role: .destructive) {
                        tunnel.clearLogsLocally()
                    } label: {
                        Label("清空本地视图", systemImage: "trash")
                    }
                    .disabled(tunnel.logs.isEmpty
                              && tunnel.startupLogs.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task(id: autoRefresh) {
            guard autoRefresh else { return }
            while !Task.isCancelled {
                if canRefresh {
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

    /// connected 可拉实时日志；connecting 可拉启动日志。
    private var canRefresh: Bool {
        tunnel.isConnected || tunnel.status == .connecting
            || tunnel.status == .reasserting
    }

    private var emptyCoreText: String {
        if isLoading { return "正在读取日志…" }
        if !tunnel.logs.isEmpty { return "没有符合条件的核心日志。" }
        return tunnel.isConnected
            ? "核心暂未输出日志。"
            : "暂无已缓存的核心日志。"
    }

    private var copyText: String {
        var parts: [String] = []
        if !filteredStartupLogs.isEmpty {
            parts.append(tunnel.startupLogsTitle + "：\n"
                         + filteredStartupLogs.joined(separator: "\n"))
        }
        if !filtered.isEmpty {
            parts.append("核心日志：\n"
                         + filtered.map { $0.line }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.bold())
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    private func startupLine(_ line: String) -> some View {
        Text(line)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 启动日志只受搜索过滤，不受级别筛选（无级别字段）。
    private var filteredStartupLogs: [String] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return tunnel.startupLogs }
        return tunnel.startupLogs.filter {
            $0.localizedCaseInsensitiveContains(query)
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
        guard canRefresh, !isLoading else { return }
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
