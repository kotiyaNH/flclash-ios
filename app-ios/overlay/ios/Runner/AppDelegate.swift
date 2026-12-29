import Flutter
import NetworkExtension
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let providerBundleIdentifier = "com.lalve.livecontainer.tunnel"
  private var manager: NETunnelProviderManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
      // Subset of the Android app channel the Dart side may call on iOS.
      let app = FlutterMethodChannel(
        name: "com.follow.clash/app", binaryMessenger: messenger)
      app.setMethodCallHandler { call, result in
        switch call.method {
        case "getDeviceInfo":
          result(["sdkInt": 17, "isTelevision": false])
        case "getDeviceNames":
          result([UIDevice.current.name])
        case "getPackages", "getChinaPackageNames":
          result("[]")
        case "isInstalledAppsPermissionGranted":
          result(false)
        case "requestInstalledAppsPermission", "requestLocalNetworkPermission":
          result(false)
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

  private func loadManager() async -> NETunnelProviderManager? {
    if let manager { return manager }
    let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
    manager = managers.first {
      ($0.protocolConfiguration as? NETunnelProviderProtocol)?
        .providerBundleIdentifier == providerBundleIdentifier
    }
    return manager
  }

  private func startTunnel(_ args: [String: Any]) async -> [String: Any] {
    let yaml = args["configYAML"] as? String ?? ""
    guard !yaml.isEmpty else { return ["ok": false, "error": "配置为空"] }
    guard yaml.utf8.count <= 8_000_000 else {
      return ["ok": false, "error": "配置过大（超过 8MB），请精简规则"]
    }
    do {
      let manager = await loadManager() ?? NETunnelProviderManager()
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
      proto.providerConfiguration = config
      manager.protocolConfiguration = proto
      manager.localizedDescription = "FlClash"
      manager.isEnabled = true
      manager.isOnDemandEnabled = false
      manager.onDemandRules = nil
      try await manager.saveToPreferences()
      try await manager.loadFromPreferences()
      self.manager = manager
      try manager.connection.startVPNTunnel()
      return ["ok": true]
    } catch {
      return ["ok": false, "error": error.localizedDescription]
    }
  }

  private func stopTunnel() async -> Bool {
    let manager = await loadManager()
    manager?.connection.stopVPNTunnel()
    return true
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
