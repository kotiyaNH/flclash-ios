# FlClash iOS 原型构建结果

- 结论：❌ 未通过，见下方各步结果与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/53118477757
- 触发提交: c94e3aff3349343451bcdd40a2c7f9ad565a9d8d
- runner: macos-15（GitHub 免费通道）
- 时间（UTC）: 2027-01-01 09:43:04
- concord commit: 7305c410cbba7d09e75aef7f9e74c8cf85f375c3 2026-12-25 refactor(engine): save a host's profile as it was given

## 各步结果（skipped=前置失败未跑）
- 克隆 concord: success
- Rust 工具链: success
- 核心静态库 concord-ios: success
- geo 数据: success
- 源码/entitlements 预检: success
- XcodeGen: success
- xcodebuild 未签名: success
- 打包 IPA: success
- 验包: failure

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
total 23616
-rw-r--r--  1 runner  staff   7.3M Jan  1 09:41 Country.mmdb
-rw-r--r--  1 runner  staff    79B Jan  1 09:41 Country.mmdb.sha256sum
-rw-r--r--  1 runner  staff   4.2M Jan  1 09:41 GeoSite.dat
-rw-r--r--  1 runner  staff    78B Jan  1 09:41 GeoSite.dat.sha256sum
939abb7b487be8b3e84cc54fadddb2e794b76b73bc548817cb66e35292cfc2f5  Country.mmdb
5a8c5a5733c9589b94a93373842d430c219e0f7e050cd753c4db7629548bae68  GeoSite.dat
```
## 验包与体积
```
IPA bytes=27494388
app 磁盘占用： 71M
appex 磁盘占用： 69M
主 App 二进制 bytes=2161936
扩展二进制 bytes=60572448

