# FlClash iOS 复刻清单（原版功能/视觉 × iOS 实现 × 已知差距）

> 用途：协调者交付报告与后续排期对照表。状态列是 2026-12-29 凌晨本地
> `prototype/` 源码快照（另两路正在并行写 App/Tunnel，交付前以
> `python3 docs/selfcheck.py` 重跑结果与 CI `prototype/RESULT.md` 为准）。
> 核心能力口径见 `docs/concord-ios-api.md`（Concord 钉版
> `7305c410cbba7d09e75aef7f9e74c8cf85f375c3`，JSON-RPC 76 个方法）。
> 架构前提：不依赖 App Group（真机实测容器不可访问）；配置经
> `providerConfiguration`（yaml/name）下发，运行时经
> `sendProviderMessage` / `handleAppMessage` 命令契约通信。

状态图例：✅ 已有 · 🔨 进行中（本轮连夜在写） · ⬜ 未做 · 🚫 iOS 做不了/降级

## 1. 整体结构与视觉

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 四页：仪表盘/代理/配置/工具（桌面侧栏、移动底栏） | SwiftUI TabView 四页：首页/配置/代理/日志，工具页并入中 | 🔨 | 原型先以日志占一页；工具页（连接/设置入口）落地后与原版四页对齐，日志降为工具内入口 |
| Material 3 + 动态取色、圆角卡片、流量曲线 | SwiftUI 原生组件 + kotiya 橙线主题（陶土橙 `#D97757`、奶油纸/暖黑、深浅适配，`Theme.swift`） | 🔨 | 不复刻 Material 外观，按 iOS 原生 + 橙线铁律；莫奈色套装/黑白灰/自定义主题未做（后续单源派生全配套） |
| 桌面窗口/托盘/快捷键/开机自启 | 无窗口概念；iPhone 单栏、iPad 适配横屏 | 🚫 | 托盘/快捷键不存在；开机自启 → 按需连接（On Demand）替代，见 §7 |
| 多语言（中/英等） | zh-Hans 为主，Info.plist 声明 zh-Hans/en | 🔨 | 英文文案未全量翻译 |
| 深色模式跟随系统 | SwiftUI 系统深浅 + 主题色适配 | ✅ | 逐页对比度待真机复查 |

## 2. 首页（仪表盘）

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 开关（启动/停止核心） | `NETunnelProviderManager` 启停 Packet Tunnel，状态严格对应 `NEVPNStatus` | ✅ | 首次开启有系统「添加 VPN 配置」确认，不可省 |
| 出站模式：规则/全局/直连 | 命令契约 `mode` → 核心 `config.patch`（mode） | 🔨 | 切换后旧连接不自动断（核心口径），需提示或配合断开全部连接 |
| 实时上下行速率 + 总量 | 命令契约 `traffic` 轮询（核心 `traffic.watch` 缓存） | ✅ | 主 App 前台轮询；退后台不更新（隧道本身不受影响） |
| 流量曲线图 | SwiftUI Charts 或自绘（速率采样序列） | ⬜ | 原型只有数字，无曲线 |
| 当前节点/代理组速览、延迟 | `proxies`（核心 `proxy.groups`）+ `delay` | 🔨 | 首页速览卡未做，代理页先行 |
| 运行时间、核心版本、内存 | `status`（startedAt/uptime/engine）+ 核心 `core.stats` | 🔨 | 内存显示未接；扩展约 50 MiB 上限，核心看门狗默认 44 MiB |
| 出口 IP / 服务解锁探测 | 核心 `probe.outboundIp` / `probe.services` 经命令契约转发 | ⬜ | 未接 |
| 快捷开关（小组件/灵动岛/控制中心） | WidgetKit / Live Activity / App Intents | ⬜ | 未做；注意退出即结束后台与 Live Activity 的既定规矩 |

