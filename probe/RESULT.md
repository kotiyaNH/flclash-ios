# FlClash iOS 探针构建结果

- 结论：✅ 成功，FlClashProbe-unsigned.ipa 已产出（artifact: FlClashProbe-unsigned-ipa）
- Run：https://github.com/kotiyaNH/flclash-ios/actions/runs/52689347128
- 触发提交：15f1e5a28545a816a5f2ec4af09419d11646232c
- Runner：macos-26（GitHub 免费通道）
- 时间（UTC）：2026-12-30 05:47:12

## 构建步骤
- ✅ 安装 XcodeGen
- ✅ XcodeGen 生成工程
- ✅ xcodebuild 未签名构建（CODE_SIGNING_ALLOWED=NO）
- ✅ 打包 Payload/FlClashProbe.app → FlClashProbe-unsigned.ipa

## 验包
- IPA 体积：50000 字节
- ✅ appex 在包内：Payload/FlClashProbe.app/PlugIns/FlClashTunnel.appex
- 主 App Bundle ID：`com.lalve.livecontainer`（期望 com.lalve.livecontainer）
- 扩展 Bundle ID：`com.lalve.livecontainer.tunnel`（期望 com.lalve.livecontainer.tunnel）
- NSExtensionPointIdentifier：`com.apple.networkextension.packet-tunnel`（期望 com.apple.networkextension.packet-tunnel）
- NSExtensionPrincipalClass：`FlClashTunnel.PacketTunnelProvider`

### IPA 内容清单（unzip -l）
```
Archive:  /Users/runner/work/flclash-ios/flclash-ios/FlClashProbe-unsigned.ipa
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  12-30-2026 05:47   Payload/
        0  12-30-2026 05:47   Payload/FlClashProbe.app/
        0  12-30-2026 05:47   Payload/FlClashProbe.app/PlugIns/
        0  12-30-2026 05:47   Payload/FlClashProbe.app/PlugIns/FlClashTunnel.appex/
    85584  12-30-2026 05:47   Payload/FlClashProbe.app/PlugIns/FlClashTunnel.appex/FlClashTunnel
      985  12-30-2026 05:47   Payload/FlClashProbe.app/PlugIns/FlClashTunnel.appex/Info.plist
   197304  12-30-2026 05:47   Payload/FlClashProbe.app/FlClashProbe
     1213  12-30-2026 05:47   Payload/FlClashProbe.app/Info.plist
        8  12-30-2026 05:47   Payload/FlClashProbe.app/PkgInfo
---------                     -------
   285094                     9 files
```

## Entitlements 源文件核对
### App/FlClashProbe.entitlements
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.networking.networkextension</key>
	<array>
		<string>packet-tunnel-provider</string>
	</array>
	<key>com.apple.developer.networking.vpn.api</key>
	<array>
		<string>allow-vpn</string>
	</array>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.lalve.livecontainer</string>
	</array>
	<key>com.apple.developer.kernel.increased-memory-limit</key>
	<true/>
</dict>
</plist>
```
### Tunnel/FlClashTunnel.entitlements
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.networking.networkextension</key>
	<array>
		<string>packet-tunnel-provider</string>
	</array>
	<key>com.apple.developer.networking.vpn.api</key>
	<array>
		<string>allow-vpn</string>
	</array>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.lalve.livecontainer</string>
	</array>
</dict>
</plist>
```

注：未签名构建（CODE_SIGNING_ALLOWED=NO）下 entitlements 不嵌入包内，
签名时由签名工具按描述文件与上述规格应用；两份 entitlements 已随 artifact 一并上传。
