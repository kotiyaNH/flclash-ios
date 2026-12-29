import Combine
import Foundation

/// 一份配置（订阅或手动导入的 YAML）。
/// YAML 正文存主 App 沙盒文件，元数据存 index.json，当前选择存 UserDefaults。
/// 不依赖 App Group（真机实测不可用）；开启隧道时把 YAML 经
/// NETunnelProviderProtocol.providerConfiguration 传给扩展。
struct Profile: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    /// 订阅地址；粘贴/文件导入为 nil。仅存本机沙盒，不外传。
    var sourceURL: String?
    var updatedAt: Date
    /// 沙盒内 YAML 文件名（<uuid>.yaml）
    var fileName: String
    /// 订阅流量信息（subscription-userinfo 响应头解析），无则 nil。
    /// 旧版 index.json 没有这些键，可选字段解码兼容。
    var uploadBytes: Int64?
    var downloadBytes: Int64?
    var totalBytes: Int64?
    /// 到期时间（Unix 秒）。
    var expireAt: Int64?
    /// 导入/更新时 ConfigSanitizer 预检报告（节点数/跳过数/诊断文本）。
    /// 旧版 index.json 没有这个键、或预检解析失败时为 nil，
    /// 界面显示「未能预检」，开启时按原文尝试，不假装检查过。
    var report: ConfigReport?

    var usedBytes: Int64? {
        guard uploadBytes != nil || downloadBytes != nil else { return nil }
        return (uploadBytes ?? 0) + (downloadBytes ?? 0)
    }

    // report 是预检缓存、不是配置身份，故手动比较其余字段。
    static func == (lhs: Profile, rhs: Profile) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name
            && lhs.sourceURL == rhs.sourceURL
            && lhs.updatedAt == rhs.updatedAt
            && lhs.fileName == rhs.fileName
            && lhs.uploadBytes == rhs.uploadBytes
            && lhs.downloadBytes == rhs.downloadBytes
            && lhs.totalBytes == rhs.totalBytes
            && lhs.expireAt == rhs.expireAt
    }
}

enum ProfileError: LocalizedError {
    case emptyContent
    case notYAML
    case badURL
    case downloadFailed(String)
    case fileMissing
    case noUsableProxy

    var errorDescription: String? {
        switch self {
        case .emptyContent:
            return "内容是空的，没有可保存的配置"
        case .notYAML:
            return "这不像 Clash 配置（没找到 YAML 的键值结构），请检查内容"
        case .badURL:
            return "订阅地址格式不对，请检查后重试"
        case .downloadFailed(let reason):
            return "下载订阅失败：\(reason)"
        case .fileMissing:
            return "配置正文文件丢失，请重新导入"
        case .noUsableProxy:
            return "这份配置里没有找到任何代理节点，也没有 proxy-provider，"
                + "导入了也开不起来。请检查订阅链接/内容是否完整，"
                + "或是不是下到了错误页面"
        }
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var selectedID: UUID?
    /// 当前配置在本地解析出的代理组（隧道未连接时代理页展示/预选用）。
    @Published private(set) var localGroups: [ProxyGroup] = []
    /// 本地解析警告（锚点展开不了、provider 节点拿不到、重名等），
    /// 代理页横幅展示，不假装列表完整。
    @Published private(set) var localParseWarnings: [String] = []

    private static let selectedKey = "flclash.selectedProfileID"

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    var selected: Profile? {
        profiles.first { $0.id == selectedID }
    }

    init() {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0]
        directory = support.appendingPathComponent("FlClash/Profiles", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        loadIndex()
        if let raw = UserDefaults.standard.string(forKey: Self.selectedKey) {
            selectedID = UUID(uuidString: raw)
        }
        // 选中项已被删/不存在时回落到第一份，避免悬空选择。
        if selected == nil {
            selectedID = profiles.first?.id
        }
        reloadLocalCatalog()
    }

    // MARK: - 导入

    /// 从订阅 URL 下载 YAML 并保存。name 为空时用域名作默认名。
    @discardableResult
    func importFromURL(_ urlString: String, name: String) async throws -> Profile {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw ProfileError.badURL
        }
        let result = try await download(url)
        let fallbackName = result.suggestedName ?? url.host ?? "订阅配置"
        return try save(
            yaml: result.yaml,
            name: name.trimmingCharacters(in: .whitespaces).isEmpty ? fallbackName : name,
            sourceURL: trimmed,
            info: result.info
        )
    }

