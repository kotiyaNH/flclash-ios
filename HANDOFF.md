# HANDOFF

## 2026-12-29 第一阶段隧道原型

- 验证包真机通过：ESign 签独立 App，扩展子 ID 用同一描述文件被系统认、
  VPN 已连接；App Group 容器不可访问，架构改 providerConfiguration +
  sendProviderMessage，不依赖 App Group。
- `prototype/` 原型：SwiftUI 主 App（订阅导入/启停/流量/代理组/日志）+
  Packet Tunnel 扩展链接 Concord iOS 静态库（bins/ios，钉 7305c410），
  geo 种子 Country.mmdb/GeoSite.dat 打进 appex 首启拷 home。
- `docs/concord-ios-api.md`：核心 C ABI 与 JSON-RPC 控制面摸清记录。
- workflow 以 `prototype/flclash-ios-prototype.yml.txt` 暂存，待补入
  `.github/workflows/` 触发构建（连接器无 workflows 权限）。
- ⚠️ 同 Bundle ID 覆盖 LiveContainer，装前备份容器。

## 2026-12-29 第零阶段三路构建结果

- probe 验证包：run 52349444699 成功，FlClashProbe-unsigned.ipa 50000 字节，
  appex 在包内、双 Bundle ID 与 NSExtensionPointIdentifier 本地验包全对。
- core 核心：run 52343108257 成功，concord-ios（含 script/QuickJS）一次编过
  aarch64-apple-ios，libconcord_ios.a 116492088 字节（未 strip）；
  Tailscale 库未为 iOS 构建，该功能不可用。
- flutter 空壳：run 52351762112，关 build_assets 成功构建真机 .app 47.9MB；
  默认 hooks 构建失败根因未钉死，native triple 表加 iOS 行是已知小改。

## 2026-12-29 迁移公开仓 main 布局

- 私有仓 simrig 三条临时分支的三路验证迁到本公开仓 main 单分支：
  `probe/`、`core-test/`、`flutter-test/`，workflow 以 `.yml.txt` 暂存各目录，
  待补入 `.github/workflows/` 触发（连接器无 workflows 权限）。
- 迁移动因：私有仓 Actions 被 GitHub 账号账单拦，job 未启动；
  公开仓 macOS 构建走免费通道。simrig 三条临时分支与失败 run 待清理。
- 验证包规格不变：主 App `com.lalve.livecontainer`、扩展
  `com.lalve.livecontainer.tunnel`、App Group `group.com.lalve.livecontainer`，
  未签名 IPA。⚠️ 与 LiveContainer 同 Bundle ID，安装会覆盖容器 App，装前必须备份。
- workflow 路径已对齐 main 布局，RESULT 回写各目录 `RESULT.md` 并带 `[skip ci]`，
  回写前 rebase 防三路并发推 main 撞车。

## 2026-12-29 第零阶段立项

- kotiya 批准移植 FlClash 到 iOS：开发者证书直接签独立 App 自用，
  核心功能与原版一致。LiveContainer 容器内访客权限不生效、扩展不支持，
  隧道不能靠容器，必须独立签名安装。
- 描述文件已核：显式 App ID `com.lalve.livecontainer`（非通配），
  entitlements 含 packet-tunnel-provider 全套、allow-vpn、App Group、
  increased-memory-limit；开发型、绑 1 台设备、2027-12-22 到期。
  扩展子 ID 无自己的描述文件，系统认不认以验证包真机实测为准。
- 发现 Concord 上游已有 `bins/ios`（concord-ios staticlib，给 Packet Tunnel
  扩展用，带内存上限参数），核心不是白手起家；Tailscale 功能 iOS 不可用。
