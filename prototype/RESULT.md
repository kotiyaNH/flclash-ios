# FlClash iOS 原型构建结果

- 结论：❌ 未通过，见下方各步结果与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52461394864
- 触发提交: 7ba18e0423f1b5c76a7527c441a819fddb99f608
- runner: macos-26（GitHub 免费通道）
- 时间（UTC）: 2026-12-29 06:37:29
- concord commit: 7305c410cbba7d09e75aef7f9e74c8cf85f375c3 2026-12-25 refactor(engine): save a host's profile as it was given

## 各步结果（skipped=前置失败未跑）
- 克隆 concord: success
- Rust 工具链: success
- 核心静态库 concord-ios: failure
- geo 数据: success
- 源码/entitlements 预检: success
- XcodeGen: success
- xcodebuild 未签名: failure
- 打包 IPA: skipped
- 验包: skipped

## 环境
```
ProductName:		macOS
ProductVersion:		15.8.3
BuildVersion:		24H241
Xcode 16.4
Build version 16F6
arm64
cmake version 4.5.1
toolchain=1.100.0
rustc 1.100.0 (0ef1bc386 2026-11-09)
无桥接头（假定 @_silgen_name 声明）
```
## 核心静态库
```
libconcord_ios.a bytes=117418688
Non-fat file: /tmp/concord/target/aarch64-apple-ios/release/libconcord_ios.a is architecture: arm64
-- concord_* 导出符号 --
0000000000009398 T _concord_memory_pressure
0000000000009458 T _concord_start
00000000003d21ac T _concord_adopt_fd
00000000003d2320 T _concord_close
00000000003d239c T _concord_init_dart_api
00000000003d24f8 T _concord_listen
00000000003d32d0 T _concord_listen_stop
00000000003d3350 T _concord_open
00000000003d3408 T _concord_open_callback
00000000003d34c4 T _concord_send
(nm 无输出)
```
## geo 数据
```
geo tag=latest base=https://github.com/MetaCubeX/meta-rules-dat/releases/download include_asn=false
total 23592
-rw-r--r--  1 runner  staff   7.3M Dec 29 06:37 Country.mmdb
-rw-r--r--  1 runner  staff    79B Dec 29 06:37 Country.mmdb.sha256sum
-rw-r--r--  1 runner  staff   4.2M Dec 29 06:37 GeoSite.dat
-rw-r--r--  1 runner  staff    78B Dec 29 06:37 GeoSite.dat.sha256sum
fded1433834a974a398e7c8f2841246df152badbbb69264e4c14b24b98a63a66  Country.mmdb
7c52dd8f1085a863529743896badb8a034b37b28f66f783dd62215b1f5c514e8  GeoSite.dat
```
## 验包与体积
```
(未验包)
```
## core 日志尾部（最后 80 行）
```
   Compiling bon v3.11.0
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
   Compiling spin v0.12.3
   Compiling sealed v0.7.0
   Compiling bitfield-struct v0.12.1
   Compiling trait-variant v0.1.3
   Compiling duplicate v2.0.1
   Compiling byte_string v1.0.0
   Compiling wildmatch v2.7.0
   Compiling atomic-shim v0.2.0
   Compiling lru_time_cache v0.11.11
   Compiling hex-literal v1.1.0
   Compiling md5 v0.8.1
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling russh v0.65.1
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling easytier-core v2.7.0 (https://github.com/EasyTier/EasyTier?rev=2abb1676b475947e46c527b57acc5f296cb48482#2abb1676)
   Compiling concord-transport v0.1.1 (/private/tmp/concord/crates/transport)
   Compiling concord-net v0.1.1 (/private/tmp/concord/crates/net)
   Compiling lzokay-native v0.2.1
   Compiling jiff-core v0.1.8
   Compiling typed-arena v2.0.2
   Compiling jaq-core v3.1.2
   Compiling jiff v0.2.46
   Compiling concord-tsnet v0.1.1 (/private/tmp/concord/crates/tsnet)
   Compiling bstr v1.13.1
   Compiling regex-bites v0.1.6
   Compiling urlencoding v2.1.3
   Compiling tun-rs v2.8.16 (/private/tmp/concord/vendor/tun-rs)
   Compiling jaq-std v3.0.4
warning: concord-tsnet@0.1.1: the Tailscale library was not built: it is not built for aarch64-apple-ios
warning: concord-tsnet@0.1.1: once that is fixed, `touch crates/tsnet/build.rs`
   Compiling rquickjs-core v0.15.0
   Compiling concord-download v0.1.1 (/private/tmp/concord/crates/download)
   Compiling maxminddb v0.32.0
   Compiling getifaddrs v0.6.2
   Compiling libloading v0.9.0
   Compiling concord-tun v0.1.1 (/private/tmp/concord/crates/tun)
   Compiling hifijson v0.5.0
   Compiling jaq-json v2.0.3
   Compiling concord-rules v0.1.1 (/private/tmp/concord/crates/rules)
   Compiling rquickjs v0.15.0
   Compiling concord-dns v0.1.1 (/private/tmp/concord/crates/dns)
   Compiling simdutf8 v0.1.5
   Compiling concord-mitm v0.1.1 (/private/tmp/concord/crates/mitm)
   Compiling sharded-slab v0.1.7
   Compiling concord-inbound v0.1.1 (/private/tmp/concord/crates/inbound)
   Compiling thread_local v1.1.10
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
    Finished `release` profile [optimized] target(s) in 20m 20s
```
## core error 行摘录
```
```
## xcodegen 日志尾部（最后 80 行）
```
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/runner/work/flclash-ios/flclash-ios/prototype/FlClashPrototype.xcodeproj
```
## xcodegen error 行摘录
```
```
## xcodebuild 日志尾部（最后 80 行）
```
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:937:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:939:19: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.unlock()
                  ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:957:23: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
            stateLock.lock()
                      ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:959:23: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
            stateLock.unlock()
                      ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1098:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1101:19: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.unlock()
                  ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1105:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1106:27: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        defer { stateLock.unlock() }
                          ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1281:19: warning: instance method 'lock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.lock()
                  ^
Foundation.NSLock.lock:2:11: note: 'lock()' declared here
open func lock()}
          ^
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:1292:19: warning: instance method 'unlock' is unavailable from asynchronous contexts; Use async-safe scoped locking instead; this is an error in the Swift 6 language mode
        stateLock.unlock()
                  ^
Foundation.NSLock.unlock:2:11: note: 'unlock()' declared here
open func unlock()}
          ^

Failed frontend command:
/Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -frontend -c /Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/ConcordCore.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftmodule -emit-module-doc-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftdoc -emit-module-source-info-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftsourceinfo -emit-dependencies-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-master.d -emit-const-values-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-master.swiftconstvalues -serialize-diagnostics-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-master.dia -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-Swift.h -emit-abi-descriptor-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.abi.json -target arm64-apple-ios17.0 -Xllvm -aarch64-use-tbi -enable-objc-interop -stack-check -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/concord -no-color-diagnostics -application-extension -g -debug-info-format\=dwarf -dwarf-version\=4 -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -swift-version 5 -enforce-exclusivity\=checked -O -serialize-debugging-options -const-gather-protocols-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel_const_extract_protocols.json -enable-experimental-feature DebugDescriptionMacro -enable-bare-slash-regex -empty-abi-descriptor -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -working-directory -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype -resource-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift -file-compilation-dir /Users/runner/work/flclash-ios/flclash-ios/prototype -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/swift-overrides.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources -module-name FlClashPrototypeTunnel -frontend-parseable-output -disable-clang-spi -target-sdk-version 18.5 -target-sdk-name iphoneos18.5 -external-plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins\#/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin/swift-plugin-server -external-plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/local/lib/swift/host/plugins\#/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin/swift-plugin-server -in-process-plugin-server-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/libSwiftInProcPluginServer.dylib -plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins -plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/local/lib/swift/host/plugins -enable-default-cmo -num-threads 3 -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/ConcordCore.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/PacketTunnelProvider.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/ConcordCore.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/PacketTunnelProvider.o
SwiftDriver\ Compilation FlClashPrototypeTunnel normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-Swift-Compilation -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashPrototypeTunnel -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -application-extension -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F build/concord -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/prototype -no-emit-module-separately-wmo

note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototype' from project 'FlClashPrototype')
** BUILD FAILED **


The following build commands failed:
	CompileSwift normal arm64 (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
	SwiftCompile normal arm64 Compiling\ ConcordCore.swift,\ PacketTunnelProvider.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/ConcordCore.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
	Building project FlClashPrototype with scheme FlClashPrototype and configuration Release
(3 failures)
```
## xcodebuild error 行摘录
```
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:751:43: error: 'NWPath' is ambiguous for type lookup in this context
/Users/runner/work/flclash-ios/flclash-ios/prototype/Tunnel/PacketTunnelProvider.swift:763:28: error: cannot infer contextual base in reference to member 'satisfied'
** BUILD FAILED **
```
注：未签名构建 entitlements 不嵌入包内，签名时按描述文件与
App/Tunnel 两份 .entitlements 规格应用，两份文件随 artifact 上传。
