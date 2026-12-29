# HANDOFF

## 2026-12-29 真机首测故障修复（隧道秒停/代理列表空）

- 真机证据：订阅导入成功（用量/到期正常），点开隧道立即停止、代理列表空、失败原因不可见。
- 根因判断：配置裸喂核心，config.apply 被整份拒绝即停隧道；失败原因只进扩展内存日志随进程消失，主 App 未取 fetchLastDisconnectError；代理列表只依赖核心在线数据。
- 修复：Shared/ConfigSanitizer 一级清洗冲突段/重名/进程规则、二级激进降级；扩展 apply 三级降级+fallback 空配置保活、12 阶段打点+落盘面包屑+错误编码回传、status/logs 带 stage/lastError/startupLogs、proxies 归一化、settings 逐项应用、geo 种子加固；主 App attemptID 对账+fetchLastDisconnectError 分类、首页失败卡、日志页启动段、本地 YAML 解析离线代理列表（VLESS/AnyTLS/Hysteria2/自动组）、配置预检报告+复制诊断。
- 构建链：yml.txt 修核心步 nm 裸命令误判、验包步 set +e、concord target 缓存拆 restore/save；实际 workflow 需浏览器整文件替换为 txt。
- 本地验证：selfcheck 过25/不过0/警告3（均可解释）；swiftc -parse 全文件过；ConfigSanitizer 真编译样本断言过。真机待验。

## 2026-12-29 连夜完美复刻（自查与文档一路）

- 原型构建 run 52360847920 自 02:43 CST 排队：连接器只读核对远端
  `prototype/RESULT.md` 尚不存在、最新提交停在 02:43 重触发那笔
  （`3b2b720`），即 runner 未拿到或未跑完、结果未回写；连接器无 Actions
  只读工具，构建结论以 RESULT.md 出现为准。workflow 已定版不改，
  push `prototype/**` 触发。
- 新增 `docs/selfcheck.py` 本地静态自查（不联网不编译）：Swift 括号/字符串
  配平、YAML/plist 合法、Bundle ID 一致、敏感信息 grep、App↔Tunnel
  十一条命令契约对齐（status/traffic/logs/proxies/select/mode/connections/
  closeConnection/closeAllConnections/delay/settings）、未定义引用粗查；
  逐项输出过/不过/警告，推前先跑。快照时 App 侧新命令枚举已齐、
  Tunnel 侧新分支未落地，自查如实报不过（另两路在写，交付前重跑）。
- 新增 `docs/replica-checklist.md`：原版四页（首页/代理/配置/工具）功能与
  视觉逐项对照 iOS 实现方式、当前状态与已知差距（Tailscale 不可用、
  每应用代理需 MDM、开机自启→按需连接、无 App Group、扩展 50 MiB 上限、
  同 Bundle ID 覆盖 LiveContainer 等），供交付报告引用。
- 修正 `prototype/README.md` 扩展 entitlements 文件名笔误
  （FlClashPrototypeTunnel → FlClashTunnel，与 project.yml/实际文件一致）。
- 本笔只改本地文档与脚本，协调者攒批推送；未改 App/、Tunnel/ 源码。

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
