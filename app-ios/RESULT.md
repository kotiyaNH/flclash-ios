# FlClash iOS 原版 UI 构建结果

- 结论：❌ 未通过，见下方各步与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52516289005
- 触发提交: bc84031f3218e3870d1d25fb9589743bda524f46
- runner: macos-15
- 时间（UTC）: 2026-12-29 12:25:44

## 各步结果
- concord 克隆: success
- Rust 工具链: success
- 核心静态库: success
- geo: success
- 隧道 appex: success
- 上游+overlay: success
- Flutter 安装: success
- Flutter 构建: failure
- 打包: skipped
- 验包: skipped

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
Engine • hash c2f14115add05f48beb96e5b5fbd13086b6e8dd7 (revision 9512202666) (19 days ago) • 2026-12-10 00:27:21.000Z
Tools • Dart 3.14.3 • DevTools 2.61.0
```
## overlay
```
(无)
```
## upstream 日志尾部（最后 80 行）
```
Cloning into '/tmp/flclash'...
Updating files:   0% (1/1706)Updating files:   1% (18/1706)Updating files:   2% (35/1706)Updating files:   3% (52/1706)Updating files:   4% (69/1706)Updating files:   5% (86/1706)Updating files:   6% (103/1706)Updating files:   7% (120/1706)Updating files:   8% (137/1706)Updating files:   9% (154/1706)Updating files:  10% (171/1706)Updating files:  11% (188/1706)Updating files:  12% (205/1706)Updating files:  13% (222/1706)Updating files:  14% (239/1706)Updating files:  15% (256/1706)Updating files:  16% (273/1706)Updating files:  17% (291/1706)Updating files:  18% (308/1706)Updating files:  19% (325/1706)Updating files:  20% (342/1706)Updating files:  21% (359/1706)Updating files:  22% (376/1706)Updating files:  23% (393/1706)Updating files:  24% (410/1706)Updating files:  25% (427/1706)Updating files:  26% (444/1706)Updating files:  27% (461/1706)Updating files:  28% (478/1706)Updating files:  29% (495/1706)Updating files:  30% (512/1706)Updating files:  31% (529/1706)Updating files:  32% (546/1706)Updating files:  33% (563/1706)Updating files:  34% (581/1706)Updating files:  35% (598/1706)Updating files:  36% (615/1706)Updating files:  37% (632/1706)Updating files:  38% (649/1706)Updating files:  39% (666/1706)Updating files:  40% (683/1706)Updating files:  41% (700/1706)Updating files:  42% (717/1706)Updating files:  43% (734/1706)Updating files:  44% (751/1706)Updating files:  45% (768/1706)Updating files:  46% (785/1706)Updating files:  47% (802/1706)Updating files:  48% (819/1706)Updating files:  49% (836/1706)Updating files:  50% (853/1706)Updating files:  51% (871/1706)Updating files:  52% (888/1706)Updating files:  53% (905/1706)Updating files:  54% (922/1706)Updating files:  55% (939/1706)Updating files:  56% (956/1706)Updating files:  57% (973/1706)Updating files:  58% (990/1706)Updating files:  59% (1007/1706)Updating files:  60% (1024/1706)Updating files:  61% (1041/1706)Updating files:  62% (1058/1706)Updating files:  63% (1075/1706)Updating files:  64% (1092/1706)Updating files:  65% (1109/1706)Updating files:  66% (1126/1706)Updating files:  67% (1144/1706)Updating files:  68% (1161/1706)Updating files:  69% (1178/1706)Updating files:  70% (1195/1706)Updating files:  71% (1212/1706)Updating files:  72% (1229/1706)Updating files:  73% (1246/1706)Updating files:  74% (1263/1706)Updating files:  75% (1280/1706)Updating files:  76% (1297/1706)Updating files:  77% (1314/1706)Updating files:  78% (1331/1706)Updating files:  79% (1348/1706)Updating files:  80% (1365/1706)Updating files:  81% (1382/1706)Updating files:  82% (1399/1706)Updating files:  83% (1416/1706)Updating files:  84% (1434/1706)Updating files:  85% (1451/1706)Updating files:  86% (1468/1706)Updating files:  87% (1485/1706)Updating files:  88% (1502/1706)Updating files:  89% (1519/1706)Updating files:  90% (1536/1706)Updating files:  91% (1553/1706)Updating files:  92% (1570/1706)Updating files:  93% (1587/1706)Updating files:  94% (1604/1706)Updating files:  95% (1621/1706)Updating files:  96% (1638/1706)Updating files:  97% (1655/1706)Updating files:  98% (1672/1706)Updating files:  99% (1689/1706)Updating files: 100% (1706/1706)Updating files: 100% (1706/1706), done.
HEAD is now at 3bd22c49 perf(site): keep a phone's frames short, stop a flick at each scene and match the app's dashboard
Submodule 'concord' (git@github.com:concord-net/concord.git) registered for path 'concord'
Submodule 'plugins/prism_ui' (git@github.com:chen08209/prism_ui.git) registered for path 'plugins/prism_ui'
Cloning into '/private/tmp/flclash/concord'...
Cloning into '/private/tmp/flclash/plugins/prism_ui'...
From https://github.com/concord-net/concord
 * branch            75f4014f32e149732979cf167485820199263400 -> FETCH_HEAD