✅ appex 在包内：Payload/FlClashPrototype.app/PlugIns/FlClashPrototypeTunnel.appex
```
## core 日志尾部（最后 80 行）
```
   Compiling ip_network_table v0.2.0
   Compiling toml v1.2.0+spec-1.1.0
   Compiling stun_codec v0.4.0
   Compiling typed-builder v0.21.2
   Compiling smoltcp v0.14.0
   Compiling prefix-trie v0.10.2
   Compiling reed-solomon-erasure v6.0.0
   Compiling zerocopy v0.7.35
   Compiling dynosaur v0.3.1
   Compiling rcgen v0.14.10
   Compiling shadowsocks-crypto v0.8.0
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
   Compiling trait-variant v0.1.3
   Compiling bitfield-struct v0.12.1
   Compiling spin v0.12.3
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling russh v0.65.1
   Compiling easytier-core v2.7.0 (https://github.com/EasyTier/EasyTier?rev=2abb1676b475947e46c527b57acc5f296cb48482#2abb1676)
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
    Finished `release` profile [optimized] target(s) in 20m 28s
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

SwiftDriverJobDiscovery normal arm64 Compiling AppSettings.swift, ConfigSanitizer.swift, ConnectionsView.swift, ContentView.swift, FlClashApp.swift, HomeView.swift, LocalProxyCatalog.swift, LogsView.swift, Models.swift, ProfileStore.swift, ProfilesView.swift, ProxiesView.swift, SettingsView.swift, Theme.swift, ToolsView.swift, TunnelManager.swift (in target 'FlClashPrototype' from project 'FlClashPrototype')

SwiftDriver\ Compilation\ Requirements FlClashPrototype normal arm64 com.apple.xcode.tools.swift.compiler (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-Swift-Compilation-Requirements -- /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc -module-name FlClashPrototype -O -whole-module-optimization -enforce-exclusivity\=checked @/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.SwiftFileList -enable-bare-slash-regex -enable-experimental-feature DebugDescriptionMacro -sdk /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -target arm64-apple-ios17.0 -g -module-cache-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex -Xfrontend -serialize-debugging-options -swift-version 5 -I /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -c -num-threads 3 -Xcc -ivfsstatcache -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/SDKStatCaches.noindex/iphoneos18.5-22F76-a529daf784b3616c7c04a36aeb7f5c05.sdkstatcache -output-file-map /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-OutputFileMap.json -use-frontend-parseable-output -save-temps -no-color-diagnostics -serialize-diagnostics -emit-dependencies -emit-module -emit-module-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule -validate-clang-modules-once -clang-build-session-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/ModuleCache.noindex/Session.modulevalidation -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/swift-overrides.hmap -emit-const-values -Xfrontend -const-gather-protocols-file -Xfrontend /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_const_extract_protocols.json -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-generated-files.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-own-target-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-all-target-headers.hmap -Xcc -iquote -Xcc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype-project-headers.hmap -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/include -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources-normal/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/arm64 -Xcc -I/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources -emit-objc-header -emit-objc-header-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-Swift.h -working-directory /Users/runner/work/flclash-ios/flclash-ios/prototype -no-emit-module-separately-wmo

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.swiftmodule

SwiftMergeGeneratedHeaders /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/FlClashPrototype-Swift.h /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-Swift.h (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-swiftHeaderTool -arch arm64 /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype-Swift.h -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/DerivedSources/FlClashPrototype-Swift.h

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftdoc (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftdoc /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.swiftdoc

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.abi.json /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.abi.json (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.abi.json /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/arm64-apple-ios.abi.json

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftsourceinfo (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -resolve-src-symlinks -rename /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftsourceinfo /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo

Ld /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype normal (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang -Xlinker -reproducible -target arm64-apple-ios17.0 -isysroot /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk -Os -L/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -L/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -F/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/EagerLinkingTBDs/Release-iphoneos -F/Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos -filelist /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.LinkFileList -Xlinker -rpath -Xlinker @executable_path/Frameworks -dead_strip -Xlinker -object_path_lto -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_lto.o -Xlinker -dependency_info -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_dependency_info.dat -fobjc-link-runtime -L/Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/iphoneos -L/usr/lib/swift -Xlinker -add_ast_path -Xlinker /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.swiftmodule -framework NetworkExtension -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype

Copy /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns/FlClashPrototypeTunnel.appex /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-copy -exclude .DS_Store -exclude CVS -exclude .svn -exclude .git -exclude .hg -exclude Headers -exclude PrivateHeaders -exclude Modules -exclude \*.tbd -resolve-src-symlinks -remove-static-executable /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototypeTunnel.appex /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns

ProcessInfoPlistFile /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Info.plist /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Info.plist (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-infoPlistUtility /Users/runner/work/flclash-ios/flclash-ios/prototype/App/Info.plist -producttype com.apple.product-type.application -genpkginfo /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PkgInfo -expandbuildsettings -format binary -platform iphoneos -scanforprivacyfile /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns/FlClashPrototypeTunnel.appex -requiredArchitecture arm64 -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Info.plist

ExtractAppIntentsMetadata (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor --toolchain-dir /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --module-name FlClashPrototype --sdk-root /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk --xcode-version 16F6 --platform-family iOS --deployment-target 17.0 --bundle-identifier com.lalve.livecontainer --output /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app --target-triple arm64-apple-ios17.0 --binary-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype --dependency-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype_dependency_info.dat --stringsdata-file /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/ExtractedAppShortcutsMetadata.stringsdata --source-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.SwiftFileList --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype.DependencyMetadataFileList --static-metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype.DependencyStaticMetadataFileList --swift-const-vals-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/Objects-normal/arm64/FlClashPrototype.SwiftConstValuesFileList --compile-time-extraction --deployment-aware-processing --validate-assistant-intents --no-app-shortcuts-localization
2027-01-01 09:42:54.990 appintentsmetadataprocessor[46640:110244] Starting appintentsmetadataprocessor export
2027-01-01 09:42:54.993 appintentsmetadataprocessor[46640:110244] warning: Metadata extraction skipped. No AppIntents.framework dependency found.

CopySwiftLibs /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-swiftStdLibTool --copy --verbose --scan-executable /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype --scan-folder /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Frameworks --scan-folder /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns --scan-folder /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/SystemExtensions --scan-folder /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Extensions --scan-folder /Applications/Xcode_16.4.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS18.5.sdk/System/Library/Frameworks/NetworkExtension.framework --platform iphoneos --toolchain /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain --destination /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Frameworks --strip-bitcode --strip-bitcode-tool /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/bitcode_strip --emit-dependency-info /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/SwiftStdLibToolInputDependencies.dep --filter-for-swift-os
Ignoring --strip-bitcode because --sign was not passed

ValidateEmbeddedBinary /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns/FlClashPrototypeTunnel.appex (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/usr/bin/embeddedBinaryValidationUtility /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/PlugIns/FlClashPrototypeTunnel.appex -info-plist-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Info.plist

GenerateDSYMFile /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app.dSYM /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/dsymutil /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/FlClashPrototype -o /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app.dSYM

AppIntentsSSUTraining (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /Applications/Xcode_16.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsnltrainingprocessor --infoplist-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Info.plist --temp-dir-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/ssu --bundle-id com.lalve.livecontainer --product-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app --extracted-metadata-path /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app/Metadata.appintents --metadata-file-list /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Intermediates.noindex/FlClashPrototype.build/Release-iphoneos/FlClashPrototype.build/FlClashPrototype.DependencyMetadataFileList --archive-ssu-assets
2027-01-01 09:42:55.237 appintentsnltrainingprocessor[46643:110258] Parsing options for appintentsnltrainingprocessor
2027-01-01 09:42:55.238 appintentsnltrainingprocessor[46643:110258] No AppShortcuts found - Skipping.

RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-RegisterExecutionPolicyException /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app

Validate /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    builtin-validationUtility /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app -infoplist-subpath Info.plist

Touch /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app (in target 'FlClashPrototype' from project 'FlClashPrototype')
    cd /Users/runner/work/flclash-ios/flclash-ios/prototype
    /usr/bin/touch -c /Users/runner/work/flclash-ios/flclash-ios/prototype/build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app

note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototypeTunnel' from project 'FlClashPrototype')
note: Disabling previews because SWIFT_VERSION is set and SWIFT_OPTIMIZATION_LEVEL=-O, expected -Onone (in target 'FlClashPrototype' from project 'FlClashPrototype')
** BUILD SUCCEEDED **

```
## xcodebuild error 行摘录
```
```
注：未签名构建 entitlements 不嵌入包内，签名时按描述文件与
App/Tunnel 两份 .entitlements 规格应用，两份文件随 artifact 上传。
