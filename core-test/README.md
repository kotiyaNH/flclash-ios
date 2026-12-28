# Concord iOS 核心编译实测（第零阶段第 2 路）

验 Concord 上游 `bins/ios`（包名 `concord-ios`，`crate-type=["staticlib"]`，
自述给 iOS Packet Tunnel 扩展用）在 `aarch64-apple-ios` 上能否编过。

workflow 见 `flclash-ios-core.yml.txt`（补入 `.github/workflows/` 后触发），
macos-26 runner，concord 钉 commit `7305c410cbba7d09e75aef7f9e74c8cf85f375c3`，
分步探针：

- A（主）：`cargo build --release --target aarch64-apple-ios -p concord-ios`
  （含 script/QuickJS/MITM feature）；
- B（A 失败才跑）：engine 去 script feature，定位 QuickJS 是否卡点；
- C（A 失败才跑）：只编 ffi 层，定位卡点层级。

产物核对 `.a` 体积、架构、`concord_*` 导出符号，结果回写 `RESULT.md`。

已知：Tailscale 是运行时动态加载外部 Go 库，iOS 扩展里载不了，该功能移植后不可用；
aws-lc/BoringSSL/quinn 的交叉编译是最可能卡点，实测为准。
