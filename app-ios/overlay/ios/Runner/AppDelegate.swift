import AppIntents
import Darwin
import Flutter
import Network
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// App Intents run without a scene; they reach the tunnel through here.
  static weak var shared: AppDelegate?

  private let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"
  private let managerLock = NSLock()
  private var manager: NETunnelProviderManager?

  // Start/stop are serialized through this chain: a second call waits for
  // the first to reach its terminal NE status instead of racing
  // saveToPreferences/startVPNTunnel against stopVPNTunnel.
  private let tunnelLock = NSLock()
  private var tunnelTail: Task<Void, Never>?

  // install-config deep links (clash://, clashmeta://, flclash://), same
  // contract as Android LinkPlugin: links arriving before Dart calls
  // takeLinks are held, later ones are pushed as "link" calls.
  private var linkChannel: FlutterMethodChannel?
  private var pendingLinks: [String] = []
  private var linksTaken = false
  // The same link can be delivered twice (scene + app delegate, or a
  // cold-launch URL context repeated warm); importing twice would stack
  // two confirmation dialogs for one tap.
  private var lastLink: String?
  private var lastLinkAt = Date.distantPast

  // Host-side diagnostic log ring buffer: always readable via
  // "diagnosticLogs" even when the tunnel is disconnected/failed, so
  // NE status transitions, fetchLastDisconnectError, and start/stop
  // diagnostics always reach the Flutter Logs page.
  private let diagLock = NSLock()
  private var diagLogs: [[String: Any]] = []
  private var diagSeq: Int = 0
  private let diagLimit = 200
  private var statusObserver: NSObjectProtocol?
  private var startInProgress = false
  private var stopInProgress = false
  private var lastObservedStatus: NEVPNStatus?

  // Home-screen quick actions (long-press icon). Labels arrive from Dart
  // via initShortcuts (same payload Android uses); until then the static
  // Info.plist items apply. Types are shared with the plist step in
  // apply_overlay.py.
  static let shortcutToggleType = "flclash.shortcut.toggle"
  static let shortcutStartType = "flclash.shortcut.start"
  static let shortcutStopType = "flclash.shortcut.stop"
  private var shortcutLabels = ["toggle": "开启/关闭", "start": "开启", "stop": "关闭"]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self
    let launched = super.application(
      application, didFinishLaunchingWithOptions: launchOptions)
    // Cold launch from a quick action (non-scene path; the scene path is
    // SceneDelegate, patched in by apply_overlay.py).
    if let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
      handleShortcut(item)
    }
    refreshShortcuts()
    return launched
  }

  override func application(
    _ application: UIApplication,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    handleShortcut(shortcutItem)
    completionHandler(true)
  }

  /// Start/stop/toggle from a quick action, without Dart: stop goes
  /// through the same serialized path as the channel; start reuses the
  /// saved providerConfiguration (the last config Dart applied), exactly
  /// like toggling the VPN in system Settings. With no saved config
  /// there is nothing to start, so the launch itself is the result and
  /// the user lands in the app to pick a profile. Dart re-reads tunnel
  /// status on resume, so its UI converges with what happened here.
  func handleShortcut(_ item: UIApplicationShortcutItem) {
    let type = item.type
    Task { await self.performShortcut(type: type) }
  }

  /// Shared by quick actions and App Intents (Shortcuts/Siri/Spotlight).
  func performShortcut(type: String) async {
    switch type {
    case AppDelegate.shortcutStopType:
      _ = await stopTunnel()
    case AppDelegate.shortcutStartType:
      await startSavedTunnel()
    case AppDelegate.shortcutToggleType:
      if let manager = await loadManager(),
         manager.connection.status == .connected
           || manager.connection.status == .connecting
           || manager.connection.status == .reasserting {
        _ = await stopTunnel()
      } else {
        await startSavedTunnel()
      }
    default:
      break
    }
    refreshShortcuts()
  }

  func startSavedTunnel() async {
    await serialized {
      guard let manager = await self.loadManager(),
            let proto = manager.protocolConfiguration
              as? NETunnelProviderProtocol,
            let yaml = proto.providerConfiguration?["configYAML"] as? String,
            !yaml.isEmpty
      else { return }
      let status = manager.connection.status
      guard status == .disconnected || status == .invalid else { return }
      if !manager.isEnabled {
        manager.isEnabled = true
        try? await manager.saveToPreferences()
        try? await manager.loadFromPreferences()
      }
      try? manager.connection.startVPNTunnel()
    }
  }

  /// Dynamic quick actions replace the static plist ones once set, so
  /// they can carry the localized labels and the live tunnel state.
  func refreshShortcuts() {
    Task { @MainActor in
      let manager = await self.loadManager()
      let status = manager?.connection.status
      let running = status == .connected || status == .connecting
        || status == .reasserting
      let hasConfig = ((manager?.protocolConfiguration
        as? NETunnelProviderProtocol)?.providerConfiguration?["configYAML"]
        as? String)?.isEmpty == false
      UIApplication.shared.shortcutItems = [
        UIApplicationShortcutItem(
          type: AppDelegate.shortcutToggleType,
          localizedTitle: self.shortcutLabels["toggle"] ?? "开启/关闭",
          localizedSubtitle: running ? "已连接，点按断开" : "已断开，点按连接",
          icon: UIApplicationShortcutIcon(systemImageName: "power"),
          userInfo: nil),
        UIApplicationShortcutItem(
          type: AppDelegate.shortcutStartType,
          localizedTitle: self.shortcutLabels["start"] ?? "开启",
          localizedSubtitle: hasConfig ? nil : "先在应用内选择配置",
          icon: UIApplicationShortcutIcon(systemImageName: "play.fill"),
          userInfo: nil),
        UIApplicationShortcutItem(
          type: AppDelegate.shortcutStopType,
          localizedTitle: self.shortcutLabels["stop"] ?? "关闭",
          localizedSubtitle: nil,
          icon: UIApplicationShortcutIcon(systemImageName: "stop.fill"),
          userInfo: nil),
      ]
    }
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    _ = super.application(app, open: url, options: options)
    handleIncomingLink(url)
    return true
  }

  // UIScene template (Flutter 3.41+): window/engine do not exist yet in
  // didFinishLaunching; plugins and channels must register here.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    do {
      let tunnel = FlutterMethodChannel(
        name: "flclash/ios_tunnel", binaryMessenger: messenger)
      tunnel.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(nil); return }
        switch call.method {
        case "start":
          let args = call.arguments as? [String: Any] ?? [:]
          Task {
            let value = await self.startTunnel(args)
            self.refreshShortcuts()
            result(value)
          }
        case "stop":
          Task {
            let value = await self.stopTunnel()
            self.refreshShortcuts()
            result(value)
          }
        case "command":
          let args = call.arguments as? [String: Any] ?? [:]
          Task { result(await self.command(args)) }
        case "neStatus":
          Task {
            let m = await self.loadManager()
            let st = m?.connection.status ?? .invalid
            result(["status": self.statusName(st),
                    "running": st == .connected || st == .reasserting])
          }
        case "interfaceTraffic":
          result(self.interfaceTraffic())
        case "diagnosticLogs":
          let args = call.arguments as? [String: Any] ?? [:]
          let since = (args["sinceSeq"] as? NSNumber)?.intValue ?? 0
          result(self.diagnosticLogsResponse(sinceSeq: since))
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      let link = FlutterMethodChannel(
        name: "com.follow.clash/link", binaryMessenger: messenger)
      linkChannel = link
      link.setMethodCallHandler { [weak self] call, result in
        guard let self else { result(nil); return }
        switch call.method {
        case "takeLinks":
          self.linksTaken = true
          let pending = self.pendingLinks
          self.pendingLinks = []
          result(pending)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      // Subset of the Android app channel the Dart side may call on iOS.
      let app = FlutterMethodChannel(
        name: "com.follow.clash/app", binaryMessenger: messenger)
      app.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "getDeviceInfo":
          // Real iOS major version (the sdkInt analog), not a constant:
          // core.init and version gates must see the actual system.
          let major = Int(
            UIDevice.current.systemVersion.split(separator: ".").first ?? "")
            ?? 17
          result(["sdkInt": major, "isTelevision": false])
        case "getDeviceNames":
          result([UIDevice.current.name])
        case "getPackages", "getChinaPackageNames":
          result("[]")
        case "isInstalledAppsPermissionGranted":
          result(false)
        case "requestInstalledAppsPermission":
          result(false)
        case "requestLocalNetworkPermission":
          guard let self else { result(false); return }
          Task { result(await self.requestLocalNetworkPermission()) }
        case "openAppSettings":
          if let url = URL(string: UIApplication.openSettingsURLString) {
            _ = UIApplication.shared.open(url)
            result(true)
          } else {
            result(false)
          }
        case "initShortcuts":
          if let args = call.arguments as? [String: Any] {
            for key in ["toggle", "start", "stop"] {
              if let label = args[key] as? String, !label.isEmpty {
                self?.shortcutLabels[key] = label
              }
            }
          }
          self?.refreshShortcuts()
          result(true)
        case "getAccentColor":
          // iOS has no user accent-color setting (that is macOS); the
          // system accent is systemBlue, resolved for the current
          // appearance. Returning it lets "follow system" seed from the
          // real system color instead of the fixed brand red.
          let color = UIColor.systemBlue.resolvedColor(
            with: UITraitCollection.current)
          var red: CGFloat = 0, green: CGFloat = 0
          var blue: CGFloat = 0, alpha: CGFloat = 0
          color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
          result(
            (Int(alpha * 255) << 24) | (Int(red * 255) << 16)
              | (Int(green * 255) << 8) | Int(blue * 255))
        case "getFontFamilies":
          // UIFont family names Flutter can resolve by name; dot-prefixed
          // families are private system internals.
          result(
            UIFont.familyNames
              .filter { !$0.hasPrefix(".") }
              .sorted())
        case "tip", "updateExcludeFromRecents",
             "setBootRestore", "clearDownloads", "moveTaskToBack":
          result(true)
        case "isBootRestoreEnabled", "hasRootAccess":
          result(false)
        case "canRequestPackageInstalls":
          result(false)
        case "watchNetwork":
          result(true)
        default:
          result(nil)
        }
      }
    }
  }

  /// Internal, not private: SceneDelegate forwards scene-delivered
  /// links here (UIScene never calls application(_:open:options:)).
  func handleIncomingLink(_ url: URL) {
    let link: String
    if url.isFileURL {
      // Opened config file (CFBundleDocumentTypes): copy it into the
      // app container while the security scope is ours, then hand Dart
      // an install-config link whose url is the local path; the Dart
      // side imports local paths as file profiles.
      guard let copied = copyOpenedFile(url) else { return }
      var components = URLComponents()
      components.scheme = "flclash"
      components.host = "install-config"
      components.queryItems = [URLQueryItem(name: "url", value: copied.path)]
      guard let wrapped = components.url else { return }
      link = wrapped.absoluteString
    } else {
      guard ["clash", "clashmeta", "flclash"]
        .contains(url.scheme?.lowercased() ?? "")
      else { return }
      link = url.absoluteString
    }
    // Re-queue / re-delivery dedupe: an identical link already waiting
    // for Dart, or pushed moments ago, is the same tap arriving twice.
    if pendingLinks.contains(link) { return }
    if link == lastLink, Date().timeIntervalSince(lastLinkAt) < 3 { return }
    lastLink = link
    lastLinkAt = Date()
    if linksTaken, let linkChannel {
      linkChannel.invokeMethod("link", arguments: link)
    } else {
      pendingLinks.append(link)
    }
  }

  private func copyOpenedFile(_ url: URL) -> URL? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let documents = FileManager.default.urls(
      for: .documentDirectory, in: .userDomainMask).first
    else { return nil }
    let dir = documents.appendingPathComponent("opened-configs", isDirectory: true)
    try? FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true)
    let name = url.lastPathComponent.isEmpty ? "config.yaml" : url.lastPathComponent
    let dest = dir.appendingPathComponent(name)
    do {
      if FileManager.default.fileExists(atPath: dest.path) {
        try FileManager.default.removeItem(at: dest)
      }
      try FileManager.default.copyItem(at: url, to: dest)
      return dest
    } catch {
      return nil
    }
  }

  /// iOS has no direct local-network permission API. Per TN3179, browsing
  /// for a Bonjour service triggers the prompt: .ready means granted,
  /// .waiting with a PolicyDenied DNS error means denied. The service type
  /// is declared in NSBonjourServices (see apply_overlay.py plist step).
  private func requestLocalNetworkPermission() async -> Bool {
    await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
      let browser = NWBrowser(
        for: .bonjour(type: "_flclash._tcp", domain: nil), using: NWParameters())
      let lock = NSLock()
      var resumed = false
      func finish(_ value: Bool) {
        lock.lock()
        if resumed { lock.unlock(); return }
        resumed = true
        lock.unlock()
        browser.stateUpdateHandler = nil
        browser.cancel()
        cont.resume(returning: value)
      }
      browser.stateUpdateHandler = { state in
        switch state {
        case .ready:
          finish(true)
        case .failed:
          finish(false)
        case .waiting(let error):
          // -65570 == kDNSServiceErr_PolicyDenied (TN3179).
          if case .dns(let code) = error, Int(code) == -65570 {
            finish(false)
          }
        default:
          break
        }
      }
      browser.start(queue: .main)
      // Give the user time to answer the system prompt; on timeout answer
      // false and let the UI offer Settings (a later tap re-checks).
      DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finish(false) }
    }
  }

  private func serialized<T>(_ operation: @escaping () async -> T) async -> T {
    tunnelLock.lock()
    let previous = tunnelTail
    let task = Task<T, Never> {
      await previous?.value
      return await operation()
    }
    tunnelTail = Task<Void, Never> { _ = await task.value }
    tunnelLock.unlock()
    return await task.value
  }

  private func cachedManager() -> NETunnelProviderManager? {
    managerLock.lock()
    defer { managerLock.unlock() }
    return manager
  }

  private func cacheManager(_ manager: NETunnelProviderManager?) {
    managerLock.lock()
    self.manager = manager
    managerLock.unlock()
  }

  private func loadManager() async -> NETunnelProviderManager? {
    if let manager = cachedManager() { return manager }
    let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
    let found = managers.first {
      ($0.protocolConfiguration as? NETunnelProviderProtocol)?
        .providerBundleIdentifier == providerBundleIdentifier
    }
    if let found { cacheManager(found) }
    return found
  }

  private func statusName(_ status: NEVPNStatus) -> String {
    switch status {
    case .invalid: return "invalid"
    case .disconnected: return "disconnected"
    case .connecting: return "connecting"
    case .connected: return "connected"
    case .reasserting: return "reasserting"
    case .disconnecting: return "disconnecting"
    @unknown default: return "unknown(\(status.rawValue))"
    }
  }

  private func lastDisconnectError(_ connection: NEVPNConnection) async -> String? {
    await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
      connection.fetchLastDisconnectError { error in
        cont.resume(returning: error?.localizedDescription)
      }
    }
  }

  /// Poll until the connection reaches a status satisfying `condition` or
  /// the timeout passes; returns the last observed status either way.
  /// Polling (not NEVPNStatusDidChange) so a missed notification cannot
  /// hang the Dart future.
  private func waitForStatus(
    _ connection: NEVPNConnection,
    timeout: TimeInterval,
    until condition: (NEVPNStatus) -> Bool
  ) async -> NEVPNStatus {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      let status = connection.status
      if condition(status) || Date() >= deadline { return status }
      try? await Task.sleep(nanoseconds: 150_000_000)
    }
  }

  private func appendDiagLog(_ text: String, level: String = "info") {
    diagLock.lock()
    diagSeq += 1
    let entry: [String: Any] = [
      "seq": diagSeq,
      "level": level,
      "time": Int64(Date().timeIntervalSince1970 * 1000),
      "text": text,
      "source": "app",
    ]
    diagLogs.append(entry)
    if diagLogs.count > diagLimit {
      diagLogs.removeFirst(diagLogs.count - diagLimit)
    }
    diagLock.unlock()
  }

  private func diagnosticLogsResponse(sinceSeq: Int) -> [String: Any] {
    diagLock.lock()
    let entries = sinceSeq > 0
      ? diagLogs.filter { ($0["seq"] as? Int ?? 0) > sinceSeq }
      : diagLogs
    let latest = diagSeq
    diagLock.unlock()
    return ["ok": true, "logs": entries, "latestSeq": latest]
  }

  private func observeStatus(for manager: NETunnelProviderManager) {
    if statusObserver != nil { return }
    let connection = manager.connection
    lastObservedStatus = connection.status
    statusObserver = NotificationCenter.default.addObserver(
      forName: .NEVPNStatusDidChange,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self,
            let conn = notification.object as? NEVPNConnection,
            conn === self.cachedManager()?.connection
      else { return }
      let status = conn.status
      let changed = self.lastObservedStatus != status
      self.lastObservedStatus = status
      guard changed else { return }
      let name = self.statusName(status)
      if status == .disconnected || status == .invalid {
        Task {
          if let err = await self.lastDisconnectError(conn), !err.isEmpty {
            // Disconnected outside our own start attempt usually
            // means another VPN took over (iOS allows one) or the
            // system stopped us: warning, not a scary error banner.
            let lvl = (self.startInProgress && !self.stopInProgress) ? "error" : "warning"
            self.appendDiagLog("VPN 状态变化：\(name)（\(err)）", level: lvl)
          } else {
            self.appendDiagLog("VPN 状态变化：\(name)", level: "warning")
          }
        }
      } else {
        self.appendDiagLog("VPN 状态变化：\(name)")
      }
    }
  }

  /// Recursively strip NSNull / non-plist values so saveToPreferences()
  /// cannot fail or silently drop providerConfiguration.
  private func sanitizePlistValue(_ value: Any) -> Any? {
    if value is NSNull { return nil }
    if let s = value as? String { return s }
    if let n = value as? NSNumber { return n }
    if let b = value as? Bool { return b }
    if let d = value as? Data { return d }
    if let date = value as? Date { return date }
    if let array = value as? [Any] {
      return array.compactMap { sanitizePlistValue($0) }
    }
    if let dict = value as? [String: Any] {
      var clean: [String: Any] = [:]
      for (k, v) in dict {
        if let sanitized = sanitizePlistValue(v) { clean[k] = sanitized }
      }
      return clean
    }
    return String(describing: value)
  }

  private func failure(
    _ message: String, connection: NEVPNConnection?
  ) async -> [String: Any] {
    var text = message
    if let connection, let last = await lastDisconnectError(connection),
       !last.isEmpty, !text.contains(last) {
      text += "（\(last)）"
    }
    appendDiagLog("隧道错误：\(text)", level: "error")
    return ["ok": false, "error": text]
  }

  private func startTunnel(_ args: [String: Any]) async -> [String: Any] {
    await serialized { await self.startTunnelSerial(args) }
  }

  private func startTunnelSerial(_ args: [String: Any]) async -> [String: Any] {
    startInProgress = true
    defer { startInProgress = false }
    let first = await startTunnelAttempt(args, killSwitchOverride: nil)
    if first.result["ok"] as? Bool == true { return first.result }
    // includeAllNetworks (kill switch, default on) is the newest
    // system-level change in the start path. If the tunnel went
    // connecting -> disconnected fast with it on, retry once
    // without it instead of leaving the user with no tunnel at
    // all; the retry result carries a warning so the downgrade
    // is never silent. Save/permission errors and timeouts do
    // not retry (a second save would re-prompt for VPN consent,
    // and a timeout already burned the whole budget).
    let killSwitchWasOn = (args["includeAllNetworks"] as? Bool ?? true)
      && ((args["excludedRoutes"] as? [Any])?
        .compactMap { $0 as? String }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        .isEmpty ?? true)
    guard killSwitchWasOn, first.droppedAfterConnecting else {
      return first.result
    }
    appendDiagLog("kill switch 开启时连接断开，自动关闭锁定重试", level: "warning")
    let retry = await startTunnelAttempt(args, killSwitchOverride: false)
    var result = retry.result
    if result["ok"] as? Bool == true {
      let warn = "全流量锁定（kill switch）开启时隧道被系统断开，"
        + "已自动关闭锁定重试并成功连接；本次连接期间切网/重连可能"
        + "有短暂直连窗口。可在排除页关掉锁定避免每次重试。"
      result["warning"] = warn
      appendDiagLog(warn, level: "warning")
    }
    return result
  }

  private func startTunnelAttempt(
    _ args: [String: Any], killSwitchOverride: Bool?
  ) async -> (result: [String: Any], droppedAfterConnecting: Bool) {
    let yaml = args["configYAML"] as? String ?? ""
    guard !yaml.isEmpty else {
      appendDiagLog("startTunnel 拒绝：配置为空", level: "error")
      return (["ok": false, "error": "配置为空"], false)
    }
    guard yaml.utf8.count <= 8_000_000 else {
      appendDiagLog("startTunnel 拒绝：配置超过 8MB（\(yaml.utf8.count)B）", level: "error")
      return (["ok": false, "error": "配置过大（超过 8MB），请精简规则"], false)
    }
    var managerRef: NETunnelProviderManager?
    do {
      let manager = await loadManager() ?? NETunnelProviderManager()
      managerRef = manager
      observeStatus(for: manager)
      // A start with a new config while the tunnel is up (or mid-transition)
      // is a restart: stop first and wait for a real disconnect, otherwise
      // iOS may keep the old providerConfiguration running.
      if manager.connection.status != .disconnected
          && manager.connection.status != .invalid {
        appendDiagLog("重启隧道：先停止旧连接（当前 \(statusName(manager.connection.status))）")
        manager.connection.stopVPNTunnel()
        let status = await waitForStatus(manager.connection, timeout: 15) {
          $0 == .disconnected || $0 == .invalid
        }
        guard status == .disconnected || status == .invalid else {
          return (await failure(
            "旧隧道未能停止（当前状态 \(statusName(status))），请稍后重试",
            connection: manager.connection), false)
        }
      }
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = providerBundleIdentifier
      let name = args["name"] as? String ?? "FlClash"
      proto.serverAddress = name.isEmpty ? "FlClash" : name
      let attemptID = UUID().uuidString
      var config: [String: Any] = [
        "configYAML": yaml,
        "name": name,
        "attemptID": attemptID,
      ]
      for key in ["mode", "selectedProxies", "settings", "mtu",
                  "workerThreads", "excludedRoutes", "excludedDomains",
                  "dnsMode"] {
        if let value = args[key], let clean = sanitizePlistValue(value) {
          config[key] = clean
        }
      }
      // Kill switch (includeAllNetworks, iOS 14+; deployment target is
      // 17 so no availability guard): the system scopes connections to
      // the tunnel and drops traffic while connecting / reasserting /
      // handing over between networks, closing the leak windows the
      // extension cannot (before its guard settings land, and while
      // the tunnel is down for reconnect). It is not always-on: a
      // manual disconnect restores direct traffic, and DHCP, captive
      // portal, cellular-only services (VoLTE) and companion-device
      // traffic always stay outside.
      // Default on, user-toggleable (ios_access page). The three
      // exclude* exceptions are set explicitly rather than relying on
      // system defaults: local-network hosts (AirPlay/AirDrop/CarPlay,
      // LAN services) bypass so they keep working, and APNs / cellular
      // services (Wi-Fi Calling, MMS, Visual Voicemail) bypass per
      // Apple guidance — routing APNs through the tunnel can delay or
      // drop push notifications and iMessages.
      // Conflict: with includeAllNetworks on, the system ignores the
      // extension's excludedRoutes entirely. An explicit excludedRoutes
      // list is a deliberate user choice, so it wins for that start:
      // the kill switch is suppressed (never silently — the effective
      // state goes to the extension for status/logs and back in the
      // start result). excludedDomains are unaffected (DIRECT rules
      // inside the tunnel).
      let killSwitchRequested = killSwitchOverride
        ?? (args["includeAllNetworks"] as? Bool ?? true)
      let excludedRouteCount = (config["excludedRoutes"] as? [Any])?
        .compactMap { $0 as? String }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        .count ?? 0
      let excludedDomainCount = (config["excludedDomains"] as? [Any])?.count ?? 0
      let killSwitchSuppressed = killSwitchRequested && excludedRouteCount > 0
      let includeAllNetworks = killSwitchRequested && !killSwitchSuppressed
      proto.includeAllNetworks = includeAllNetworks
      proto.excludeLocalNetworks = true
      proto.excludeAPNs = true
      proto.excludeCellularServices = true
      // Mutually exclusive with includeAllNetworks (system ignores it
      // then); keep it off explicitly so the routing mode is unambiguous.
      proto.enforceRoutes = false
      config["includeAllNetworks"] = includeAllNetworks
      config["killSwitchRequested"] = killSwitchRequested
      if killSwitchSuppressed {
        config["killSwitchSuppressedByExcludedRoutes"] = true
      }
      proto.providerConfiguration = config
      manager.protocolConfiguration = proto
      manager.localizedDescription = "FlClash"
      manager.isEnabled = true
      manager.isOnDemandEnabled = false
      manager.onDemandRules = nil
      appendDiagLog(
        "startTunnel attempt=\(attemptID.prefix(8)) name=\(name)"
        + " mode=\(config["mode"] ?? "rule") mtu=\(config["mtu"] ?? 1400)"
        + " dns=\(config["dnsMode"] ?? "fake-ip") yaml=\(yaml.utf8.count)B"
        + " includeAllNetworks=\(includeAllNetworks)"
        + " exRoutes=\(excludedRouteCount) exDomains=\(excludedDomainCount)")
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()
      cacheManager(manager)
      observeStatus(for: manager)
      try manager.connection.startVPNTunnel()
      // Only report success once NE actually reaches .connected. A drop to
      // .disconnected after .connecting (or still disconnected after a
      // short grace period) is a failure; surface lastDisconnectError.
      var sawConnecting = false
      // Cold start budget: geo seeding + core start + profile
      // apply (HTTP providers may fetch) all happen before the
      // extension calls its NE completion handler. The old 30s
      // deadline raced Dart's identical 30s timeout and then
      // stopped a still-connecting tunnel, so a slow-but-healthy
      // start could never succeed. Dart now waits 120s.
      let deadline = Date().addingTimeInterval(110)
      let graceDeadline = Date().addingTimeInterval(3)
      while Date() < deadline {
        switch manager.connection.status {
        case .connected:
          // Stability window: #42 reached .connected then dropped
          // ~1s later with NE internal error (kill switch on), so
          // returning ok immediately hid the drop and the
          // kill-switch retry never fired. Hold 8s; a drop here
          // counts as droppedAfterConnecting.
          let stableDeadline = Date().addingTimeInterval(8)
          while Date() < stableDeadline {
            if manager.connection.status == .disconnected
                || manager.connection.status == .invalid {
              var dropped = await failure(
                "隧道连接后立即断开", connection: manager.connection)
              dropped["startupLogs"] = await fetchStartupLogs(manager)
              return (dropped, true)
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
          }
          var result: [String: Any] = [
            "ok": true, "status": "connected",
            "includeAllNetworks": includeAllNetworks,
          ]
          if killSwitchSuppressed {
            result["warning"] = "已设置排除路由，本次启动全流量锁定"
              + "（kill switch）不生效：系统在锁定开启时忽略排除路由，"
              + "两者只能选一。清空排除路由后锁定自动恢复。"
          }
          return (result, false)
        case .connecting, .reasserting:
          sawConnecting = true
        case .invalid:
          var invalid = await failure(
            "隧道配置无效（invalid），请检查 VPN 配置后重试",
            connection: manager.connection)
          invalid["startupLogs"] = await fetchStartupLogs(manager)
          return (invalid, sawConnecting)
        case .disconnected:
          if sawConnecting || Date() > graceDeadline {
            var dropped = await failure(
              "隧道开启失败（已断开）", connection: manager.connection)
            dropped["startupLogs"] = await fetchStartupLogs(manager)
            return (dropped, sawConnecting)
          }
        case .disconnecting:
          break  // failing; wait for .disconnected to fetch the error
        @unknown default:
          break
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
      }
      // Timed out while still connecting: do NOT stop the tunnel
      // here. Killing it at an arbitrary deadline is what made
      // slow starts unrecoverable; the extension may still finish
      // (engineStatus polls reconcile _running), and the user can
      // stop it explicitly. Attach whatever startup tail is
      // reachable so the logs page is not blank.
      var timedOut = await failure(
        "隧道开启超时（110 秒内未连接，当前状态 \(statusName(manager.connection.status))；"
          + "隧道可能仍在连接中，可稍后查看状态或手动停止）",
        connection: manager.connection)
      timedOut["startupLogs"] = await fetchStartupLogs(manager)
      return (timedOut, false)
    } catch {
      return (await failure(
        error.localizedDescription, connection: managerRef?.connection),
        false)
    }
  }

  private func stopTunnel() async -> [String: Any] {
    await serialized { await self.stopTunnelSerial() }
  }

  private func stopTunnelSerial() async -> [String: Any] {
    stopInProgress = true
    defer { stopInProgress = false }
    guard let manager = await loadManager() else {
      return ["ok": true, "status": "disconnected"]
    }
    let status = manager.connection.status
    if status == .disconnected || status == .invalid {
      return ["ok": true, "status": statusName(status)]
    }
    manager.connection.stopVPNTunnel()
    let final = await waitForStatus(manager.connection, timeout: 15) {
      $0 == .disconnected || $0 == .invalid
    }
    if final == .disconnected || final == .invalid {
      return ["ok": true, "status": statusName(final)]
    }
    return await failure(
      "隧道停止超时（15 秒内未断开，当前状态 \(statusName(final))）",
      connection: manager.connection)
  }

  /// One provider message with a hard timeout. sendProviderMessage
  /// has no timeout of its own: against a hung or just-died
  /// extension its completion may never fire, which used to leak
  /// the Dart future (and the serialized start chain behind it)
  /// forever. Returns nil on throw / timeout / non-object reply.
  private func providerMessage(
    _ session: NETunnelProviderSession, _ args: [String: Any],
    timeout: TimeInterval
  ) async -> [String: Any]? {
    guard let data = try? JSONSerialization.data(withJSONObject: args)
    else { return nil }
    return await withCheckedContinuation { cont in
      let box = ProviderReplyBox(cont)
      do {
        try session.sendProviderMessage(data) { response in
          guard let response,
                let object = try? JSONSerialization.jsonObject(
                  with: response) as? [String: Any]
          else { box.finish(nil); return }
          box.finish(object)
        }
      } catch {
        box.finish(nil)
      }
      DispatchQueue.global(qos: .utility)
        .asyncAfter(deadline: .now() + timeout) { box.finish(nil) }
    }
  }

  /// Best-effort startup tail from a failing extension, attached
  /// to the start result so Dart can show it on the logs page.
  /// After disconnect the provider process may already be gone;
  /// the short timeout keeps that from delaying the failure.
  private func fetchStartupLogs(
    _ manager: NETunnelProviderManager
  ) async -> [String] {
    guard let session = manager.connection as? NETunnelProviderSession,
          let reply = await providerMessage(
            session, ["cmd": "logs", "limit": 50], timeout: 3)
    else { return [] }
    let lines = (reply["startupLogs"] as? [Any])
      ?? (reply["logs"] as? [Any]) ?? []
    return lines.compactMap { $0 as? String }.suffix(30).map { $0 }
  }

  private func interfaceTraffic() -> [String: Any] {
    var totalUp: UInt64 = 0
    var totalDown: UInt64 = 0
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifaddr) == 0 {
      var ptr = ifaddr
      while let cur = ptr {
        let name = String(cString: cur.pointee.ifa_name)
        if name.hasPrefix("utun"), let data = cur.pointee.ifa_data {
          let ifData = data.assumingMemoryBound(to: if_data.self).pointee
          totalUp += UInt64(ifData.ifi_obytes)
          totalDown += UInt64(ifData.ifi_ibytes)
        }
        ptr = cur.pointee.ifa_next
      }
      freeifaddrs(ifaddr)
    }
    return ["totalUp": NSNumber(value: totalUp), "totalDown": NSNumber(value: totalDown)]
  }

  private func command(_ args: [String: Any]) async -> [String: Any] {
    guard let manager = await loadManager(),
          let session = manager.connection as? NETunnelProviderSession
    else { return ["ok": false, "error": "隧道未配置"] }
    let status = session.status
    let cmd = args["cmd"] as? String ?? ""
    let probe = cmd == "status" || cmd == "logs"
    guard status == .connected || status == .reasserting
            || (probe && status == .connecting)
    else { return ["ok": false, "error": "隧道未连接（\(status.rawValue)）"] }
    // Swift-side timeout stays just under Dart's per-command
    // budget so Dart gets an error map instead of its own
    // timeout, and a hung extension cannot pile up futures.
    let timeout: TimeInterval
    if let ms = (args["timeout"] as? NSNumber)?.doubleValue, ms > 0 {
      timeout = ms / 1000 + 10
    } else if ["updateGeo", "updateProvider", "providerHealthCheck"]
      .contains(cmd) {
      timeout = 190
    } else if cmd == "delay" {
      timeout = 32
    } else {
      timeout = 12
    }
    guard let object = await providerMessage(
      session, args, timeout: timeout)
    else { return ["ok": false, "error": "扩展无响应（\(cmd) 超时或已退出）"] }
    return object
  }
}

