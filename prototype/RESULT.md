# FlClash iOS 原型构建结果

- 结论：❌ 未通过，见下方各步结果与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52467355699
- 触发提交: 33fc0c77b86206225f3dd2c521a7926042df1806
- runner: macos-26（GitHub 免费通道）
- 时间（UTC）: 2026-12-29 07:07:42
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
-rw-r--r--  1 runner  staff   7.3M Dec 29 07:07 Country.mmdb
-rw-r--r--  1 runner  staff    79B Dec 29 07:07 Country.mmdb.sha256sum
-rw-r--r--  1 runner  staff   4.2M Dec 29 07:07 GeoSite.dat
-rw-r--r--  1 runner  staff    78B Dec 29 07:07 GeoSite.dat.sha256sum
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
   Compiling trait-variant v0.1.3
   Compiling bitfield-struct v0.12.1
   Compiling atomic-shim v0.2.0
   Compiling wildmatch v2.7.0
   Compiling lru_time_cache v0.11.11
   Compiling hex-literal v1.1.0
   Compiling md5 v0.8.1
   Compiling duplicate v2.0.1
   Compiling byte_string v1.0.0
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling russh v0.65.1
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
   Compiling hifijson v0.5.0
   Compiling concord-tun v0.1.1 (/private/tmp/concord/crates/tun)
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
    Finished `release` profile [optimized] target(s) in 18m 05s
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

