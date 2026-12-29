import Flutter
import Network
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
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

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
          Task { result(await self.startTunnel(args)) }
        case "stop":
          Task { result(await self.stopTunnel()) }
        case "command":
          let args = call.arguments as? [String: Any] ?? [:]
          Task { result(await self.command(args)) }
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
          result(["sdkInt": 17, "isTelevision": false])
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
        case "tip", "initShortcuts", "updateExcludeFromRecents",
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

  private func handleIncomingLink(_ url: URL) {
    guard ["clash", "clashmeta", "flclash"].contains(url.scheme?.lowercased() ?? "")
    else { return }
    if linksTaken, let linkChannel {
      linkChannel.invokeMethod("link", arguments: url.absoluteString)
    } else {
      pendingLinks.append(url.absoluteString)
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

  private func failure(
    _ message: String, connection: NEVPNConnection?
  ) async -> [String: Any] {
    var text = message
    if let connection, let last = await lastDisconnectError(connection),
       !last.isEmpty, !text.contains(last) {
      text += "（\(last)）"
    }
    return ["ok": false, "error": text]
  }

  private func startTunnel(_ args: [String: Any]) async -> [String: Any] {
    await serialized { await self.startTunnelSerial(args) }
  }

  private func startTunnelSerial(_ args: [String: Any]) async -> [String: Any] {
    let yaml = args["configYAML"] as? String ?? ""
    guard !yaml.isEmpty else { return ["ok": false, "error": "配置为空"] }
    guard yaml.utf8.count <= 8_000_000 else {
      return ["ok": false, "error": "配置过大（超过 8MB），请精简规则"]
    }
    var managerRef: NETunnelProviderManager?
    do {
      let manager = await loadManager() ?? NETunnelProviderManager()
      managerRef = manager
      // A start with a new config while the tunnel is up (or mid-transition)
      // is a restart: stop first and wait for a real disconnect, otherwise
      // iOS may keep the old providerConfiguration running.
      if manager.connection.status != .disconnected
          && manager.connection.status != .invalid {
        manager.connection.stopVPNTunnel()
        let status = await waitForStatus(manager.connection, timeout: 15) {
          $0 == .disconnected || $0 == .invalid
        }
        guard status == .disconnected || status == .invalid else {
          return await failure(
            "旧隧道未能停止（当前状态 \(statusName(status))），请稍后重试",
            connection: manager.connection)
        }
      }
      let proto = NETunnelProviderProtocol()
      proto.providerBundleIdentifier = providerBundleIdentifier
      let name = args["name"] as? String ?? "FlClash"
      proto.serverAddress = name.isEmpty ? "FlClash" : name
      var config: [String: Any] = [
        "configYAML": yaml,
        "name": name,
        "attemptID": UUID().uuidString,
      ]
      for key in ["mode", "selectedProxies", "settings", "mtu",
                  "workerThreads", "excludedRoutes", "excludedDomains",
                  "dnsMode"] {
        if let value = args[key] { config[key] = value }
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
      let killSwitchRequested = args["includeAllNetworks"] as? Bool ?? true
      let excludedRouteCount = (args["excludedRoutes"] as? [Any])?
        .compactMap { $0 as? String }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        .count ?? 0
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
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()
      cacheManager(manager)
      try manager.connection.startVPNTunnel()
      // Only report success once NE actually reaches .connected. A drop to
      // .disconnected after .connecting (or still disconnected after a
      // short grace period) is a failure; surface lastDisconnectError.
      var sawConnecting = false
      let deadline = Date().addingTimeInterval(30)
      let graceDeadline = Date().addingTimeInterval(3)
      while Date() < deadline {
        switch manager.connection.status {
        case .connected:
          var result: [String: Any] = [
            "ok": true, "status": "connected",
            "includeAllNetworks": includeAllNetworks,
          ]
          if killSwitchSuppressed {
            result["warning"] = "已设置排除路由，本次启动全流量锁定"
              + "（kill switch）不生效：系统在锁定开启时忽略排除路由，"
              + "两者只能选一。清空排除路由后锁定自动恢复。"
          }
          return result
        case .connecting, .reasserting:
          sawConnecting = true
        case .invalid:
          return await failure(
            "隧道配置无效（invalid），请检查 VPN 配置后重试",
            connection: manager.connection)
        case .disconnected:
          if sawConnecting || Date() > graceDeadline {
            return await failure(
              "隧道开启失败（已断开）", connection: manager.connection)
          }
        case .disconnecting:
          break  // failing; wait for .disconnected to fetch the error
        @unknown default:
          break
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
      }
      // Timed out: do not leave a half-open tunnel behind a failure result.
      manager.connection.stopVPNTunnel()
      return await failure(
        "隧道开启超时（30 秒内未连接，当前状态 \(statusName(manager.connection.status))）",
        connection: manager.connection)
    } catch {
      return await failure(error.localizedDescription, connection: managerRef?.connection)
    }
  }

  private func stopTunnel() async -> [String: Any] {
    await serialized { await self.stopTunnelSerial() }
  }

  private func stopTunnelSerial() async -> [String: Any] {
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
    do {
      let data = try JSONSerialization.data(withJSONObject: args)
      let response: Data? = try await withCheckedThrowingContinuation { cont in
        do {
          try session.sendProviderMessage(data) { cont.resume(returning: $0) }
        } catch {
          cont.resume(throwing: error)
        }
      }
      guard let response,
            let object = try JSONSerialization.jsonObject(with: response)
              as? [String: Any]
      else { return ["ok": false, "error": "扩展无响应"] }
      return object
    } catch {
      return ["ok": false, "error": error.localizedDescription]
    }
  }
}
