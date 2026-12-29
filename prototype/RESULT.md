# FlClash iOS 原型构建结果

- 结论：❌ 未通过，见下方各步结果与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52576441267
- 触发提交: df97563f101ff261310051882a97e0ab62a43076
- runner: macos-15（GitHub 免费通道）
- 时间（UTC）: 2026-12-29 17:53:45
- concord commit: 7305c410cbba7d09e75aef7f9e74c8cf85f375c3 2026-12-25 refactor(engine): save a host's profile as it was given

## 各步结果（skipped=前置失败未跑）
- 克隆 concord: success
- Rust 工具链: success
- 核心静态库 concord-ios: cancelled
- geo 数据: skipped
- 源码/entitlements 预检: skipped
- XcodeGen: skipped
- xcodebuild 未签名: skipped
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
```
## 核心静态库
```
(无)
```
## geo 数据
```
(无)
```
## 验包与体积
```
(未验包)
```
## core 日志尾部（最后 80 行）
```
   Compiling serde_spanned v1.1.3
   Compiling reed-solomon-erasure v6.0.0
   Compiling zerocopy v0.7.35
   Compiling typed-builder v0.21.2
   Compiling prefix-trie v0.10.2
   Compiling ip_network_table v0.2.0
   Compiling toml v1.2.0+spec-1.1.0
   Compiling stun_codec v0.4.0
   Compiling smoltcp v0.14.0
   Compiling dynosaur v0.3.1
   Compiling shadowsocks-crypto v0.8.0
   Compiling rcgen v0.14.10
   Compiling hickory-proto v0.25.2
   Compiling async-ringbuf v0.3.10
   Compiling guarden v0.3.0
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
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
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
```
## core error 行摘录
```
```
注：未签名构建 entitlements 不嵌入包内，签名时按描述文件与
App/Tunnel 两份 .entitlements 规格应用，两份文件随 artifact 上传。
