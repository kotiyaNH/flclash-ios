# FlClash iOS 主 App（原版 Material 界面复刻）

SwiftUI 复刻 FlClash 原版界面语言：底部导航 首页/代理/配置/工具，
Material 3 色阶（primary 青蓝、surfaceContainer 卡片、filled tonal 选中态），
深浅色完整。隧道扩展在同级 `../Tunnel/`，核心为 Concord。

## 文件清单

| 文件 | 作用 |
|---|---|
| `FlClashApp.swift` | 入口，注入 `TunnelManager` / `ProfileStore` / `AppSettings`，外观模式 |
| `ContentView.swift` | 四页签骨架 + Material 页面骨架 |
| `HomeView.swift` | 大开关卡、实时流量曲线（60 秒采样）、模式切换（规则/全局/直连）、代理概览、连接数 |
| `ProxiesView.swift` | 代理组卡片（折叠）+ 节点两列网格、延迟色阶、整组/全部测速、搜索 |
| `ProfilesView.swift` | 订阅卡（流量/到期）、导入（URL/粘贴/文件）、更新单个/全部、切换/重命名/删除 |
| `ToolsView.swift` | 工具入口列表 + 关于 |
| `ConnectionsView.swift` | 连接列表、搜索、断开单个/全部、自动刷新 |
| `LogsView.swift` | 日志级别筛选/搜索/复制/清空本地视图、自动刷新 |
| `SettingsView.swift` | 深浅色、IPv6、嗅探、局域网共享、统一延迟、TCP 并发、日志级别、按需连接、测速地址 |
| `AppSettings.swift` | 设置与离线预选（模式/节点）持久化，核心设置 payload |
| `TunnelManager.swift` | VPN 配置加载/保存/启停、按需连接、命令封装、流量轮询与曲线采样 |
| `ProfileStore.swift` | 配置存沙盒；订阅下载带 UA，解析 `subscription-userinfo` 与文件名 |
| `Models.swift` | 命令契约、模型、响应解析（多键名容错） |
| `Theme.swift` | Material 色阶与延迟色阶 |
| `FlClash.entitlements` | 已授权子集（不带 application-groups） |

## 与扩展的契约

- 启动带入（`providerConfiguration`）：`configYAML`、`name`、`mode`
  （rule|global|direct）、`selectedProxies`（`{组名: 节点名}`）、
  `settings`（`ipv6/sniffing/allowLan/unifiedDelay/tcpConcurrent/logLevel`）。
  YAML 超过 1MB 状态区警告，超过 8MB 拒绝开启并说明（阈值待真机校准）。
- 运行中命令（`sendProviderMessage`，请求 `{"cmd": ..., ...}`，
  响应平铺顶层 JSON，错误 `{"error": "..."}`）：
  `status` / `traffic` / `logs` / `proxies` / `select{group,name}` /
  `mode{mode?}`（无参查询、带参设置）/ `connections` /
  `closeConnection{id}` / `closeAllConnections` /
  `delay{group?,name?,url?,timeout?}`（回 `results:{节点名:ms}`，-1 超时 -2 失败）/
  `settings{...}`（热应用，失败回 error，主 App 回滚开关）。
- 隧道未运行时不发命令、不假装生效：模式/节点/核心设置可预选，
  开启时经 providerConfiguration 带入；测速/连接/日志明确提示先开启。
- 按需连接由主 App 写 `NEOnDemandRuleConnect`，不经扩展。

## 架构约束（真机实测）

- 主 App `com.lalve.livecontainer`，扩展 `com.lalve.livecontainer.tunnel`；
  App Group 不可用，不依赖它。
- 流量连接期间每 1 秒轮询，状态/连接数每 5 秒；断开停轮询清速率。
- 连接中切换配置弹确认（切换并重启 / 只切换下次生效）；
  更新订阅后明确提示需重新开启。
- 与 LiveContainer 同 Bundle ID，安装会覆盖容器，装前备份。

## 未验点

1. 本机无 Xcode，只做静态自查（括号配平、符号引用、接口一致），未编译。
2. providerConfiguration 大 YAML 上限与 1MB/8MB 阈值需真机校准。
3. 扩展侧命令响应字段需联调（主 App 已做多键名容错）。
4. 深浅色与各页视觉需真机/模拟器验收。