## 3. 代理页

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 代理组列表（Selector/URLTest/Fallback/LoadBalance 等） | `proxies` → `proxy.groups`（order/groups/nodes） | ✅ | 自动组不可手动切换已提示 |
| 节点列表、当前选中标记、搜索 | SwiftUI 列表 + 搜索过滤 | ✅ | 大订阅（上千节点）滚动性能待真机测 |
| 切换节点 | `select` → `proxy.select {group, proxy}`，空串清除选择 | ✅ | 选择不跨隧道重启持久化到核心侧，靠主 App 记住并在下发配置时带 selection（待补全） |
| 单节点延迟测试 | `delay` → 核心 `delay.test`（value 毫秒，-1 超时，-2 失败） | 🔨 | 测速 URL/超时设置未暴露 |
| 整组/全部测速、延迟排序 | 核心 `delay.run` 流式批量测速经契约转发 | ⬜ | 流式结果经 sendProviderMessage 只能轮询取缓存，需扩展侧聚合 |
| 节点详情（类型/服务器/传输等） | 核心 `proxy.definition` | ⬜ | 未做 |
| 规则列表查看 | 核心 `rule.list` | ⬜ | 未做；规则编辑不在原版移动端主线内 |

## 4. 配置页（订阅）

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 订阅 URL 导入 | 主 App 下载 YAML 存沙盒（`ProfileStore`：文件 + index.json） | ✅ | 默认 ATS 仅 https；http 订阅会被拦（放开需 `NSAllowsArbitraryLoads`，自签自用可议，界面须警告明文风险） |
| 粘贴 YAML / 文件导入 | 粘贴文本、文件选择器导入 | ✅ | 从「文件」/其他 App「打开方式」导入需补 CFBundleDocumentTypes，未做 |
| 二维码导入 | 相机扫码（AVFoundation） | ⬜ | 未做，需相机权限文案 |
| 配置列表：选择/重命名/删除 | 沙盒列表 + UserDefaults 记当前选择 | ✅ | 连接中切换弹确认（重启生效/下次生效），不假装已生效 |
| 订阅更新（手动） | 重新下载覆盖；连接中提示需重新开启 | ✅ | 更新后不自动重启隧道（防断网惊吓），与原版热更新体验有差 |
| 订阅自动更新（定时） | BGTaskScheduler 后台拉取 | ⬜ | iOS 后台时机由系统决定，不能保证准点；未做 |
| 流量/到期信息（subscription-userinfo） | 解析响应头展示 | ⬜ | 未做 |
| 配置校验、错误定位 | 核心 `config.validate` / `profile.inspect`（节点/组/规则计数） | ⬜ | 现在靠开启时核心报错；导入时预校验未做 |
| 配置编辑（YAML 编辑器） | SwiftUI 文本编辑（大文件需谨慎） | ⬜ | 未做；大 YAML 经 providerConfiguration 下发的体积上限待真机实测 |
| 备份/恢复（含 WebDAV） | 本地导出/导入文件；WebDAV 客户端 | ⬜ | 未做 |
| Provider（proxy/rule provider）更新 | 核心 `provider.list/update/healthCheck`，缓存落扩展 home | ⬜ | UI 未接；provider 首次拉取走隧道网络，首启时序待真机验 |

## 5. 工具页

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 连接列表（域名/规则链/流量/时长） | `connections` → 核心 `connection.watch` 快照聚合 | 🔨 | 流式增量经契约轮询快照；连接多时数据量待测 |
| 断开单个/全部连接 | `closeConnection` / `closeAllConnections` → `connection.close {ids}` / `{all:true}` | 🔨 | — |
| 日志查看（级别过滤、暂停、清空、导出） | `logs` → 核心 `log.watch` 环形缓冲（500 行）+ 宿主事件 | ✅ | 级别过滤/导出未做；release 核心最低 debug 级；核心启动期日志只进统一日志（Console 可查） |
| DNS 查询/缓存清理、fake-ip 刷新 | 核心 `dns.query/clearCache/flushFakeIp` | ⬜ | 未接 |
| Geo 数据更新（MMDB/GeoSite/ASN） | 种子打包进 appex 首启拷 home；核心 `geo.update` 手动触发 | 🔨 | ASN.mmdb 默认不打包（IP-ASN 规则暂不命中、后台自下载）；手动更新 UI 未做 |
| 核心/应用信息、版本 | `status` + Bundle 版本 | 🔨 | — |
| Tailscale（mesh） | — | 🚫 | tsnet 运行时动态加载外部 Go 库，iOS 扩展载不了；UI 应隐藏，配置含 mesh 时核心报错/降级未验 |
| MITM/脚本模块 | 核心带 script feature（`mitm.*`） | ⬜ | iOS 限额被压低（body 1 MiB、脚本并发 1、堆 12 MiB 等）；CA 信任需用户手动装描述文件，UI 未做 |

## 6. 设置