SwiftMergeGeneratedHeaders /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources/FlClashPrototypeTunnel-Swift.h /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-Swift.h (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-swiftHeaderTool -arch arm64 /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel-Swift.h -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/DerivedSources/FlClashPrototypeTunnel-Swift.h

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftmodule (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.swiftmodule

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftdoc (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.swiftdoc

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.abi.json /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.abi.json (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.abi.json /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/arm64-apple-ios.abi.json

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftsourceinfo (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo

Ld /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/FlClashPrototypeTunnel normal (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang -Xlinker -reproducible -target arm64-apple-ios17.0 -isysroot /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -Os -L/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -L/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -L/Users/runner/work/flclash-ios/flclash-ios/prototype/build/concord -F/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -F/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -Fbuild/concord -filelist /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.LinkFileList -Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -rpath -Xlinker @executable_path/../../Frameworks -dead_strip -Xlinker -object_path_lto -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel_lto.o -Xlinker -dependency_info -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel_dependency_info.dat -e _NSExtensionMain -fapplication-extension -fobjc-link-runtime -L/Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/iphoneos -L/usr/lib/swift -Xlinker -add_ast_path -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.swiftmodule -framework NetworkExtension -lconcord_ios -framework Security -framework SystemConfiguration -framework CoreFoundation -framework CFNetwork -framework Network -lc++ -lresolv -lz -lsqlite3 -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/FlClashPrototypeTunnel

SwiftDriver FlClashPrototype normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-SwiftDriver -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashPrototype -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/prototype -no-emit-module-separately-wmo

SwiftCompile normal arm64 Compiling\ AppSettings.swift,\ ConnectionsView.swift,\ ContentView.swift,\ FlClashApp.swift,\ HomeView.swift,\ LogsView.swift,\ Models.swift,\ ProfileStore.swift,\ ProfilesView.swift,\ ProxiesView.swift,\ SettingsView.swift,\ Theme.swift,\ ToolsView.swift,\ TunnelManager.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/AppSettings.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ConnectionsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ContentView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/FlClashApp.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/HomeView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/LogsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Models.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfileStore.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfilesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProxiesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/SettingsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Theme.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ToolsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/TunnelManager.swift (in target 'FlClashPrototype' from project 'FlClashPrototype')
CompileSwift normal arm64 (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    
/Users/runner/work/flclash-ios/flclash-ios/prototype/App/SettingsView.swift:105:25: error: cannot assign through subscript: 'settings' is a get-only property
                settings[keyPath: keyPath] = newValue
                ~~~~~~~~^
/Users/runner/work/flclash-ios/flclash-ios/prototype/App/TunnelManager.swift:248:17: warning: result of 'try?' is unused
                try? await refreshMode()
                ^~~~~~~~~~~~~~~~~~~~~~~~

Failed frontend command:
/Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -frontend -c /Users/runner/work/flclash-ios/flclash-ios/prototype/App/AppSettings.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ConnectionsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ContentView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/FlClashApp.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/HomeView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/LogsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Models.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfileStore.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfilesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProxiesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/SettingsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Theme.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ToolsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/TunnelManager.swift -supplementary-output-file-map /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/supplementaryOutputs-1 -target arm64-apple-ios17.0 -Xllvm -aarch64-use-tbi -enable-objc-interop -stack-check -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -no-color-diagnostics -g -debug-info-format\=dwarf -dwarf-version\=4 -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -swift-version 5 -enforce-exclusivity\=checked -O -serialize-debugging-options -const-gather-protocols-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_const_extract_protocols.json -enable-experimental-feature DebugDescriptionMacro -enable-bare-slash-regex -empty-abi-descriptor -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -working-directory -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype -resource-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift -file-compilation-dir /Users/runner/work/flclash-ios/flclash-ios/prototype -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/swift-overrides.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources -module-name FlClashPrototype -frontend-parseable-output -disable-clang-spi -target-sdk-version 18.5 -target-sdk-name iphoneos18.5 -external-plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins\#/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin/swift-plugin-server -external-plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/local/lib/swift/host/plugins\#/Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin/swift-plugin-server -in-process-plugin-server-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/libSwiftInProcPluginServer.dylib -plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins -plugin-path /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/local/lib/swift/host/plugins -enable-default-cmo -num-threads 3 -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/AppSettings.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ConnectionsView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ContentView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashApp.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/HomeView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/LogsView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/Models.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProfileStore.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProfilesView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProxiesView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/SettingsView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/Theme.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ToolsView.o -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/TunnelManager.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/AppSettings.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ConnectionsView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ContentView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashApp.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/HomeView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/LogsView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/Models.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProfileStore.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProfilesView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ProxiesView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/SettingsView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/Theme.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ToolsView.o -index-unit-output-path /FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/TunnelManager.o
SwiftDriver\ Compilation FlClashPrototype normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-Swift-Compilation -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashPrototype -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/prototype -no-emit-module-separately-wmo

GenerateDSYMFile /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex.dSYM /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/FlClashPrototypeTunnel (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/dsymutil /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/FlClashPrototypeTunnel -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex.dSYM

ExtractAppIntentsMetadata (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor --toolchain-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --module-name FlClashPrototypeTunnel --sdk-root /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk --xcode-version 16F6 --platform-family iOS --deployment-target 17.0 --bundle-identifier com.lalve.livecontainer.tunnel --output /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex --target-triple arm64-apple-ios17.0 --binary-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/FlClashPrototypeTunnel --dependency-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel_dependency_info.dat --stringsdata-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/ExtractedAppShortcutsMetadata.stringsdata --source-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.SwiftFileList --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel.DependencyMetadataFileList --static-metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel.DependencyStaticMetadataFileList --swift-const-vals-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/Objects-normal/arm64/FlClashPrototypeTunnel.SwiftConstValuesFileList --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization
2026-12-29 07:07:35.292 appintentsmetadataprocessor[42830:104290] Starting appintentsmetadataprocessor export
2026-12-29 07:07:35.307 appintentsmetadataprocessor[42830:104290] warning: Metadata extraction skipped. No AppIntents.framework dependency found.

AppIntentsSSUTraining (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsnltrainingprocessor --infoplist-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/Info.plist --temp-dir-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/ssu --bundle-id com.lalve.livecontainer.tunnel --product-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex --extracted-metadata-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex/Metadata.appintents --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototypeTunnel.build/FlClashPrototypeTunnel.DependencyMetadataFileList --archive-ssu-assets
2026-12-29 07:07:35.344 appintentsnltrainingprocessor[42833:104326] Parsing options for appintentsnltrainingprocessor
2026-12-29 07:07:35.347 appintentsnltrainingprocessor[42833:104326] No AppShortcuts found - Skipping.

RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex

Touch /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /usr/bin/touch -c /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex

note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototype' from project 'FlClashPrototype')
** BUILD FAILED **


The following build commands failed:
	CompileSwift normal arm64 (in target 'FlClashPrototype' from project 'FlClashPrototype')
	SwiftCompile normal arm64 Compiling\ AppSettings.swift,\ ConnectionsView.swift,\ ContentView.swift,\ FlClashApp.swift,\ HomeView.swift,\ LogsView.swift,\ Models.swift,\ ProfileStore.swift,\ ProfilesView.swift,\ ProxiesView.swift,\ SettingsView.swift,\ Theme.swift,\ ToolsView.swift,\ TunnelManager.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/AppSettings.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ConnectionsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ContentView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/FlClashApp.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/HomeView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/LogsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Models.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfileStore.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProfilesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ProxiesView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/SettingsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Theme.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/ToolsView.swift /Users/runner/work/flclash-ios/flclash-ios/prototype/App/TunnelManager.swift (in target 'FlClashPrototype' from project 'FlClashPrototype')
	Building project FlClashPrototype with scheme FlClashPrototype and configuration Release
(3 failures)
```
## xcodebuild error 行摘录
```
/Users/runner/work/flclash-ios/flclash-ios/prototype/App/SettingsView.swift:105:25: error: cannot assign through subscript: 'settings' is a get-only property
** BUILD FAILED **
```
注：未签名构建 entitlements 不嵌入包内，签名时按描述文件与
App/Tunnel 两份 .entitlements 规格应用，两份文件随 artifact 上传。
