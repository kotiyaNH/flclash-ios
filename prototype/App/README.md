# FlClash iOS 主 App（第一阶段最小可用 UI）

SwiftUI 实现，第二阶段再上 Flutter 全量对齐原版。本目录只含主 App，
隧道扩展在同级 `../Tunnel/`（子任务 B），工程文件（project.yml 等）由集成方接。

## 文件清单

| 文件 | 作用 |
|---|---|
| `FlClashApp.swift` | 入口，注入 `TunnelManager` / `ProfileStore` |
| `ContentView.swift` | 四页签骨架（首页/配置/代理/日志）+ 页面骨架 |
| `HomeView.swift` | 状态（未连接/连接中/已连接/断开中…）、开启/停止、流量速率与总量 |
| `ProfilesView.swift` | 配置列表、选择/重命名/删除/更新订阅；导入（订阅 URL / 粘贴 YAML / 文件） |
| `ProxiesView.swift` | 代理组与节点列表、搜索、切换节点 |
| `LogsView.swift` | 核心日志查看，自动刷新开关 |
| `TunnelManager.swift` | `NETunnelProviderManager` 加载/保存/启停、状态监听、流量轮询、`sendProviderMessage` 封装 |
| `ProfileStore.swift` | 配置存主 App 沙盒（YAML 文件 + index.json，当前选择存 UserDefaults） |
| `Models.swift` | 通信协议定义与响应解析（多键名容错）、流量/节点/日志模型 |
| `Theme.swift` | 橙线点缀主题：陶土橙 `#D97757`、奶油纸/暖黑底、深浅色适配 |
| `FlClash.entitlements` | 已授权子集，见下 |

## 架构与通信协议

- 主 App Bundle ID `com.lalve.livecontainer`，扩展 `com.lalve.livecontainer.tunnel`，
  同一份描述文件签名（probe 真机已验证 VPN 能连通）。
- **不依赖 App Group**（真机实测容器不可访问，签名后权限未生效）。
- 配置传递：开启时主 App 把 YAML 全文与配置名写进
  `NETunnelProviderProtocol.providerConfiguration`（键 `yaml` / `name`），
  `providerBundleIdentifier = com.lalve.livecontainer.tunnel`，
  `serverAddress` 用配置名占位（系统要求非空），`localizedDescription = "FlClash"`。
  保存后 `loadFromPreferences()` 再 `startVPNTunnel()`。
- 控制通道：`sendProviderMessage`，JSON。
  - 请求：`{"cmd":"status"|"traffic"|"logs"|"proxies"|"select","group":"...","name":"..."}`
    （`group`/`name` 仅 `select` 用）
  - 响应：必含 `"ok": true/false`；失败含 `"error"` 或 `"message"` 说明原因。
  - 约定字段：`traffic` → `upRate/downRate`（B/s）、`upTotal/downTotal`（B）；
    `status` → `running/version/mode`；`logs` → `logs: [String]` 或
    `[{time,level,message}]`；`proxies` → `groups: [{name,type,now,all:[{name,type,delay}]}]`
    （`all` 也可为字符串数组）；`select` → `{"ok":true}`。
  - 主 App 解析另做多键名容错（见 `Models.swift`），扩展字段微调不至于全盘失效。
  - 隧道未运行时主 App 不发消息、直接报「隧道未在运行」；5 秒无响应按超时。
- 流量：连接期间每 1 秒轮询 `traffic`，每 5 秒轮询 `status`；断开即停并清零速率。
- 连接中切换配置：弹确认——「切换并重新开启」（停隧道→等断开→新配置开启）或
  「只切换，下次开启生效」。更新订阅同理，明确提示需重新开启，不假装已生效。
- 状态文案严格对应 `NEVPNStatus`：未配置/未连接/连接中/已连接/重连中/断开中。

## Entitlements（FlClash.entitlements）

只取描述文件已授权子集，刻意**不带** `application-groups`：

- `com.apple.developer.networking.networkextension` = `[packet-tunnel-provider]`
- `com.apple.developer.networking.vpn.api` = `[allow-vpn]`
- `com.apple.developer.kernel.increased-memory-limit` = `true`