| 原版 | iOS 实现方式 | 状态 | 已知差距 |
|---|---|---|---|
| 通用：模式、日志级别、IPv6、测速 URL/超时 | `settings` 命令契约 → 核心 `config.patch` / `config.general` | 🔨 | 设置落点分三处：主 App 偏好、providerConfiguration、核心 patch，须单源管理防不一致 |
| TUN：栈类型、MTU、DNS 劫持、路由排除 | NE 网络设置由扩展写死（双栈默认路由、MTU 1280、隧道 DNS） | 🔨 | 原版可调项 iOS 多数不开放：无 excludedRoutes（局域网也进隧道靠规则 DIRECT）；MTU 写死待真机测速后定 |
| 系统代理 / 混合端口 / 允许局域网 | 核心监听器在扩展内 reconcile（mixed-port 等） | ⬜ | iOS 无系统代理概念（隧道即全量）；allow-lan 监听在扩展进程内、主 App 能否连未验，默认应关 |
| 外部控制器（external-controller/secret） | 核心 `host` 选项可开 | ⬜ | 监听在扩展内、外部设备连不进来，实用性低；默认不开，secret 不落盘 |
| 每应用代理（分应用） | — | 🚫 | iOS 需 MDM 下发 per-app VPN，个人证书做不了 |
| 开机自启 | 按需连接 On Demand（`NEOnDemandRule`） | 🔨 | 语义不同：按网络条件自动连，不是开机启动；规则编辑 UI 未做 |
| 自动断开/睡眠策略 | 扩展 `sleep` 回调释放内存；系统回收进程 | 🔨 | 核心无 stop API，随扩展进程生死；进程复用路径未真机验 |
| 主题/语言/字体缩放 | 主题色 + 系统动态字体 | 🔨 | 见 §1 |
| 备份设置、重置 | 主 App 沙盒清理 | ⬜ | 未做 |

## 7. 平台级差距汇总（交付报告必提）

1. **Tailscale 不可用**：核心 iOS 构建无此能力（动态加载外部库），UI 隐藏。
2. **每应用代理不可用**：需 MDM，个人开发者证书做不了。
3. **开机自启 → 按需连接**：On Demand 按网络规则触发，替代但不等价。
4. **无 App Group**：主 App 与扩展不能共享容器；配置全文经
   `providerConfiguration` 下发（大订阅体积上限待真机实测），运行时靠
   `sendProviderMessage` 轮询，无核心直连 RPC（`concord_listen` 跨进程
   socket 方案因无共享容器暂不可用）。
5. **扩展内存约 50 MiB 上限**：核心看门狗默认 44 MiB/余量 6 MiB；
   大规则集、geo 库、MITM 都会挤压，逼近上限核心会强制断连接保命。
6. **签名链特殊**：主 App 与 LiveContainer 同 Bundle ID
   （`com.lalve.livecontainer`），安装覆盖容器，装前必须备份；
   扩展子 ID 无自己的描述文件，靠同一描述文件签名（验证包已实测系统认）。
7. **进程归属规则无效**：find-process 在 iOS 恒返回空，相关规则不命中。
8. **后台能力受限**：订阅定时更新、流量统计等后台任务时机由系统决定；
   主 App 被杀不影响隧道，但 UI 数据停更。
9. **http 订阅默认被 ATS 拦**；放开明文需明确风险提示。
10. **未编译/未真机项**：以 CI `RESULT.md` 与真机清单
    （`prototype/README.md`）为准，本清单状态不等于已验证。

## 8. 命令契约对照（App <-> Tunnel）

| cmd | 核心 RPC | 用途 |
|---|---|---|
| `status` | `engine.state` 缓存 | 运行状态/版本/模式/时长 |
| `traffic` | `traffic.watch` 缓存 | 速率与总量 |
| `logs` | `log.watch` 环形缓冲 | 最近日志 |
| `proxies` | `proxy.groups` | 代理组与节点 |
| `select` | `proxy.select` | 切换节点 |
| `mode` | `config.patch`（mode） | 规则/全局/直连 |
| `connections` | `connection.watch` 聚合 | 连接列表 |
| `closeConnection` | `connection.close {ids}` | 断单个连接 |
| `closeAllConnections` | `connection.close {all:true}` | 断全部连接 |
| `delay` | `delay.test`（批量 `delay.run`） | 延迟测试 |
| `settings` | `config.patch` / `config.general` | 通用设置读写 |

契约对齐由 `docs/selfcheck.py` 逐项检查（两边都出现才算过，
只有同名字段字面量算弱证据警告）。
