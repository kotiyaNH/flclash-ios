import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var tunnel: TunnelManager

    @State private var showingImport = false
    @State private var errorText: String?
    @State private var busyID: UUID?
    /// 连接中切换配置时待确认的目标。
    @State private var pendingSwitch: Profile?
    @State private var renaming: Profile?
    @State private var renameText = ""

    var body: some View {
        PageScaffold(title: "配置") {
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

            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundStyle(.red)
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
                            .foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    if busyID == profile.id {
                        ProgressView()
                    }
                }
                Text(profile.sourceURL != nil ? "订阅配置" : "手动导入")
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isSelected ? Theme.accent : Color.clear, lineWidth: 1.5)
        )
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
                let yaml = try profiles.yaml(for: profile)
                await tunnel.restart(profileName: profile.name, yaml: yaml)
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
                                    .stroke(Theme.border, lineWidth: 1)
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
                            .foregroundStyle(.red)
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
                    try await profiles.importFromURL(urlText, name: name)
                case .paste:
                    try profiles.importFromText(pasteText, name: name)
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
                try profiles.importFromFile(url)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        case .failure(let error):
            errorText = "选文件失败：\(error.localizedDescription)"
        }
    }
}