    /// 粘贴 YAML 文本导入。
    @discardableResult
    func importFromText(_ text: String, name: String) throws -> Profile {
        let fallbackName = "手动配置 \(Self.dateStamp())"
        return try save(
            yaml: text,
            name: name.trimmingCharacters(in: .whitespaces).isEmpty ? fallbackName : name,
            sourceURL: nil
        )
    }

    /// 文件导入（调用方负责 security-scoped 访问）。
    @discardableResult
    func importFromFile(_ url: URL) throws -> Profile {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ProfileError.notYAML
        }
        let name = url.deletingPathExtension().lastPathComponent
        return try save(yaml: text, name: name.isEmpty ? "导入的配置" : name, sourceURL: nil)
    }

    /// 重新下载订阅，覆盖正文（保持 id 与选择不变）。
    func refresh(_ profile: Profile) async throws {
        guard let source = profile.sourceURL, let url = URL(string: source) else {
            throw ProfileError.badURL
        }
        let result = try await download(url)
        let yaml = Self.normalize(result.yaml)
        let report = try validate(yaml)
        try yaml.write(
            to: directory.appendingPathComponent(profile.fileName),
            atomically: true, encoding: .utf8
        )
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index].updatedAt = Date()
            profiles[index].report = report
            if let info = result.info {
                profiles[index].uploadBytes = info.upload
                profiles[index].downloadBytes = info.download
                profiles[index].totalBytes = info.total
                profiles[index].expireAt = info.expire
            }
            persistIndex()
        }
        reloadLocalCatalog()
    }

    /// 更新全部订阅；逐份独立成败，返回失败清单（名称+原因），不中断其余。
    func refreshAll() async -> [String] {
        var failures: [String] = []
        for profile in profiles where profile.sourceURL != nil {
            do {
                try await refresh(profile)
            } catch {
                failures.append("\(profile.name)：\(error.localizedDescription)")
            }
        }
        return failures
    }

    // MARK: - 管理

    func select(_ profile: Profile) {
        selectedID = profile.id
        UserDefaults.standard.set(profile.id.uuidString, forKey: Self.selectedKey)
        reloadLocalCatalog()
    }

    func rename(_ profile: Profile, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].name = trimmed
        persistIndex()
    }

    func delete(_ profile: Profile) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(profile.fileName)
        )
        profiles.removeAll { $0.id == profile.id }
        if selectedID == profile.id {
            selectedID = profiles.first?.id
            if let selectedID {
                UserDefaults.standard.set(selectedID.uuidString, forKey: Self.selectedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.selectedKey)
            }
        }
        persistIndex()
        reloadLocalCatalog()
    }

    /// 读取配置正文（开启隧道时传给扩展）。
    func yaml(for profile: Profile) throws -> String {
        let url = directory.appendingPathComponent(profile.fileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw ProfileError.fileMissing
        }
        return text
    }

    /// 开启隧道前预处理（一级清洗）：返回剔掉与 iOS 隧道冲突内容后的
    /// 配置副本与报告，调用方把 yaml 换成副本、selections 按
    /// usableNames（保留且受支持的节点名）修剪。aggressive 二级降级
    /// （删 provider/未知类型节点）不在主 App 预先做，留给扩展在
    /// apply 失败时重试，免得一上来就把 provider 节点全删掉。
    /// 处理后零可用节点且没有 provider 可加载（或整份解析不确定）时
    /// 回退原文——宁可让核心按原文试，也不能把空配置塞给它。
    /// 正文文件丢失仍抛 fileMissing，与 yaml(for:) 一致。
    func sanitizedYAML(for profile: Profile) throws -> SanitizedConfig {
        let original = try yaml(for: profile)
        let result = ConfigSanitizer.process(original, aggressive: false)
        if result.report.usableProxyCount == 0,
           result.report.providerCount == 0 {
            return SanitizedConfig(
                yaml: original,
                report: profile.report ?? result.report,
                usableNames: result.usableNames
            )
        }
        return result
    }

    /// 重读当前配置正文，刷新本地代理目录（代理页离线展示/预选）。
    /// init/select/save/refresh/delete 后都会调；无选中配置时清空。
    func reloadLocalCatalog() {
        guard let profile = selected else {
            localGroups = []
            localParseWarnings = []
            return
        }
        guard let text = try? yaml(for: profile) else {
            localGroups = []
            localParseWarnings = ["当前配置正文文件丢失，请重新导入"]
            return
        }
        let parsed = LocalProxyCatalog.parse(yaml: text)
        localGroups = parsed.groups
        var warnings = parsed.warnings
        if let report = profile.report, report.skippedCount > 0 {
            warnings.insert(
                "预检：开启时将跳过 \(report.skippedCount) 项不兼容内容"
                    + "（详见配置页「复制诊断」）",
                at: 0
            )
        }
        localParseWarnings = warnings
    }

    // MARK: - 内部

    private func save(yaml rawYAML: String, name: String, sourceURL: String?, info: SubscriptionInfo? = nil) throws -> Profile {
        let yaml = Self.normalize(rawYAML)
        let report = try validate(yaml)
        let id = UUID()
        let fileName = "\(id.uuidString).yaml"
        try yaml.write(
            to: directory.appendingPathComponent(fileName),
            atomically: true, encoding: .utf8
        )
        let profile = Profile(
            id: id, name: name.trimmingCharacters(in: .whitespaces), sourceURL: sourceURL,
            updatedAt: Date(), fileName: fileName,
            uploadBytes: info?.upload, downloadBytes: info?.download,
            totalBytes: info?.total, expireAt: info?.expire,
            report: report
        )
        profiles.append(profile)
        persistIndex()
        // 第一份配置自动选中，少一步操作。
        if selectedID == nil {
            select(profile)
        }
        reloadLocalCatalog()
        return profile
    }

    /// 部分订阅服务返回 base64 编码的配置而非明文 YAML，识别后解码。
    /// 已是 YAML（含键值行）时原样返回，不误伤正文里恰好含 base64 的配置。
    private static func normalize(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeYAML = trimmed.split(separator: "\n").contains {
            $0.contains(":") && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
        }
        guard !looksLikeYAML else { return text }
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 16,
              let data = Data(base64Encoded: compact),
              let decoded = String(data: data, encoding: .utf8),
              decoded.contains(":") else {
            return text
        }
        return decoded
    }

    /// 导入校验：先挡空内容/HTML 错误页/非 YAML，再用 ConfigSanitizer
    /// 预检并返回报告（存进 Profile，配置卡展示 summary）。
    /// 整份解析不确定（一个顶层键都没读到）不拦导入，返回 nil
    /// （report=nil，界面明说未能预检）；
    /// 只有确凿查出零节点且零 provider 时才拒绝导入并说明原因，
    /// 免得导入一份开不起来的空配置还以为成功。真正的配置合法性
    /// 仍由核心在扩展里判定，核心报错经隧道状态/日志回显。
    private func validate(_ yaml: String) throws -> ConfigReport? {
        let trimmed = yaml.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProfileError.emptyContent }
        // 订阅链接填错时常下到 HTML 错误页，先挡掉。
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            throw ProfileError.notYAML
        }
        let hasKeyValue = trimmed.split(separator: "\n").contains { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return !text.hasPrefix("#") && text.contains(":")
        }
        guard hasKeyValue else { throw ProfileError.notYAML }
        let result = ConfigSanitizer.process(yaml, aggressive: false)
        // 一个顶层键都没读到 = 解析不确定（纯 flow 文档等），
        // 不凭零计数拒绝导入，report 记 nil 明说未能预检。
        guard !result.report.topLevelKeys.isEmpty else {
            return nil
        }
        if result.report.proxyCount == 0,
           result.report.providerCount == 0 {
            throw ProfileError.noUsableProxy
        }
        return result.report
    }

    /// 下载订阅：带 Clash 系 UA（部分服务按 UA 下发格式），
    /// 解析 subscription-userinfo（流量/到期）与 Content-Disposition 文件名。
    private func download(_ url: URL) async throws -> DownloadResult {
        var request = URLRequest(url: url)
        request.setValue("FlClash-iOS/1.0 clash.meta", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            var info: SubscriptionInfo?
            var suggestedName: String?
            if let http = response as? HTTPURLResponse {
                if !(200..<300).contains(http.statusCode) {
                    throw ProfileError.downloadFailed("服务器返回 HTTP \(http.statusCode)")
                }
                if let header = http.value(forHTTPHeaderField: "subscription-userinfo") {
                    info = SubscriptionInfo.parse(header)
                }
                if let disposition = http.value(forHTTPHeaderField: "Content-Disposition") {
                    suggestedName = Self.fileName(fromContentDisposition: disposition)
                }
            }
            guard let text = String(data: data, encoding: .utf8) else {
                throw ProfileError.notYAML
            }
            return DownloadResult(yaml: text, info: info, suggestedName: suggestedName)
        } catch let error as ProfileError {
            throw error
        } catch {
            throw ProfileError.downloadFailed(error.localizedDescription)
        }
    }

    private static func fileName(fromContentDisposition value: String) -> String? {
        // 形如 attachment; filename="xxx.yaml" 或 filename*=UTF-8''xxx.yaml
        for part in value.split(separator: ";") {
            let item = part.trimmingCharacters(in: .whitespaces)
            if item.lowercased().hasPrefix("filename*=") {
                let raw = String(item.dropFirst("filename*=".count))
                let encoded = raw.split(separator: "'", maxSplits: 2).last.map(String.init) ?? raw
                if let decoded = encoded.removingPercentEncoding {
                    return Self.cleanProfileName(decoded)
                }
            }
            if item.lowercased().hasPrefix("filename=") {
                let raw = String(item.dropFirst("filename=".count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                return Self.cleanProfileName(raw)
            }
        }
        return nil
    }

    private static func cleanProfileName(_ raw: String) -> String? {
        var name = raw
        for ext in [".yaml", ".yml"] where name.lowercased().hasSuffix(ext) {
            name = String(name.dropLast(ext.count))
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Profile].self, from: data) else {
            return
        }
        // 正文文件已丢失的条目不展示，避免点了才报错。
        profiles = decoded.filter {
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent($0.fileName).path
            )
        }
    }

    private func persistIndex() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static func dateStamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: Date())
    }
}

/// subscription-userinfo 响应头：upload=..; download=..; total=..; expire=..
struct SubscriptionInfo {
    var upload: Int64?
    var download: Int64?
    var total: Int64?
    var expire: Int64?

    static func parse(_ header: String) -> SubscriptionInfo? {
        var info = SubscriptionInfo()
        var found = false
        for part in header.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = Int64(pair[1].trimmingCharacters(in: .whitespaces))
            guard let value else { continue }
            switch key {
            case "upload": info.upload = value; found = true
            case "download": info.download = value; found = true
            case "total": info.total = value; found = true
            case "expire": info.expire = value; found = true
            default: break
            }
        }
        return found ? info : nil
    }
}

private struct DownloadResult {
    var yaml: String
    var info: SubscriptionInfo?
    var suggestedName: String?
}
