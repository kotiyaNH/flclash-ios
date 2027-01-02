# FlClash iOS 原版 UI 构建结果

- 结论：✅ 成功，FlClash-iOS-55-unsigned.ipa 已产出（artifact: FlClash-iOS-unsigned-ipa）
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/53262947137
- 触发提交: 9a4f054628e8aa1500b9f2ae3558e118ccb62c72
- runner: macos-15
- 时间（UTC）: 2027-01-02 07:20:15

## 各步结果
- concord 克隆: success
- Rust 工具链: success
- 核心静态库: success
- geo: success
- 隧道 appex: success
- 上游+overlay: success
- Flutter 安装: success
- Flutter 构建: success
- 打包: success
- 验包: success

## 环境
```
ProductName:		macOS
ProductVersion:		15.8.3
BuildVersion:		24H241
Xcode 16.4
Build version 16F6
arm64
Flutter 3.50.3 • channel stable • https://github.com/flutter/flutter.git
Framework • revision 493b58a7f9 (3 weeks ago) • 2026-12-10 11:52:49 -0800
Engine • hash c2f14115add05f48beb96e5b5fbd13086b6e8dd7 (revision 9512202666) (23 days ago) • 2026-12-10 00:27:21.000Z
Tools • Dart 3.14.3 • DevTools 2.61.0
```
## overlay
```
(无)
```
## upstream 日志尾部（最后 80 行）
```
patched lib/manager/connectivity_manager.dart
patched lib/common/link.dart
patched lib/plugins/wifi_ssid.dart
patched lib/plugins/wifi_ssid.dart (IosWifiSsidHost)
patched lib/application.dart
patched lib/bootstrap.dart
patched lib/views/tools.dart
patched lib/views/tools.dart
patched lib/views/config/general.dart
patched lib/views/config/network.dart
patched lib/views/config/network.dart
patched lib/pages/editor_view.dart
patched lib/views/config/general.dart
patched lib/views/config/general.dart
patched lib/views/config/general.dart
patched lib/views/config/network.dart
patched lib/views/config/network.dart
patched lib/views/about.dart
patched lib/views/about.dart
patched lib/views/about.dart
patched lib/views/disclaimer.dart
patched lib/bootstrap.dart
patched lib/common/system_fonts.dart
patched lib/common/system_fonts.dart
patched lib/plugins/app.dart
patched plugins/code_forge/lib/code_forge/controller/document.dart
patched plugins/code_forge/lib/code_forge/controller/document.dart
patched plugins/code_forge/lib/code_forge/controller/document.dart
patched plugins/code_forge/lib/code_forge/controller/document.dart
patched plugins/code_forge/lib/code_forge/controller/document.dart
patched plugins/code_forge/lib/code_forge/controller.dart
patched plugins/code_forge/lib/code_forge/controller.dart
patched plugins/code_forge/lib/code_forge/controller.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/pages/editor.dart
patched lib/bootstrap.dart
patched lib/bootstrap.dart
patched lib/pages/error.dart
patched lib/pages/error.dart
patched lib/pages/error.dart
patched lib/providers/http.dart
patched lib/views/config/general.dart
patched lib/views/config/dns.dart
patched lib/views/resources.dart
patched lib/manager/theme_manager.dart
patched lib/manager/theme_manager.dart
patched lib/providers/action.dart
patched lib/providers/actions/backup.dart
patched lib/providers/actions/backup.dart
patched lib/common/request.dart
patched lib/core/controller.dart
patched lib/common/link.dart
patched lib/providers/actions/profiles.dart
patched lib/common/constant.dart
patched lib/common/request.dart
patched lib/common/request.dart
patched lib/common/request.dart
patched lib/providers/actions/proxies.dart
patched lib/providers/actions/proxies.dart
patched lib/manager/core_manager.dart
patched lib/providers/http.dart
patched lib/views/dashboard/widgets/outbound_mode.dart
patched lib/views/dashboard/widgets/outbound_mode.dart
overlay applied
patched lib/views/dashboard/widgets/current_outbound.dart
patched lib/bootstrap.dart
patched plugins/prism_ui/lib/navigation_dock.dart
patched lib/views/dashboard/style.dart
overlay applied (trailing edits checked)
```
## geo（钉版/实际哈希）
```
geo tag=latest base=https://github.com/MetaCubeX/meta-rules-dat/releases/download strict_pin=false include_asn=false
total 23616
-rw-r--r--  1 runner  staff   7.3M Jan  2 07:15 Country.mmdb
-rw-r--r--  1 runner  staff    79B Jan  2 07:15 Country.mmdb.sha256sum
-rw-r--r--  1 runner  staff   4.2M Jan  2 07:15 GeoSite.dat
-rw-r--r--  1 runner  staff    78B Jan  2 07:15 GeoSite.dat.sha256sum
939abb7b487be8b3e84cc54fadddb2e794b76b73bc548817cb66e35292cfc2f5  Country.mmdb
7089e70d6c21999e7b307a088e2a53c44bdffedda82f2fd6b82c8746246c40ff  GeoSite.dat
```
## 验包
```
IPA bytes=48441799
✅ IPA 可解压
✅ Payload/FlClash.app 唯一
主 App Bundle ID：app.ursamajor7300.green9845（期望 app.ursamajor7300.green9845）
扩展 Bundle ID：app.ursamajor7300.green9845.tunnel（期望 app.ursamajor7300.green9845.tunnel）
NSExtensionPointIdentifier：com.apple.networkextension.packet-tunnel
✅ appex 在包内
✅ Flutter App.framework 在包内
✅ geo Country.mmdb（7671268 字节）
✅ geo GeoSite.dat（4410574 字节）
ℹ️ INCLUDE_ASN=false，跳过 ASN.mmdb 检查
Mach-O 文件数：6
✅ 全部 Mach-O 有执行位
✅ 无 _CodeSignature 残留
✅ CFBundleDisplayName=FlClash
✅ 主 App CFBundleExecutable=Runner
✅ 主 App MinimumOSVersion=17.0
版本: 主 App 0.9.7 (55) / 扩展 0.9.7 (55)
✅ 双端版本号一致
✅ 双端 build 号一致
✅ CFBundleVersion=run 号 55
✅ App.framework 含排除页新代码（启用排除，UTF-16LE）
CFBundleLocalizations: Array {
    en
    es
    fr
    ja
    ko
    ru
    zh
}
✅ 本地化 en
✅ 本地化 zh
✅ 本地化 ja
✅ 文档类型 com.lalve.flclash.config
✅ 扩展 MinimumOSVersion=17.0
✅ NSCameraUsageDescription
✅ NSPhotoLibraryUsageDescription
✅ NSLocalNetworkUsageDescription
✅ NSLocationWhenInUseUsageDescription
CFBundleURLTypes: Array {
    Dict {
        CFBundleTypeRole = Editor
        CFBundleURLName = app.ursamajor7300.green9845
        CFBundleURLSchemes = Array {
            clash
            clashmeta
            flclash
        }
    }
}
✅ URL scheme clash
✅ URL scheme clashmeta
✅ URL scheme flclash
CFBundleIconFiles: Array {
    AppIcon60x60
}
✅ AppIcon 已编入 Assets.car
✅ _concord_start
Archive:  /Users/runner/work/flclash-ios/flclash-ios/FlClash-iOS-55-unsigned.ipa
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  01-02-2027 07:20   Payload/
        0  01-02-2027 07:19   Payload/FlClash.app/
        0  01-02-2027 07:18   Payload/FlClash.app/file_picker_darwin_file_picker_darwin.bundle/
      325  01-02-2027 07:18   Payload/FlClash.app/file_picker_darwin_file_picker_darwin.bundle/PrivacyInfo.xcprivacy
      723  01-02-2027 07:18   Payload/FlClash.app/file_picker_darwin_file_picker_darwin.bundle/Info.plist
        0  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/
       50  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/version.json
        0  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/nlu/
     2374  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/nlu/nlu.lzfse
        1  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/nlu/df4c9d3a9d2457098387710a7ed948e3.version
     1997  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/root.ssu.yaml
     4283  01-02-2027 07:19   Payload/FlClash.app/Metadata.appintents/extract.actionsdata
        0  01-02-2027 07:19   Payload/FlClash.app/PlugIns/
        0  01-02-2027 07:15   Payload/FlClash.app/PlugIns/FlClashTunnel.appex/
  4410574  01-02-2027 07:15   Payload/FlClash.app/PlugIns/FlClashTunnel.appex/GeoSite.dat
 60559416  01-02-2027 07:15   Payload/FlClash.app/PlugIns/FlClashTunnel.appex/FlClashTunnel
  7671268  01-02-2027 07:15   Payload/FlClash.app/PlugIns/FlClashTunnel.appex/Country.mmdb
     1779  01-02-2027 07:20   Payload/FlClash.app/PlugIns/FlClashTunnel.appex/Info.plist
     6643  01-02-2027 07:19   Payload/FlClash.app/AppIcon60x60@2x.png
  1444480  01-02-2027 07:19   Payload/FlClash.app/Runner
        0  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/
        0  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/nlu.appintents/
      425  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/nlu.appintents/nlu.lzfse
        1  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/nlu.appintents/2dd048420f4d1e3b6e91e8bd814614ae.version
        0  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/Main.storyboardc/
      951  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/Main.storyboardc/UIViewController-BYZ-38-t0r.nib
     1835  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/Main.storyboardc/BYZ-38-t0r-view-8bC-Xf-vdC.nib
      258  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/Main.storyboardc/Info.plist
        0  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/LaunchScreen.storyboardc/
     2281  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/LaunchScreen.storyboardc/01J-lp-oVM-view-Ze5-6b-2t3.nib
      924  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/LaunchScreen.storyboardc/UIViewController-01J-lp-oVM.nib
      258  01-02-2027 07:19   Payload/FlClash.app/Base.lproj/LaunchScreen.storyboardc/Info.plist
        0  01-02-2027 07:18   Payload/FlClash.app/shared_preferences_foundation_shared_preferences_foundation.bundle/
      598  01-02-2027 07:18   Payload/FlClash.app/shared_preferences_foundation_shared_preferences_foundation.bundle/PrivacyInfo.xcprivacy
      767  01-02-2027 07:18   Payload/FlClash.app/shared_preferences_foundation_shared_preferences_foundation.bundle/Info.plist
   315679  01-02-2027 07:19   Payload/FlClash.app/Assets.car
      347  01-02-2027 07:19   Payload/FlClash.app/AppFrameworkInfo.plist
验包结论：success
```
## core 日志尾部（最后 80 行）
```
   Compiling ip_network_table v0.2.0
   Compiling toml v1.2.0+spec-1.1.0
   Compiling zerocopy v0.7.35
   Compiling smoltcp v0.14.0
   Compiling reed-solomon-erasure v6.0.0
   Compiling stun_codec v0.4.0
   Compiling prefix-trie v0.10.2
   Compiling typed-builder v0.21.2
   Compiling dynosaur v0.3.1
   Compiling shadowsocks-crypto v0.8.0
   Compiling rcgen v0.14.10
   Compiling hickory-proto v0.25.2
   Compiling guarden v0.3.0
   Compiling async-ringbuf v0.3.10
   Compiling ssh-key v0.7.0-rc.11
   Compiling rand v0.8.8
   Compiling bon v3.11.0
   Compiling snow v0.10.3
   Compiling ordered_hash_map v0.6.2
   Compiling russh-cryptovec v0.62.0
   Compiling serde_urlencoded v0.7.1
   Compiling concord-quic v0.1.1 (/private/tmp/concord/crates/quic)
   Compiling quanta v0.12.6
   Compiling hickory-proto v0.26.3
   Compiling tokio-tfo v0.4.3
   Compiling enum_dispatch v0.3.13
   Compiling concord-netstack v0.1.1 (/private/tmp/concord/crates/netstack)
   Compiling num-bigint v0.5.1
   Compiling rquickjs-sys v0.15.0
   Compiling generic-array v1.4.5
   Compiling sendfd v0.4.5
   Compiling russh-util v0.52.0
   Compiling sealed v0.7.0
   Compiling trait-variant v0.1.3
   Compiling bitfield-struct v0.12.1
   Compiling spin v0.12.3
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling easytier-core v2.7.0 (https://github.com/EasyTier/EasyTier?rev=2abb1676b475947e46c527b57acc5f296cb48482#2abb1676)
   Compiling russh v0.65.1
   Compiling concord-transport v0.1.1 (/private/tmp/concord/crates/transport)
   Compiling concord-net v0.1.1 (/private/tmp/concord/crates/net)
   Compiling lzokay-native v0.2.1
   Compiling jaq-core v3.1.2
   Compiling concord-tsnet v0.1.1 (/private/tmp/concord/crates/tsnet)
   Compiling bstr v1.13.1
   Compiling jaq-std v3.0.4
warning: concord-tsnet@0.1.1: the Tailscale library was not built: it is not built for aarch64-apple-ios
warning: concord-tsnet@0.1.1: once that is fixed, `touch crates/tsnet/build.rs`
   Compiling rquickjs-core v0.15.0
   Compiling concord-download v0.1.1 (/private/tmp/concord/crates/download)
   Compiling maxminddb v0.32.0
   Compiling getifaddrs v0.6.2
   Compiling jaq-json v2.0.3
   Compiling tun-rs v2.8.16 (/private/tmp/concord/vendor/tun-rs)
   Compiling concord-rules v0.1.1 (/private/tmp/concord/crates/rules)
   Compiling rquickjs v0.15.0
   Compiling concord-dns v0.1.1 (/private/tmp/concord/crates/dns)
   Compiling concord-mitm v0.1.1 (/private/tmp/concord/crates/mitm)
   Compiling concord-tun v0.1.1 (/private/tmp/concord/crates/tun)
   Compiling concord-inbound v0.1.1 (/private/tmp/concord/crates/inbound)
   Compiling tracing-subscriber v0.3.23
   Compiling concord-message v0.1.1 (/private/tmp/concord/crates/message)
   Compiling tungstenite v0.30.0
   Compiling tikv-jemalloc-sys v0.7.1+5.3.1-0-g81034ce1f1373e37dc865038e1bc8eeecf559ce8
   Compiling tokio-tungstenite v0.30.0
   Compiling concord-ipc v0.1.1 (/private/tmp/concord/crates/ipc)
   Compiling tikv-jemallocator v0.7.0
   Compiling concord-proxy v0.1.1 (/private/tmp/concord/crates/proxy)
   Compiling concord-group v0.1.1 (/private/tmp/concord/crates/group)
   Compiling concord-mesh v0.1.1 (/private/tmp/concord/crates/mesh)
   Compiling concord-tunnel v0.1.1 (/private/tmp/concord/crates/tunnel)
   Compiling concord-engine v0.1.1 (/private/tmp/concord/crates/engine)
   Compiling concord-api v0.1.1 (/private/tmp/concord/crates/api)
   Compiling concord-rpc v0.1.1 (/private/tmp/concord/crates/rpc)
   Compiling concord-ffi v0.1.1 (/private/tmp/concord/crates/ffi)
   Compiling concord-controller v0.1.1 (/private/tmp/concord/crates/controller)
   Compiling concord-embed v0.1.1 (/private/tmp/concord/crates/embed)
   Compiling concord-ios v0.1.1 (/private/tmp/concord/bins/ios)
    Finished `release` profile [optimized] target(s) in 18m 47s
```
## core error 摘录
```
```
## tunnel 日志尾部（最后 80 行）
```
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:3626:23: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
            stateLock.unlock()
                      ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:3979:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:3994:19: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.unlock()
                  ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^

SwiftDriver\ Compilation FlClashTunnel normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-Swift-Compilation -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashTunnel -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -application-extension -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -F . -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel -no-emit-module-separately-wmo

SwiftDriverJobDiscovery normal arm64 Compiling ConcordCore.swift, ConfigSanitizer.swift, PacketTunnelProvider.swift (in target 'FlClashTunnel' from project 'FlClashTunnel')

SwiftDriver\ Compilation\ Requirements FlClashTunnel normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-Swift-Compilation-Requirements -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashTunnel -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -application-extension -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -F . -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel -no-emit-module-separately-wmo

SwiftMergeGeneratedHeaders /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources/FlClashTunnel-Swift.h /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-Swift.h (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-swiftHeaderTool -arch arm64 /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel-Swift.h -o /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/DerivedSources/FlClashTunnel-Swift.h

Copy /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftmodule (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.swiftmodule

Copy /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftdoc (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.swiftdoc

Copy /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.abi.json /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.abi.json (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.abi.json /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/arm64-apple-ios.abi.json

Copy /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftsourceinfo (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo

Ld /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel normal (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang -Xlinker -reproducible -target arm64-apple-ios17.0 -isysroot /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -Os -L/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -L/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -L/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel -F/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -F/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos -F. -filelist /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.LinkFileList -Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -rpath -Xlinker @executable_path/../../Frameworks -dead_strip -Xlinker -object_path_lto -Xlinker /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_lto.o -Xlinker -dependency_info -Xlinker /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_dependency_info.dat -e _NSExtensionMain -fapplication-extension -fobjc-link-runtime -L/Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/iphoneos -L/usr/lib/swift -Xlinker -add_ast_path -Xlinker /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.swiftmodule -framework NetworkExtension -lconcord_ios -framework Security -framework SystemConfiguration -framework CoreFoundation -framework CFNetwork -framework Network -lc++ -lresolv -lz -lsqlite3 -o /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel

ExtractAppIntentsMetadata (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor --toolchain-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --module-name FlClashTunnel --sdk-root /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk --xcode-version 16F6 --platform-family iOS --deployment-target 17.0 --bundle-identifier app.ursamajor7300.green9845.tunnel --output /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex --target-triple arm64-apple-ios17.0 --binary-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel --dependency-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_dependency_info.dat --stringsdata-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/ExtractedAppShortcutsMetadata.stringsdata --source-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftFileList --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyMetadataFileList --static-metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyStaticMetadataFileList --swift-const-vals-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftConstValuesFileList --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization
2027-01-02 07:15:54.093 appintentsmetadataprocessor[43365:103092] Starting appintentsmetadataprocessor export
2027-01-02 07:15:54.106 appintentsmetadataprocessor[43365:103092] warning: Metadata extraction skipped. No AppIntents.framework dependency found.

GenerateDSYMFile /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex.dSYM /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/dsymutil /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel -o /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex.dSYM

AppIntentsSSUTraining (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsnltrainingprocessor --infoplist-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/Info.plist --temp-dir-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/ssu --bundle-id app.ursamajor7300.green9845.tunnel --product-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex --extracted-metadata-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/Metadata.appintents --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyMetadataFileList --archive-ssu-assets
2027-01-02 07:15:54.150 appintentsnltrainingprocessor[43419:103199] Parsing options for appintentsnltrainingprocessor
2027-01-02 07:15:54.152 appintentsnltrainingprocessor[43419:103199] No AppShortcuts found - Skipping.

RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    builtin-RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex

Touch /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /usr/bin/touch -c /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex

note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashTunnel' from project 'FlClashTunnel')
** BUILD SUCCEEDED **

```
## tunnel error 摘录
```
```
## flutter-create 日志尾部（最后 80 行）
```
Recreating project ....
  ios/Runner.xcworkspace/contents.xcworkspacedata (created)
  ios/Runner.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist (created)
  ios/Runner.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings (created)
  ios/RunnerTests/RunnerTests.swift (created)
  ios/Runner/Info.plist (created)
  ios/Runner/Runner-Bridging-Header.h (created)
  ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@2x.png (created)
  ios/Runner/Assets.xcassets/LaunchImage.imageset/README.md (created)
  ios/Runner/Assets.xcassets/LaunchImage.imageset/Contents.json (created)
  ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@3x.png (created)
  ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@1x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@3x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@3x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-83.5x83.5@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@1x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-76x76@1x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-76x76@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@3x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@3x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@2x.png (created)
  ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@1x.png (created)
  ios/Runner/Base.lproj/LaunchScreen.storyboard (created)
  ios/Runner/Base.lproj/Main.storyboard (created)
  ios/Runner.xcodeproj/project.xcworkspace/contents.xcworkspacedata (created)
  ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/IDEWorkspaceChecks.plist (created)
  ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings (created)
  ios/Runner.xcodeproj/project.pbxproj (created)
  ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme (created)
  ios/Flutter/Debug.xcconfig (created)
  ios/Flutter/Release.xcconfig (created)
  ios/Flutter/AppFrameworkInfo.plist (created)
  ios/.gitignore (created)
  fl_clash.iml (created)
  .idea/runConfigurations/main_dart.xml (created)
  .idea/libraries/Dart_SDK.xml (created)
  .idea/libraries/KotlinJavaRuntime.xml (created)
  .idea/modules.xml (created)
  .idea/workspace.xml (created)
  test/widget_test.dart (created)
Got dependencies.
Wrote 45 files.

All done!
You can find general documentation for Flutter at: https://docs.flutter.dev/
Detailed API documentation is available at: https://api.flutter.dev/
If you prefer video documentation, consider: https://www.youtube.com/c/flutterdev

In order to run your application, type:

  $ flutter run

Your application code is in ./lib/main.dart.

```
## flutter-create error 摘录
```
```
## plist-icon 日志尾部（最后 80 行）
```
patched /private/tmp/flclash/ios/Runner/Info.plist (permissions, URL schemes ['clash', 'clashmeta', 'flclash'])
patched /private/tmp/flclash/ios/Runner/Assets.xcassets/AppIcon.appiconset (Icon-1024.png from assets/images/icon.png)
verified /private/tmp/flclash/ios/Runner/SceneDelegate.swift (shortcut + deep-link forwarding)
```
## plist-icon error 摘录
```
```
## pubget 日志尾部（最后 80 行）
```
Resolving dependencies...
Downloading packages...
  _fe_analyzer_shared 103.0.0 (112.0.0 available)
  analyzer 13.3.0 (14.8.0 available)
  build 4.0.11 (5.0.0 available)
  build_config 1.3.3 (1.4.0 available)
  build_runner 2.16.1 (2.17.2 available)
  built_collection 5.1.2 (6.0.0 available)
  code_assets 1.2.1 (2.2.0 available)
  cross_file 0.3.5+5 (0.4.1 available)
  freezed 4.0.1 (4.0.3 available)
  material_color_utilities 0.13.0 (0.13.1 available)
  native_toolchain_c 0.19.3 (0.19.7 available)
  native_toolchain_rust 1.0.6 (1.2.0 available)
  objective_c 9.5.0 (9.6.4 available)
  shared_preferences_foundation 2.5.7 (2.6.2 available)
  source_gen 4.2.4 (4.3.1 available)
  test 1.32.0 (1.34.0 available)
  test_api 0.7.14 (0.7.16 available)
  test_core 0.6.20 (0.6.22 available)
  vector_math 2.4.3 (2.4.4 available)
  xml 7.2.0 (7.4.0 available)
Got dependencies!
20 packages have newer versions incompatible with dependency constraints.
Try `flutter pub outdated` for more information.
```
## pubget error 摘录
```
```
## analyze 日志尾部（最后 80 行）
```
Analyzing 2 items...                                            

warning • The declaration '_requireEffectiveConfig' isn't referenced. Try removing the declaration of '_requireEffectiveConfig' • lib/core/ios_backend.dart:487:8 • unused_element
warning • The field doesn't override an inherited getter or setter. Try updating this class to match the superclass, or removing the override annotation • lib/core/ios_backend.dart:3424:7 • override_on_non_overriding_member
warning • Returning a 'Future' without 'await' inside a try block. Try adding an 'await' • lib/core/ios_backend.dart:3536:9 • unawaited_return_in_try_block
   info • 'package:flutter/material.dart' is deprecated and shouldn't be used. Use package:material_ui/material_ui.dart instead. This feature was deprecated after v3.47.0-0.0.pre. Try replacing the use of the deprecated member with the replacement • lib/views/ios_access.dart:5:1 • deprecated_member_use

4 issues found. (ran in 17.8s)
```
## analyze error 摘录
```
```
## flutter-config 日志尾部（最后 80 行）
```
Warning: Building for device with codesigning disabled. You will have to manually codesign before deploying to device.
Building app.ursamajor7300.green9845 for device (ios-release)...
```
## flutter-config error 摘录
```
```
## flutter-build 日志尾部（最后 80 行）
```
    export __IS_NOT_SIMULATOR\=YES
    export __IS_NOT_SIMULATOR_simulator\=NO
    export arch\=undefined_arch
    export variant\=normal
    /bin/sh -c /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Script-3B06AD1E1E4923F5004D2608.sh

GenerateDSYMFile /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app.dSYM /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Runner (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/dsymutil /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Runner -o /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app.dSYM

ExtractAppIntentsMetadata (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor --toolchain-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --module-name Runner --sdk-root /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk --xcode-version 16F6 --platform-family iOS --deployment-target 17.0 --bundle-identifier app.ursamajor7300.green9845 --output /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app --target-triple arm64-apple-ios17.0 --binary-file /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Runner --dependency-file /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Objects-normal/arm64/Runner_dependency_info.dat --stringsdata-file /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Objects-normal/arm64/ExtractedAppShortcutsMetadata.stringsdata --source-file-list /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Objects-normal/arm64/Runner.SwiftFileList --metadata-file-list /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Runner.DependencyMetadataFileList --static-metadata-file-list /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Runner.DependencyStaticMetadataFileList --swift-const-vals-list /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Objects-normal/arm64/Runner.SwiftConstValuesFileList --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization
2027-01-02 07:19:57.068 appintentsmetadataprocessor[53946:131287] Starting appintentsmetadataprocessor export
2027-01-02 07:19:57.192 appintentsmetadataprocessor[53946:131287] Writing Metadata.appintents
2027-01-02 07:19:57.192 appintentsmetadataprocessor[53946:131287] Metadata root: /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Metadata.appintents

CopySwiftLibs /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    builtin-swiftStdLibTool --copy --verbose --scan-executable /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Runner --scan-folder /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Frameworks --scan-folder /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/PlugIns --scan-folder /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/SystemExtensions --scan-folder /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Extensions --platform iphoneos --toolchain /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --destination /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Frameworks --strip-bitcode --strip-bitcode-tool /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/bitcode_strip --emit-dependency-info /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/SwiftStdLibToolInputDependencies.dep --filter-for-swift-os
Ignoring --strip-bitcode because --sign was not passed

AppIntentsSSUTraining (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsnltrainingprocessor --infoplist-path /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Info.plist --temp-dir-path /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/ssu --bundle-id app.ursamajor7300.green9845 --product-path /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app --extracted-metadata-path /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Metadata.appintents --metadata-file-list /tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/Runner.DependencyMetadataFileList --archive-ssu-assets
2027-01-02 07:19:57.234 appintentsnltrainingprocessor[53957:131316] Parsing options for appintentsnltrainingprocessor
2027-01-02 07:19:57.236 appintentsnltrainingprocessor[53957:131316] Starting AppIntents SSU YAML Generation
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.255 appintentsnltrainingprocessor[53957:131316] Training '开启或关闭 ${+applicationName}|切换 ${+applicationName}' for Base
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training '开启或关闭 ${+applicationName}|切换 ${+applicationName}' for en
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training '开启 ${+applicationName}|打开 ${+applicationName} 代理' for Base
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training '开启 ${+applicationName}|打开 ${+applicationName} 代理' for en
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training '关闭 ${+applicationName}|停止 ${+applicationName} 代理' for Base
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training '关闭 ${+applicationName}|停止 ${+applicationName} 代理' for en
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training Negative Phrases '' for Base
2027-01-02 07:19:57.256 appintentsnltrainingprocessor[53957:131316] Training Negative Phrases '' for en
2027-01-02 07:19:57.257 appintentsnltrainingprocessor[53957:131316] Application name 'FlClash' for Base
2027-01-02 07:19:57.257 appintentsnltrainingprocessor[53957:131316] Application name 'FlClash' for en
2027-01-02 07:19:57.282 appintentsnltrainingprocessor[53957:131316] Generated AppIntents SSU YAML files in file:///tmp/flclash-derived/Build/Intermediates.noindex/Runner.build/Release-iphoneos/Runner.build/ssu/
2027-01-02 07:19:57.283 appintentsnltrainingprocessor[53957:131316] Copied AppIntents SSU YAML files to file:///tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Metadata.appintents/
Archiving all locales.
[------------------------------------------------------------] 0% archiving en[🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢------------------------------] 50% archived en[🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢------------------------------] 50% archiving Base[🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢] 100% archived Base[🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢🁢] 100% archived 2 locales/tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Metadata.appintents/nlu
/tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Metadata.appintents/nlu/df4c9d3a9d2457098387710a7ed948e3.version
/tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Base.lproj/nlu.appintents
/tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app/Base.lproj/nlu.appintents/2dd048420f4d1e3b6e91e8bd814614ae.version


RegisterExecutionPolicyException /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    builtin-RegisterExecutionPolicyException /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app

Validate /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    builtin-validationUtility /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app -validate-for-store -infoplist-subpath Info.plist

Touch /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app (in target 'Runner' from project 'Runner')
    cd /tmp/flclash/ios
    /usr/bin/touch -c /tmp/flclash-derived/Build/Products/Release-iphoneos/Runner.app

note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'url_launcher_ios' from project 'url_launcher_ios')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'sqflite_darwin' from project 'sqflite_darwin')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'shared_preferences_foundation' from project 'shared_preferences_foundation')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'package_info_plus' from project 'package_info_plus')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'mobile_scanner' from project 'mobile_scanner')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'integration_test' from project 'integration_test')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'image_picker_ios' from project 'image_picker_ios')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'file_picker_darwin' from project 'file_picker_darwin')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'Runner' from project 'Runner')
note: Run script build phase 'Run Script' will be run during every build because the option to run the script phase "Based on dependency analysis" is unchecked. (in target 'Runner' from project 'Runner')
note: Run script build phase 'Thin Binary' will be run during every build because the option to run the script phase "Based on dependency analysis" is unchecked. (in target 'Runner' from project 'Runner')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'FlutterGeneratedPluginSwiftPackage' from project 'FlutterGeneratedPluginSwiftPackage')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-Owholemodule, expected -Onone (in target 'FlutterFramework' from project 'FlutterFramework')
** BUILD SUCCEEDED **

```
## flutter-build error 摘录
```
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
2027-01-02 07:19:57.244 appintentsnltrainingprocessor[53957:131316] error: Unable to parse extract.actionsdata
```