/// Resume-once box for providerMessage's reply/timeout race.
private final class ProviderReplyBox: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false
  private let cont: CheckedContinuation<[String: Any]?, Never>

  init(_ cont: CheckedContinuation<[String: Any]?, Never>) {
    self.cont = cont
  }

  func finish(_ value: [String: Any]?) {
    lock.lock()
    if done { lock.unlock(); return }
    done = true
    lock.unlock()
    cont.resume(returning: value)
  }
}

// MARK: - App Intents (Shortcuts / Siri / Spotlight, iOS 16+; target 17)
//
// Same actions as the home-screen quick actions, through the same
// serialized tunnel path and saved providerConfiguration. They run in
// the app process without opening the UI (openAppWhenRun = false), so
// start reuses the last config Dart applied, exactly like the quick
// action; with no saved config there is nothing to start.

struct StartTunnelIntent: AppIntent {
  static var title: LocalizedStringResource = "开启 FlClash"
  static var description = IntentDescription("使用上次保存的配置开启 FlClash 隧道")
  static var openAppWhenRun = false

  func perform() async throws -> some IntentResult {
    await AppDelegate.shared?.performShortcut(
      type: AppDelegate.shortcutStartType)
    return .result()
  }
}

struct StopTunnelIntent: AppIntent {
  static var title: LocalizedStringResource = "关闭 FlClash"
  static var description = IntentDescription("关闭 FlClash 隧道")
  static var openAppWhenRun = false

  func perform() async throws -> some IntentResult {
    await AppDelegate.shared?.performShortcut(
      type: AppDelegate.shortcutStopType)
    return .result()
  }
}

struct ToggleTunnelIntent: AppIntent {
  static var title: LocalizedStringResource = "开启/关闭 FlClash"
  static var description = IntentDescription("切换 FlClash 隧道开关状态")
  static var openAppWhenRun = false

  func perform() async throws -> some IntentResult {
    await AppDelegate.shared?.performShortcut(
      type: AppDelegate.shortcutToggleType)
    return .result()
  }
}

struct FlClashShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ToggleTunnelIntent(),
      phrases: ["开启或关闭 \(.applicationName)", "切换 \(.applicationName)"],
      shortTitle: "开启/关闭",
      systemImageName: "power")
    AppShortcut(
      intent: StartTunnelIntent(),
      phrases: ["开启 \(.applicationName)", "打开 \(.applicationName) 代理"],
      shortTitle: "开启",
      systemImageName: "play.fill")
    AppShortcut(
      intent: StopTunnelIntent(),
      phrases: ["关闭 \(.applicationName)", "停止 \(.applicationName) 代理"],
      shortTitle: "关闭",
      systemImageName: "stop.fill")
  }
}
