import NetworkExtension
import Foundation

/// 空隧道探针：建立虚拟接口与默认路由，但不转发真实流量。
/// 目的只是验证：子 Bundle ID 扩展在同一份描述文件签名后，
/// 系统是否允许它作为 Packet Tunnel 提供者启动。
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let appGroupIdentifier = "group.com.lalve.livecontainer"

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "198.18.0.1")

        let ipv4 = NEIPv4Settings(
            addresses: ["198.18.0.1"],
            subnetMasks: ["255.255.255.255"]
        )
        ipv4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ipv4

        let dns = NEDNSSettings(servers: ["198.18.0.2"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        settings.mtu = 1280

        setTunnelNetworkSettings(settings) { [weak self] error in
            if error == nil {
                self?.writeMarker("隧道已启动（空隧道，未转发流量）")
            } else if let error {
                self?.writeMarker("隧道启动失败：\(error.localizedDescription)")
            }
            completionHandler(error)
        }
    }

    override func stopTunnel(
        with reason: NEProviderStopReason,
        completionHandler: @escaping () -> Void
    ) {
        writeMarker("隧道已停止，原因 rawValue=\(reason.rawValue)")
        completionHandler()
    }

    override func handleAppMessage(
        _ messageData: Data,
        completionHandler: ((Data?) -> Void)?
    ) {
        completionHandler?("ok".data(using: .utf8))
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    override func wake() {}

    private func writeMarker(_ text: String) {
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) else {
            return
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let marker = url.appendingPathComponent("probe-status.txt")
        try? "\(stamp) \(text)".write(to: marker, atomically: true, encoding: .utf8)
    }
}
