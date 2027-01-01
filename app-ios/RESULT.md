# FlClash iOS 原版 UI 构建结果

- 结论：❌ 未通过，见下方各步与日志尾部
- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/53093011792
- 触发提交: f8bcd7bc9669b704fc24155356e0d476dc9dc4a1
- runner: macos-15
- 时间（UTC）: 2027-01-01 05:14:52

## 各步结果
- concord 克隆: success
- Rust 工具链: success
- 核心静态库: cancelled
- geo: skipped
- 隧道 appex: skipped
- 上游+overlay: skipped
- Flutter 安装: skipped
- Flutter 构建: skipped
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
```
## overlay
```
(无)
```
## upstream 日志尾部（最后 80 行）
```
(无)
```
## geo（钉版/实际哈希）
```
(无)
```
## 验包
```
(未验包)
```
## core 日志尾部（最后 80 行）
```
   Compiling serde_json v1.0.157
   Compiling salsa20 v0.11.0
   Compiling async-trait v0.1.92
   Compiling clang-sys v1.9.1
   Compiling h2 v0.4.20 (/private/tmp/concord/vendor/h2)
   Compiling want v0.3.2
   Compiling scrypt v0.12.0
   Compiling spki v0.8.1
   Compiling cbc v0.2.1
   Compiling rustls-pki-types v1.15.1
   Compiling uuid v1.29.0
   Compiling pkcs5 v0.8.1
   Compiling hyper v1.12.0
   Compiling castaway v0.2.4
   Compiling crypto-bigint v0.7.10
   Compiling ff v0.14.0
   Compiling compact_str v0.10.0
   Compiling nom v7.1.3
   Compiling ruzstd v0.9.1
   Compiling pkcs8 v0.11.0
   Compiling curve25519-dalek v5.1.0
   Compiling hkdf v0.13.0
   Compiling bindgen v0.72.1
   Compiling unic-langid-impl v0.9.6
   Compiling concord-common v0.1.1 (/private/tmp/concord/crates/common)
   Compiling cexpr v0.6.0
   Compiling group v0.14.0
   Compiling anyhow v1.0.104
   Compiling poly1305 v0.9.1
   Compiling sec1 v0.8.1
   Compiling unic-langid v0.9.6
   Compiling futures-executor v0.3.34
   Compiling signature v3.0.0
   Compiling icu_locale_core v2.4.0
   Compiling prost-derive v0.14.4
   Compiling futures v0.3.34
   Compiling elliptic-curve v0.14.3
   Compiling primefield v0.14.0
   Compiling potential_utf v0.1.6
   Compiling zerotrie v0.2.5
   Compiling thiserror-impl v1.0.69
   Compiling icu_provider v2.4.0
   Compiling icu_collections v2.4.0
   Compiling wnaf v0.14.1
   Compiling rfc6979 v0.6.0
   Compiling sponge-cursor v0.1.0
   Compiling keccak v0.2.2
   Compiling walkdir v2.5.0
   Compiling ecdsa v0.17.1
   Compiling primeorder v0.14.0
   Compiling icu_properties_data v2.4.0
   Compiling icu_normalizer_data v2.4.0
   Compiling chacha20poly1305 v0.11.0
   Compiling num-integer v0.1.47
   Compiling icu_properties v2.4.0
   Compiling icu_normalizer v2.4.0
   Compiling rust-embed-utils v8.13.0
   Compiling thiserror v1.0.69
   Compiling generic-array v0.14.7
   Compiling arc-swap v1.9.3
   Compiling synstructure v0.13.2
   Compiling getrandom v0.2.17
   Compiling rustix v1.1.6
   Compiling prost v0.14.4
   Compiling asn1-rs-derive v0.6.0
   Compiling rust-embed-impl v8.13.0
   Compiling idna_adapter v1.2.2
   Compiling rusticata-macros v4.1.0
   Compiling concord-platform v0.1.1 (/private/tmp/concord/crates/platform)
   Compiling shake v0.1.0
   Compiling sha3 v0.12.0
   Compiling toml v0.5.11
   Compiling basic-toml v0.1.10
   Compiling type-map v0.5.1
   Compiling module-lattice v0.2.4
   Compiling kem v0.3.0
   Compiling asn1-rs-impl v0.2.0
   Compiling fslock v0.2.1
   Compiling logos-codegen v0.16.2
   Compiling boring-sys v5.4.0
```
## core error 摘录
```
```
