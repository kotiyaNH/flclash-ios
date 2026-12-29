import SwiftUI

/// 设置（原版工具-设置核心可控项）：外观、IPv6、嗅探、局域网共享、
/// 统一延迟、TCP 并发、日志级别、按需连接、延迟测试地址。
/// 隧道运行时改核心项经 settings 命令热应用，扩展回错则回滚开关并明说；
/// 未运行时只保存预选，开启时经 providerConfiguration 带入。
struct SettingsView: View {
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var settings: AppSettings
    @State private var errorText: String?
    @State private var noticeText: String?

    private let logLevels: [(value: String, title: String)] = [
        ("silent", "静默"), ("error", "错误"), ("warning", "警告"),
        ("info", "信息"), ("debug", "调试"),
    ]

    var body: some View {
        Form {
            if let errorText {
                Section {
                    Text(errorText)
                        .font(.callout)
                        .foregroundStyle(Theme.error)
                }
            }
            if let noticeText {
                Section {
                    Text(noticeText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section("外观") {
                Picker("深浅色", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }

            Section {
                Toggle("IPv6", isOn: coreBinding(\.ipv6))
                Toggle("域名嗅探", isOn: coreBinding(\.sniffing))
                Toggle("局域网共享", isOn: coreBinding(\.allowLan))
                Toggle("统一延迟", isOn: coreBinding(\.unifiedDelay))
                Toggle("TCP 并发", isOn: coreBinding(\.tcpConcurrent))
                Picker("日志级别", selection: logLevelBinding) {
                    ForEach(logLevels, id: \.value) { level in
                        Text(level.title).tag(level.value)
                    }
                }
            } header: {
                Text("核心")
            } footer: {
                Text(tunnel.isConnected
                     ? "修改立即热应用到运行中的核心；局域网共享在 iOS 上受系统限制，以核心实际回执为准。"
                     : "隧道未运行，修改先保存为预选，开启时带入核心。")
            }

            Section {
                Toggle("按需连接", isOn: onDemandBinding)
            } header: {
                Text("隧道")
            } footer: {
                Text("开启后系统会在需要时自动拉起隧道；关闭后只手动开启。")
            }

            Section("延迟测试") {
                TextField("测试地址", text: $settings.delayTestURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("预选") {
                LabeledContent("预选模式", value: settings.mode.title)
                LabeledContent(
                    "预选节点",
                    value: settings.selectedProxies.isEmpty
                        ? "无" : "\(settings.selectedProxies.count) 组"
                )
                Button("清除预选节点", role: .destructive) {
                    settings.selectedProxies = [:]
                    noticeText = tunnel.isConnected
                        ? "已清除预选记录；当前核心里的选择不变，下次开启不再带入。"
                        : "已清除预选节点。"
                }
                .disabled(settings.selectedProxies.isEmpty)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 核心开关绑定：先落预选，运行时再热应用，失败回滚。
    private func coreBinding(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                let oldValue = settings[keyPath: keyPath]
                settings[keyPath: keyPath] = newValue
                applyCoreSettings(revert: { settings[keyPath: keyPath] = oldValue })
            }
        )
    }

    private var logLevelBinding: Binding<String> {
        Binding(
            get: { settings.logLevel },
            set: { newValue in
                let oldValue = settings.logLevel
                settings.logLevel = newValue
                applyCoreSettings(revert: { settings.logLevel = oldValue })
            }
        )
    }

    private var onDemandBinding: Binding<Bool> {
        Binding(
            get: { settings.onDemand },
            set: { newValue in
                settings.onDemand = newValue
                Task { await tunnel.applyOnDemand(newValue) }
            }
        )
    }

    private func applyCoreSettings(revert: @escaping () -> Void) {
        errorText = nil
        guard tunnel.isConnected else {
            noticeText = "已保存为预选，开启隧道时带入核心。"
            return
        }
        noticeText = nil
        let payload = settings.coreSettingsPayload
        Task {
            do {
                try await tunnel.applySettings(payload)
                noticeText = "已热应用到核心。"
            } catch {
                revert()
                errorText = "热应用失败，已回滚：\(error.localizedDescription)"
            }
        }
    }
}