Submodule path 'concord': checked out '75f4014f32e149732979cf167485820199263400'
From https://github.com/chen08209/prism_ui
 * branch            c661c8040033daac613f12e8bedae0f4d061e69f -> FETCH_HEAD
Submodule path 'plugins/prism_ui': checked out 'c661c8040033daac613f12e8bedae0f4d061e69f'
patched pubspec.yaml
patched pubspec.yaml
patched lib/common/system.dart
patched lib/common/system.dart
patched lib/main.dart
patched lib/core/core.dart
patched lib/core/controller.dart
patched lib/views/tools.dart
patched lib/views/tools.dart
patched lib/views/tools.dart (IosAccessItem)
patched lib/enum/enum.dart
patched lib/enum/enum.dart
patched lib/enum/enum.dart
patched lib/models/config.dart
overlay applied
```
## 验包
```
(未验包)
```
## core 日志尾部（最后 80 行）
```
   Compiling stun_codec v0.4.0
   Compiling toml v1.2.0+spec-1.1.0
   Compiling typed-builder v0.21.2
   Compiling smoltcp v0.14.0
   Compiling prefix-trie v0.10.2
   Compiling ip_network_table v0.2.0
   Compiling reed-solomon-erasure v6.0.0
   Compiling zerocopy v0.7.35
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
   Compiling russh-util v0.52.0
   Compiling sendfd v0.4.5
   Compiling sealed v0.7.0
   Compiling bitfield-struct v0.12.1
   Compiling trait-variant v0.1.3
   Compiling spin v0.12.3
   Compiling russh v0.65.1
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling easytier-core v2.7.0 (https://github.com/EasyTier/EasyTier?rev=2abb1676b475947e46c527b57acc5f296cb48482#2abb1676)
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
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
    Finished `release` profile [optimized] target(s) in 18m 25s
```
## core error 摘录
```
```
## tunnel 日志尾部（最后 80 行）
```
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:2077:27: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        defer { stateLock.unlock() }
                          ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:2376:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/Tunnel/PacketTunnelProvider.swift:2387:19: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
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
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor --toolchain-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --module-name FlClashTunnel --sdk-root /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk --xcode-version 16F6 --platform-family iOS --deployment-target 17.0 --bundle-identifier com.lalve.livecontainer.tunnel --output /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex --target-triple arm64-apple-ios17.0 --binary-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel --dependency-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel_dependency_info.dat --stringsdata-file /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/ExtractedAppShortcutsMetadata.stringsdata --source-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftFileList --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyMetadataFileList --static-metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyStaticMetadataFileList --swift-const-vals-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/Objects-normal/arm64/FlClashTunnel.SwiftConstValuesFileList --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization
2026-12-29 12:22:23.380 appintentsmetadataprocessor[43970:103748] Starting appintentsmetadataprocessor export
2026-12-29 12:22:23.384 appintentsmetadataprocessor[43970:103748] warning: Metadata extraction skipped. No AppIntents.framework dependency found.

GenerateDSYMFile /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex.dSYM /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/dsymutil /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/FlClashTunnel -o /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex.dSYM

AppIntentsSSUTraining (in target 'FlClashTunnel' from project 'FlClashTunnel')
    cd /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsnltrainingprocessor --infoplist-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/Info.plist --temp-dir-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/ssu --bundle-id com.lalve.livecontainer.tunnel --product-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex --extracted-metadata-path /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Products/Release-iphoneos/FlClashTunnel.appex/Metadata.appintents --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/app-ios/build-tunnel/derived/Build/Intermediates.noindex/FlClashTunnel.build/Release-iphoneos/FlClashTunnel.build/FlClashTunnel.DependencyMetadataFileList --archive-ssu-assets
2026-12-29 12:22:23.419 appintentsnltrainingprocessor[43972:103751] Parsing options for appintentsnltrainingprocessor
2026-12-29 12:22:23.420 appintentsnltrainingprocessor[43972:103751] No AppShortcuts found - Skipping.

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

warning • Unused import: 'dart:convert'. Try removing the import directive • lib/core/ios_backend.dart:2:8 • unused_import
  error • The imported library 'api/event_dto.dart' can't have a part-of directive. Try importing the library that the part is a part of • lib/core/ios_backend.dart:14:8 • import_of_non_library
  error • The imported library 'api/mesh_dto.dart' can't have a part-of directive. Try importing the library that the part is a part of • lib/core/ios_backend.dart:15:8 • import_of_non_library
  error • The imported library 'api/mitm_query_dto.dart' can't have a part-of directive. Try importing the library that the part is a part of • lib/core/ios_backend.dart:16:8 • import_of_non_library
warning • The value of the field '_backend' isn't used. Try removing the field, or using it • lib/core/ios_backend.dart:86:24 • unused_field
warning • The value of the field '_usageRecording' isn't used. Try removing the field, or using it • lib/core/ios_backend.dart:102:8 • unused_field
   info • Use the null-aware marker '?' rather than a null check via an 'if'. Try using '?' • lib/core/ios_backend.dart:451:7 • use_null_aware_elements
   info • Use the null-aware marker '?' rather than a null check via an 'if'. Try using '?' • lib/core/ios_backend.dart:452:7 • use_null_aware_elements
   info • 'package:flutter/material.dart' is deprecated and shouldn't be used. Use package:material_ui/material_ui.dart instead. This feature was deprecated after v3.47.0-0.0.pre. Try replacing the use of the deprecated member with the replacement • lib/views/ios_access.dart:2:1 • deprecated_member_use
   info • 'value' is deprecated and shouldn't be used. Use initialValue instead. This will set the initial value for the form field. This feature was deprecated after v3.33.0-1.0.pre. Try replacing the use of the deprecated member with the replacement • lib/views/ios_access.dart:98:19 • deprecated_member_use
   info • 'value' is deprecated and shouldn't be used. Use initialValue instead. This will set the initial value for the form field. This feature was deprecated after v3.33.0-1.0.pre. Try replacing the use of the deprecated member with the replacement • lib/views/ios_access.dart:121:19 • deprecated_member_use

11 issues found. (ran in 11.3s)
```
## analyze error 摘录
```
```
## flutter-build 日志尾部（最后 80 行）
```
Warning: Building for device with codesigning disabled. You will have to manually codesign before deploying to device.
Building com.lalve.livecontainer for device (ios-release)...
Running Xcode build...                                          
Xcode build done.                                           67.2s
Failed to build iOS app
════════════════════════════════════════════════════════════════════════════════
Building a deployable iOS app requires a selected Development Team with a 
Provisioning Profile. Please ensure that a Development Team is selected by:
  1- Open the Flutter project's Xcode target with
       open ios/Runner.xcworkspace
  2- Select the 'Runner' project in the navigator then the 'Runner' target
     in the project settings
  3- Make sure a 'Development Team' is selected under Signing & Capabilities > Team. 
     You may need to:
         - Log in with your Apple ID in Xcode first
         - Ensure you have a valid unique Bundle ID
         - Register your device with your Apple Developer Account
         - Let Xcode automatically provision a profile for your app
  4- Build or run your project again

For more information, please visit:
  https://flutter.dev/to/ios-development-team

Or run on an iOS simulator without code signing
════════════════════════════════════════════════════════════════════════════════
Encountered error while building for device.
```
## flutter-build error 摘录
```
```