## Info.plist 需求（集成方按此生成，本目录不放 Info.plist）

最低 iOS 17.0（与 probe 一致）。必需/建议键：

| 键 | 值 | 说明 |
|---|---|---|
| `CFBundleDisplayName` | `FlClash` | 桌面显示名 |
| `CFBundleDevelopmentRegion` | `zh-Hans` | |
| `CFBundleLocalizations` | `[zh-Hans, en]` | |
| `UILaunchScreen` | `{}` | 空字典即可，底色跟随系统 |
| `UIApplicationSceneManifest` | `UIApplicationSupportsMultipleScenes = false` | SwiftUI 单场景 |
| `UISupportedInterfaceOrientations` | 竖屏 + 横屏左右 | iPad 另加倒置竖屏 |
| `NSAppTransportSecurity` | 见下 | 订阅下载走 ATS |
| `CFBundleDocumentTypes`（可选） | YAML 类型，`LSHandlerRank = Alternate` | 支持从「文件」/其他 App「打开方式」导入；页内文件导入不依赖它 |
| `LSSupportsOpeningDocumentsInPlace`（可选） | `false` | 配合上条，导入即拷贝进沙盒 |

权限文案：

- **VPN 添加确认**是系统弹窗（首次保存 VPN 配置时出现），没有可自定义的
  usage description 键；文案由系统生成，`localizedDescription = "FlClash"`
  会出现在系统 VPN 列表里。
- 本阶段不需要相机/相册/定位/通知等权限，不要加对应 usage description。
- `NSLocalNetworkUsageDescription`：主 App 本身不访问局域网；若后续核心开启
  allow-lan / 局域网节点探测且触发本地网络弹窗，再加，文案如
  「FlClash 需要访问本地网络以连接局域网内的代理或设备」。

ATS：

- 订阅链接若是 `https`，默认 ATS 即可，无需任何例外。
- 若要支持 `http` 订阅链接，默认 ATS 会拦截下载。两种做法二选一：
  1. `NSAppTransportSecurity → NSAllowsArbitraryLoads = true`
     （自签自用、不上架可接受，但等于全 App 放开明文 HTTP，订阅内容含节点凭据，
     明文传输有被窃听/篡改风险，界面不另行警告时慎用）；
  2. 只对已知订阅域名加 `NSExceptionDomains`（域名不固定时做不了）。
- 建议第一阶段先按默认 ATS（仅 https 订阅）交付，http 订阅需求确认后再放开。

后台模式：

- **不需要** `UIBackgroundModes`。Packet Tunnel 扩展的生命周期由系统管理，
  主 App 退到后台/被杀不影响隧道；流量轮询只在前台连接期间跑。
- 后续若做订阅定时自动更新，再考虑 `fetch` / BGTaskScheduler，那时再加。

工程集成提示（xcodegen 风格，参照 `probe/project.yml`）：

- target type `application`，`PRODUCT_BUNDLE_IDENTIFIER = com.lalve.livecontainer`，
  sources 指向本目录并 excludes `Info.plist`、`*.entitlements`、`README.md`；
  `CODE_SIGN_ENTITLEMENTS` 指向 `FlClash.entitlements`；
  依赖扩展 target 并 embed，链接 `NetworkExtension.framework`。
- ⚠️ 与 LiveContainer 同 Bundle ID，安装会覆盖容器 App，装前必须备份（同 probe 警告）。

## 未验点（本地无法验证，需云端构建 + 真机）

1. Swift 编译：本机无 Swift 工具链，只做了 API 用法自查（见下），未实际编译。
2. `providerConfiguration` 装大 YAML 的上限：VPN 偏好设置对配置体积可能有限制，
   大订阅（数百 KB 以上）保存是否失败需真机实测；若超限需改分片或其它通道。
3. 扩展侧响应字段与本目录约定是否逐字一致（已做多键名容错，仍需联调）。
4. `sendProviderMessage` 在连接中/重连中各状态的实际可用性与超时表现。
5. http 订阅在默认 ATS 下的拦截表现（预期下载失败并报系统错误文案）。
6. 深浅色、横屏、iPad 布局的真机视觉（本地无渲染验证）。
