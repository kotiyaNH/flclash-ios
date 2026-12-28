# Concord iOS 核心编译实测结果

- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52343108257
- concord commit: 7305c410cbba7d09e75aef7f9e74c8cf85f375c3 2026-12-25 refactor(engine): save a host's profile as it was given
- 工具链步骤: success
- 探针 A `cargo build --release --target aarch64-apple-ios -p concord-ios`（上游 bins/ios，含 script/QuickJS）: **success**
- 探针 B `cargo build --release --target aarch64-apple-ios -p concord-engine --no-default-features`（去 QuickJS）: **skipped**（skipped=A 已过）
- 探针 C `cargo build --release --target aarch64-apple-ios -p concord-ffi`: **skipped**（skipped=A 已过）

## 环境
```
ProductName:		macOS
ProductVersion:		26.7.3
BuildVersion:		25G342
Xcode 26.6
Build version 17F113
arm64
cmake version 4.5.1
toolchain=1.100.0
rustc 1.100.0 (0ef1bc386 2026-11-09)
```
## 产物核对
```
-rw-r--r--  1 runner  wheel   111M Dec 28 17:19 /tmp/concord/target/aarch64-apple-ios/release/libconcord_ios.a
== /tmp/concord/target/aarch64-apple-ios/release/libconcord_ios.a
bytes=116492088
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
-- 未定义符号计数（链接时需系统框架补齐的量级参考）--
    6255
```
## 探针 A 日志尾部（最后 100 行）
```
   Compiling spin v0.9.9
   Compiling ip_network v0.4.1
   Compiling md5 v0.7.0
   Compiling array-const-fn-init v0.1.1
   Compiling indenter v0.3.4
   Compiling ip_network_table-deps-treebitmap v0.5.0
   Compiling ip_network_table v0.2.0
   Compiling prefix-trie v0.10.2
   Compiling stun_codec v0.4.0
   Compiling toml v1.2.0+spec-1.1.0
   Compiling typed-builder v0.21.2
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
   Compiling hex-literal v1.1.0
   Compiling atomic-shim v0.2.0
   Compiling md5 v0.8.1
   Compiling duplicate v2.0.1
   Compiling byte_string v1.0.0
   Compiling wildmatch v2.7.0
   Compiling lru_time_cache v0.11.11
   Compiling shadowsocks v1.25.0 (/private/tmp/concord/vendor/shadowsocks)
   Compiling gotatun v0.10.2 (/private/tmp/concord/vendor/gotatun)
   Compiling easytier-core v2.7.0 (https://github.com/EasyTier/EasyTier?rev=2abb1676b475947e46c527b57acc5f296cb48482#2abb1676)
   Compiling russh v0.65.1
   Compiling concord-transport v0.1.1 (/private/tmp/concord/crates/transport)
   Compiling concord-net v0.1.1 (/private/tmp/concord/crates/net)
   Compiling lzokay-native v0.2.1
   Compiling typed-arena v2.0.2
   Compiling jiff-core v0.1.8
   Compiling jiff v0.2.46
   Compiling jaq-core v3.1.2
   Compiling concord-tsnet v0.1.1 (/private/tmp/concord/crates/tsnet)
   Compiling bstr v1.13.1
   Compiling tun-rs v2.8.16 (/private/tmp/concord/vendor/tun-rs)
   Compiling regex-bites v0.1.6
   Compiling urlencoding v2.1.3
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
    Finished `release` profile [optimized] target(s) in 16m 01s
```
## 探针 A error 行摘录
```
```
