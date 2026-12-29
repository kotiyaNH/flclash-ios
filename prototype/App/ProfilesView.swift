import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProfilesView: View {
    private static let allBusyID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var tunnel: TunnelManager
    @EnvironmentObject private var settings: AppSettings

    @State private var showingImport = false
    @State private var errorText: String?
    @State private var busyID: UUID?
    /// 连接中切换配置时待确认的目标。
    @State private var pendingSwitch: Profile?
    @State private var renaming: Profile?
    @State private var renameText = ""
    /// 复制诊断等一次性成功提示（与 errorText 分开，不用红色吓人）。
    @State private var noticeText: String?

    var body: some View {
        PageScaffold(title: "配置") {
            HStack(spacing: 16) {
                if profiles.profiles.contains(where: { $0.sourceURL != nil }) {
                    Button {
                        refreshAll()
                    } label: {
                        if busyID == Self.allBusyID {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(busyID != nil)
                    .accessibilityLabel("更新全部订阅")
                }
                Button {
                    showingImport = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("导入配置")
            }
        } content: {
            if profiles.profiles.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("还没有配置")
                            .font(.headline)
                        Text("导入订阅链接、粘贴 YAML，或从文件导入一份 Clash 配置，之后在首页开启。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(profiles.profiles) { profile in
                    profileCard(profile)
                }
            }

            Button {
                showingImport = true
            } label: {
                Label("导入配置", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            if let noticeText {
                Text(noticeText)
                    .font(.callout)
                    .foregroundStyle(Theme.primary)
            }
            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
            }
        }
        .sheet(isPresented: $showingImport) {
            ImportView()
                .environmentObject(profiles)
        }
        .confirmationDialog(
            "隧道正在运行",
            isPresented: Binding(
                get: { pendingSwitch != nil },
                set: { if !$0 { pendingSwitch = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("切换并重新开启") {
                if let target = pendingSwitch {
                    switchAndRestart(to: target)
                }
                pendingSwitch = nil
            }
            Button("只切换，下次开启生效") {
                if let target = pendingSwitch {
                    profiles.select(target)
                }
                pendingSwitch = nil
            }
            Button("取消", role: .cancel) { pendingSwitch = nil }
        } message: {
            Text("换配置要重启隧道才会生效，重启期间网络会短暂中断。")
        }
        .alert("重命名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("保存") {
                if let target = renaming {
                    profiles.rename(target, to: renameText)
                }
                renaming = nil
            }
            Button("取消", role: .cancel) { renaming = nil }
        }
    }

    private func profileCard(_ profile: Profile) -> some View {
        let isSelected = profiles.selectedID == profile.id
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(profile.name)
                        .font(.headline)
                    if isSelected {
                        Text("当前")
                            .font(.caption.bold())
                            .foregroundStyle(Theme.primary)
                    }
                    Spacer()
                    if busyID == profile.id {
                        ProgressView()
                    }
                }
                Text(profile.sourceURL != nil ? "订阅配置" : "手动导入")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                reportLine(profile)
                subscriptionInfo(profile)
                Text("更新于 \(profile.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    if !isSelected {
                        Button("使用这份") { use(profile) }
                            .buttonStyle(.bordered)
                    }
                    if profile.sourceURL != nil {
                        Button("更新订阅") { refresh(profile) }
                            .buttonStyle(.bordered)
                            .disabled(busyID != nil)
                    }
                    Menu {
                        Button("重命名") {
                            renameText = profile.name
                            renaming = profile
                        }
                        if let report = profile.report {
                            Button("复制诊断") {
                                UIPasteboard.general.string = report.diagnosticText
                                errorText = nil
                                noticeText = "「\(profile.name)」的诊断已复制，"
                                    + "粘贴出来就能看预检细节"
                            }
                        } else {
                            Button("复制诊断（未能预检）") {}
                                .disabled(true)
                        }
                        Button("删除", role: .destructive) {
                            profiles.delete(profile)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(isSelected ? Theme.primary : Color.clear, lineWidth: 1.5)
        )
    }

    /// 预检摘要：有跳过项时警示色；没预检成功明说，不假装查过。
    @ViewBuilder
    private func reportLine(_ profile: Profile) -> some View {
        if let report = profile.report {
            Text(report.summary)
                .font(.caption)
                .foregroundStyle(report.skippedCount > 0
                                 ? Color.orange : Color.secondary)
        } else {
            Text("未能预检（开启时将按原文尝试）")
                .font(.caption)
                .foregroundStyle(Color.orange)
        }
    }

    private func use(_ profile: Profile) {
        errorText = nil
        if tunnel.isConnected || tunnel.isTransitioning {
            pendingSwitch = profile
        } else {
            profiles.select(profile)
        }
    }

    private func switchAndRestart(to profile: Profile) {
        profiles.select(profile)
        Task {
            do {
                // 开启走预处理副本（剔不兼容内容），预选按可用名单修剪，
                // 免得把已剔除的节点选择塞给核心。预处理回退原文时
                // usableNames 为空，此时保留原预选让核心按原文试。
                let sanitized = try profiles.sanitizedYAML(for: profile)
                let selections = sanitized.usableNames.isEmpty
                    ? settings.selectedProxies
                    : settings.selectedProxies.filter {
                        sanitized.usableNames.contains($0.value)
                    }
                await tunnel.restart(
                    profileName: profile.name, yaml: sanitized.yaml,
                    mode: settings.mode,
                    selectedProxies: selections,
                    settings: settings.coreSettingsPayload,
                    onDemand: settings.onDemand
                )
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func refresh(_ profile: Profile) {
        errorText = nil
        busyID = profile.id
        Task {
            do {
                try await profiles.refresh(profile)
                if tunnel.isConnected, profiles.selectedID == profile.id {
                    errorText = "订阅已更新。隧道里跑的还是旧内容，重新开启后生效。"
                }
            } catch {
                errorText = error.localizedDescription
            }
            busyID = nil
        }
    }

    /// 订阅流量/到期（subscription-userinfo），没有就不显示，不编造。
    @ViewBuilder
    private func subscriptionInfo(_ profile: Profile) -> some View {
        if let used = profile.usedBytes, let total = profile.totalBytes, total > 0 {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(Double(used) / Double(total), 1))
                    .tint(Theme.primary)
                Text("已用 \(Format.bytes(used)) / \(Format.bytes(total))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        if let expire = profile.expireAt, expire > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(expire))
            Text(date < Date()
                 ? "已于 \(date.formatted(date: .abbreviated, time: .omitted)) 到期"
                 : "到期 \(date.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption)
                .foregroundStyle(date < Date() ? Theme.error : Color.secondary)
        }
    }

    private func refreshAll() {
        errorText = nil
        busyID = Self.allBusyID
        Task {
            let failures = await profiles.refreshAll()
            if failures.isEmpty {
                if tunnel.isConnected {
                    errorText = "全部订阅已更新。隧道里跑的还是旧内容，重新开启后生效。"
                }
            } else {
                errorText = "部分订阅更新失败：\n" + failures.joined(separator: "\n")
            }
            busyID = nil
        }
    }
}

// MARK: - 导入（订阅 URL / 粘贴 YAML / 文件）

struct ImportView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.dismiss) private var dismiss

    private enum Mode: String, CaseIterable {
        case url = "订阅链接"
        case paste = "粘贴 YAML"
        case file = "文件"
    }

    @State private var mode: Mode = .url
    @State private var name = ""
    @State private var urlText = ""
    @State private var pasteText = ""
    @State private var showingFilePicker = false
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("导入方式", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if mode != .file {
                        TextField("名称（可不填）", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    switch mode {
                    case .url:
                        TextField("订阅链接 https://…", text: $urlText)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("链接只存在本机，用来下载和更新这份配置。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .paste:
                        TextEditor(text: $pasteText)
                            .font(.system(.callout, design: .monospaced))
                            .frame(minHeight: 220)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Theme.outlineVariant, lineWidth: 1)
                            )
                    case .file:
                        Text("从「文件」里选一份 .yaml / .yml 配置导入。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("选择文件") { showingFilePicker = true }
                            .buttonStyle(.bordered)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.callout)
                            .foregroundStyle(Theme.error)
                    }

                    if mode != .file {
                        Button {
                            submit()
                        } label: {
                            if isWorking {
                                ProgressView().frame(maxWidth: .infinity)
                            } else {
                                Text("导入").frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(isWorking)
                    }
                }
                .padding(24)
            }
            .background(Theme.background)
            .navigationTitle("导入配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingFilePicker,
                allowedContentTypes: importTypes,
                allowsMultipleSelection: false
            ) { result in
                handleFile(result)
            }
        }
    }

    private var importTypes: [UTType] {
        var types: [UTType] = [.plainText, .data]
        if let yaml = UTType(filenameExtension: "yaml") { types.append(yaml) }
        if let yml = UTType(filenameExtension: "yml") { types.append(yml) }
        return types
    }

    private func submit() {
        errorText = nil
        isWorking = true
        Task {
            do {
                switch mode {
                case .url:
                    let profile = try await profiles.importFromURL(urlText, name: name)
                    profiles.select(profile)
                case .paste:
                    let profile = try profiles.importFromText(pasteText, name: name)
                    profiles.select(profile)
                case .file:
                    break
                }
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        errorText = nil
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let profile = try profiles.importFromFile(url)
                profiles.select(profile)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        case .failure(let error):
            errorText = "选文件失败：\(error.localizedDescription)"
        }
    }
}
