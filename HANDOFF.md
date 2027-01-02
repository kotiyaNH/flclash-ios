# HANDOFF

## 2027-01-02 #57 本地 MRS 阻断配置切换（真机翻车）
- **证据**：#57 真机报错「本地规则集「private_domain」是 MRS 格式，无法在 iOS 内联，未切换配置」，隧道开不起来、流量 0。
- **根因**：HTTP MRS 预下载后在 _compose 改写为 type:file，紧接着 _inlineFileProviders 把它当本地 MRS 拒绝并抛错阻断整份配置（自相矛盾路径）；真本地 MRS 也无下发路径。
- **修**：已下发（providerFiles 命中）的 MRS 跳过内联；真本地 MRS 读 App 沙盒字节经 providerFiles 下发扩展（同 HTTP MRS，>2MB 降级）；单个 rule/proxy provider 处理失败一律降级跳过并记 warning（删 provider、删悬空 RULE-SET 引用、组空补 DIRECT、内联坏行跳行计数），绝不阻断配置切换/隧道启动。
- 验证：静态核对；CI+真机为准（打开无报错、隧道能开、闲鱼/小红书速度）。

## 2027-01-02 核心 TLS 根证书全坏：DNS 改 UDP+MRS 文件下发+日志开关（#55 之后，日志实锤）
- **证据**：真机日志 412 行，404 行 `invalid peer certificate: UnknownIssuer`。排除规则已命中 DIRECT（DomainSuffix/xhscdn.com 350 条），但 DIRECT 拨号 DNS 全失败——direct-nameserver 是 DoH、核心根证书验不过；4 个 MRS provider（geolocation-!cn/cn_ip/cn_domain/private_domain）App 预下载因「不支持 MRS」保留核心拉取，核心拉取同因失败，每次打开报错。外部开启切回至少三错即 provider 错误横幅。
- **修 DNS**：applyDNSMode 默认上游全改 UDP（direct/proxy-server 223.5.5.5+119.29.29.29，nameserver 1.1.1.1+8.8.8.8 经代理），订阅自带 https/tls 上游一律改写 UDP 等价（alidns→223.5.5.5、doh.pub→119.29.29.29、其余→1.1.1.1/8.8.8.8），覆盖 nameserver/direct/fallback/policy。
- **修 MRS**：App 侧下载/缓存 MRS 字节，base64 经 providerConfiguration.providerFiles 下发，扩展写 home/rules/<name>.mrs，配置改 type:file path ./rules/<name>.mrs，核心不再拉取；>2MB 保留核心拉取并记日志。
- **日志开关**：删 overlay 强制 iOS 常开日志订阅（关了仍记录、删了重播）；后端环形去重计数跨订阅保留，清后不重播。
- **自证**：快速检测加当前连接直连/走节点条数与样本（host+命中规则），排除排没排一眼可见。
- 验证：静态核对；CI+真机为准（闲鱼/小红书图片、打开无报错、日志开关）。

## 2027-01-02 排除应用慢（#54 之后）
- **根因**：排除域名被并入 fake-ip-filter 拿真实 IP，嗅探默认关，核心只见 IP、注入的 DOMAIN-SUFFIX,DIRECT 匹配不到域名，流量落回订阅规则走代理，排除应用比直连还慢。修：filter 只留 lan/local，排除域名保留 fake-ip 映射，DIRECT 拨号时经 direct-nameserver 解析真实地址。
- **清单**：闲鱼只有 goofish/xianyu，图片 alicdn 未覆盖；补 alicdn/taobao/tbcdn，旧勾选自动补齐迁移。
- **关排除不回退**：设置只在隧道启动时读，运行中改开关旧注入残留。修：排除页改动防抖 800ms 后自动重启隧道重下发，文案同步。
- 全面排查其余项：三模式/provider 预下载/统计/开关一致/底部R角/快速检测为 #50-#54 已修待真机复测；kill-switch 默认关注释误写 default on 已改；selfcheck 23/2/3，2 不过为 prototype 旧 Bundle ID（不在 app 构建路径，既有）。
- 验证：静态核对；CI+真机为准。

## 2027-01-02 #53 三问题：provider 证书报错+大R角+勾选排除全网断（#53 之后）
- **provider 报错**：全新容器无缓存，HTTP rule-provider 由扩展核心在 config.apply 期（隧道未起、直连）首拉，核心内置根证书拒 peer（invalid peer certificate），geolocation-!cn 空集→规则落空到 MATCH,DIRECT，出口中国 IP。修：App 侧（系统根证书）预下载 HTTP provider 并内联（缓存优先、并行、25s 超时、>4MB 保留核心拉取、下载失败保留 HTTP 不阻塞），核心不再首拉。
- **大R角**：dock 侧边距 21、底边距封顶 8 与屏幕大圆角不同心。底边距改与侧边同为 21（不超过系统安全区、下限 12），仪表盘卡片圆角 34→38 近同心。原版 UI 不动。
- **勾选排除全网断**：fake-ip-filter 注入 `+.域名` 语法被核心整份拒收，且 aggressive 降级源仍含注入，三级连环失败落 MATCH,REJECT 黑洞。修：filter 改域名+`*.域名` 对；apply 加第④级去注入重试（注入前原文 aggressive，排除不生效但不黑洞）。
- 验证：py_compile、锚点对上游钉版核对；CI 首编+真机复测为准。

## 2027-01-02 新证书 Bundle ID+底部+快速检测卡片（#52 之后）
- **签名改回来**：kotiya 新证书描述文件权限全（networkextension 含 packet-tunnel-provider、vpn.api allow-vpn），应用 ID `app.ursamajor7300.green9845`、Team `QSX748BN92`、有效期至 2027-11-22、App Groups `group.fbadc4e0d152b141.1~.5`。主 App Bundle ID 改 `app.ursamajor7300.green9845`、扩展 `app.ursamajor7300.green9845.tunnel`：workflow（txt 与实际 yml 同步）perl 改 ID 与验包断言、tunnel-project.yml、AppDelegate providerBundleIdentifier、apply_overlay CFBundleURLName、扩展 logger/error domain、selfcheck 期望 ID、README 全同步。App Group 签名后不可访问教训不变，通信仍 providerConfiguration/sendProviderMessage，不因新证书有 App Group 改回去。只产未签名 IPA，kotiya 在 ESign 用新证书签，不索要 .p12/密码。不再覆盖 LiveContainer，可与旧包共存；新包数据独立，订阅/配置需重新导入（旧包数据不自动迁移）。
- **底部**：iOS 27 无小横条但系统仍报底部安全区，#52 跟随安全区留空白带、胶囊浮压最后一张卡。dock 下边距封顶 8（不按版本特判、不预留小横条），insetOf 同源缩小，四页底部 padding 同步，最后一张卡可完整滚出。
- **快速检测卡片**：排除页生效状态改卡片——结论词置顶、四项标签对齐成行、快速检测整行按钮，与原版深色协调，无状态圆点。状态不一致根因：排除页只在打开时读一次状态、仪表盘 2 秒轮询；改排除页同频 2 秒轮询 modeSnapshot。
- 验证：静态核对锚点/ID 引用；CI 首编+真机复测为准。

## 2027-01-01 直连模式出口不回中国+PRE+底部+流量统计（#51 之后补批）
- **直连实锤**：仪表盘「出站·直连」选中、运行中，出口仍香港同 IP；直连下 dnsleaktest 与规则模式相同。根因三选一结论：**B+C**——mode patch 本身真进核心（扩展 config.patch+general 回读确认，`handleMode`），但①已有连接不随模式切换断开（浏览器连接继续走节点），②仪表盘出口探测缓存不失效（后端 watchRoute 恒 epoch0/version0，模式切换不递增路由版本，routed probe 判缓存新鲜不重探）。DNS 仍香港是预期：隧道 DNS+faked-ip 下解析永远经核心 nameserver 出境，与出站模式无关；直连只让网站流量直连。
- **修**：模式切换确认后扩展 `closeAllConnections` 断旧连接；后端 watchRoute 改版本流，模式切换递增版本强制出口重探；快速检测出口改主 App 新连接直连探测（走隧道、服从当前模式、不吃缓存）；直连结论明说「网站流量直连、运营商可见（DNS 仍经核心解析，不走运营商）」，不凭 DNS 干净判已保护。
- **PRE 红斜条**：上游 APP_ENV 未传 dart-define 时默认 'pre'，AppEnvManager 画 prerelease 角标。overlay 改 bootstrap 默认 'stable' 去掉；isPre 无其他功能影响。
- **底部**：不单独适配小横条、不按版本特判。dock 底部 margin 改为只跟系统实际安全区（MediaQuery.padding.bottom，没有就是 0），不再叠加预留空白；内容底部 padding 本就含 dock inset，最后一张卡可滚出胶囊遮挡。
- **流量统计全 0**：后端 takeUsage/分流采样本已实现，但上游 collect 定时依赖 core-status 链路在 iOS 不可靠触发，队列不累积。修：后端运行中每分钟自采样入队（每分钟增量打自己的时间戳，日/周/月可分），上游 collect（开统计页）入库。app/domain 维度 iOS 无来源仍为空，代理/直连/总量有数。
- 验证：py_compile 过、selfcheck 基线同；CI 首编+真机复测为准。#51 只含快速检测本体，本批在其后一包。

## 2027-01-01 一键快速检测（排除页生效状态行）
- **需求**：kotiya 要 App 内一键快速检测，几秒内给明确结论，不跑 dnsleaktest 长测试（其 Extended test 已于 22:13 真机通过：出口香港、DNS 全香港 Amazon/腾讯云+1 新加坡腾讯云、无国内运营商 DNS）。
- **实现**：排除页「生效状态」行加「快速检测」按钮（TonalButton 复用）；后端 `IosCoreBackend.quickCheck()` 并行探测——模式核心回读、出口 IP/国家（复用仪表盘 outboundIp 探测，4s 超时）、DNS 解析 example.com 看是否落 fake-ip 段 198.18.0.0/15（核心本地应答证据）。全程 10s 超时兜底，只读不改设置不切模式。
- **判定**：隧道未开/直连模式/出口为中国→「未保护」明说运营商可见；出口探测失败→「无法确认，未测出不算通过」；DNS off→「部分保护」；其余→「已保护：X模式，出口Y，DNS…」，并附排除条数（注明当前模式是否生效）与锁定状态。结论不夸大：fake-ip 判定只证明核心应答 DNS，不等同完整泄漏测试。
- 验证：selfcheck 25/0/3 基线同；无本地 Dart SDK，CI 首编+真机复测为准。

## 2027-01-01 #49 真机复测修复（排除页空白+模式反馈+生效状态）
- **排除页空白根因**：`94ad410` 的 `ListView.builder` 用 `itemExtentBuilder: (i,_) => i>=1 && i<=visible.length ? 64 : null`，Flutter 文档明确返回 null 表示索引超出末尾，index 0 返回 null 让 SliverVariedExtentList 认为列表已结束，整表不渲染（标题/底部「已选 63」在、列表全黑）。修：去掉 itemExtentBuilder，保留 builder 懒加载+域名集缓存+无 Opacity+短副标题。同类用法扫仓：仅 `app/lib/views/proxies/group_tabs.dart` 一处且 null 只在越界时返回，用法正确、非 iOS overlay 构建路径。
- **模式反馈**：`apply_overlay.py` 补丁上游 `outbound_mode.dart`——切换成功弹上游横幅「已切换到X模式」、点当前模式弹「当前已是X模式」、卡片标题带当前模式名；核心拒绝仍走原错误横幅。另补尾部 edit 的 failures 检查（此前 current_outbound 补丁锚点失败不拦构建）。
- **生效状态自证**：排除页底部加「生效状态」行——模式（隧道开时为扩展 status 核心回读，关时明示下次开启生效）、排除域名条数与启用状态、DNS 模式、全流量锁定开关，并注明排除/DNS/锁定下次开启隧道注入。后端 `engineStatus()` 捕获 status 的 mode 字段，新增 `modeSnapshot()`。
- **安全口径**：直连模式不走代理；kill switch 默认关，断开瞬间有泄漏窗口；节点方可见连接元数据。模式横幅是切换动作反馈，是否真生效以生效状态行核心回读+分流实测为准。
- 验证：py_compile 过、补丁锚点对钉版上游原文各命中 1 次、selfcheck 25/0/3 与基线同。无本地 Dart/Flutter SDK，CI 首编+真机复测为准。

## 2026-12-31 #34 补丁增量（叠在 `d100bd5` 之上：常开日志流/原生诊断环/延迟下发网络设置/去 ASN 拷贝）
- **日志页常开（补 `d100bd5` 漏项）**：上游 `lib/models/config.dart` 默认 `openLogs: false`，`CoreManager._syncLogFeed()` 不订阅 `watchLogs()`，即便 `d100bd5` 存了 `_lastStartFailureLines` 也无人拉取。已补 `apply_overlay.py` 补丁 `lib/manager/core_manager.dart`：iOS 上常驻订阅 `watchLogs()`（不受默认 `openLogs: false` 拦住）。
- **原生诊断环 + plist 清洗**：`AppDelegate.swift` 增 `diagLock`/`diagnosticLogs` 环形缓冲（200 条）+ `NEVPNStatusDidChange` 监听（断开/invalid 时异步拉 `fetchLastDisconnectError`），新增 `diagnosticLogs` 通道方法（离线可读），并递归剥离 `providerConfiguration` 内 `NSNull` 防 `saveToPreferences` 失败；`ios_backend.dart` 增 `_diagLogs`（记 `_requireEffectiveConfig`/单节点 `delay` 错误）并在 `watchLogs()` 合并本地 `_diagLogs` 与原生 `diagnosticLogs`。保留 `d100bd5` 的 `killSwitch` 断开自动关锁重试、110s/120s 超时、失败尾部回传与 `tunnel_off`/`config_not_effective` 横幅提示。
- **隧道启动序与内存**：`PacketTunnelProvider.swift` 将 `setTunnelNetworkSettings` 移回 `config.apply`/`startupPatch` 之后、`acquireTunnelFD()` 之前（对齐真机已连 `874c2f4`，避免启动期长时间挂在无读者 utun 上）；`geoSeeds` 暂跳过拷入 `ASN.mmdb`（9.1 MiB，缓解 50 MB 扩展 Jetsam，立即生效；`flclash-ios-app.yml.txt` 同步 `INCLUDE_ASN: "false"`）；`tun.start` 后异步记 `core.stats` RSS。
- **排除页清理**：保留 `d100bd5` 的 `iOS 构建号` 行；另移除未用 `common.dart` import、缓存 `AppBarSearchState`。已解包实查 #34 `App.framework/App` 确认 `启用排除`/`没有匹配的应用`/`排除应用`/`取消全选`/`accessEnabled`/`accessTouched` 全在包内（支持 `d100bd5` 的安装缓存/固定 build 号结论）。
- **验证**：`py_compile apply_overlay.py`、`docs/selfcheck.py` 过 23 / 不过 0 / 警告 5（基线）、钉版 FlClash `3bd22c4` 实跑 `apply_overlay.py` 全锚点命中 `EXIT=0`；无本地 Xcode/Flutter SDK，首编以 CI 为准。

## 2026-12-31 #34 隧道开不起来+日志页空白（已修，未推送）
- 真因链：Dart startEngine 与 AppDelegate startTunnel 同为 30s 预算互赛，AppDelegate 到期主动 stopVPNTunnel 杀掉仍在 connecting 的隧道；扩展启动关键路径上还串行 await 纯诊断 capabilities(10s)+validate(30s)、log/engine 两流串行订阅（各两档×10s）、patch 逐项 15s，冷启动（geo 种子+核心+apply 拉 provider）很容易超 30s 被误杀。失败后 command 通道被 disconnected 门控、扩展进程可能已消失，watchLogs 又吞错且不读 startupEntries，日志页必然空白。
- 修：Dart 120s / AppDelegate 110s 且超时不再杀隧道（engineStatus 轮询对账）；kill switch 开时 connecting→disconnected 快速失败自动关锁定重试一次并带 warning（save/权限错与超时不重试）；扩展诊断挪到 tun.start 后异步、两流并发订阅、启动 patch 超时 15→6s；command() 加 Swift 侧超时（sendProviderMessage 原无超时会挂死 future）；启动失败尽力抓扩展 startupLogs 随结果回 Dart，watchLogs 把失败行+启动尾巴发进日志页（每失败一次），核心环为空时用 startupEntries 兜底，环行 ISO 时间戳剥离去重。
- 文件：app-ios/overlay/lib/core/ios_backend.dart、app-ios/overlay/ios/Runner/AppDelegate.swift、prototype/Tunnel/PacketTunnelProvider.swift。验证：selfcheck 25/0/3；本地无 Dart/Swift SDK 未编译，CI 首编+真机复验为准。

## 2026-12-31 #34 排除页旧样真因：安装身份缓存（已修，未推送）
- 排查结论：路由/锚点无误——tools（_IosAccessItem）与 network TUN 区两入口都指向 IosAccessView，安卓 AccessView 在 iOS 被 isAndroid 门控不可达；overlay 锚点缺失会让 apply_overlay 退出 1 拦构建，不会静默半套；CI 每轮全新克隆 /tmp、无 Dart 构建缓存（仅 Flutter SDK 与 concord 核心缓存）。新 build() 只要运行，彩色头像/搜索/全选/启用开关必现（与上游 access.dart 同款 Scaffold/ListItem 用法），故真机跑的是旧二进制。
- 真因：每包身份完全相同——CFBundleVersion 恒为上游 pubspec 的 2026110401、IPA 文件名恒为 FlClash-iOS-unsigned.ipa，侧载（ESign）按同版本/同文件名缓存或覆盖安装未真正替换，装的仍是旧包；包内新代码与真机旧样并存由此而来。
- 修：workflow flutter build 加 --build-number=run 号 + --dart-define=IOS_BUILD=run 号，IPA 文件名带 run 号，验包断言 CFBundleVersion=run 号且 App.framework 含「启用排除」；排除页底部加「iOS 构建号」行可当场核对装的是哪包；apply_overlay 末尾加排除页接线标记断言（tools/network 入口 + ios_access 新元素），防旧 overlay 混入。workflow txt 仍须浏览器整文件替换才生效；下包安装前先删 ESign 里旧 IPA 缓存再装新文件名包。
- 验证：overlay 叠上游副本实跑全锚点命中 EXIT=0；workflow YAML 解析过；selfcheck 25/0/3 与基线同。未推送。

## 2026-12-31 VPN 关时测速提示（本地改，未推送未构建）
- 根因：后端 testDelay 关隧道抛 core_unavailable，上游 _probeDelay 只记 debug 日志+静默 cancelDelayTests，UI 无提示、旧延迟读数留红；系统外关 VPN 时 _running 缓存还可能过期放行到扩展 -2。
- 修：_requireEffectiveConfig 改抛 tunnel_off「VPN 未开启，请先开启 VPN 再测速」/config_not_effective；testDelay 前合并刷新状态（开时 2 秒窗内一次、关时每次快查）；扫测中途关隧道（隧道未连接/未配置/扩展已停止）统一转 tunnel_off 不种子 -2。apply_overlay 给上游 _probeDelay 加补丁：这两码每轮扫测只弹一次 warning banner 后取消其余探针，不写延迟值故不红；其他平台不发这两码无影响。出口 IP/服务检测同走新码与文案。
- 验证：selfcheck 25/0/3；overlay 叠上游副本 apply_overlay 实跑全锚点命中 EXIT=0。无 Dart/Flutter SDK 未编译，CI 首编+真机为准；旧的已红读数不清除（无清除 API），提示后开 VPN 重测覆盖。

## 2026-12-30 三 bug 修复 + 排除页（已批准推送构建，不发 Release）
- 检测写死：扩展 handleCommand 加 probeOutboundIp/probeServices 转发 core probe.outboundIp{proxy,urls,timeout,reuse?}/probe.services{proxy,names,timeout}（含 RPC 名别名，services 裸数组包 items、缺 items 报错）；Dart outboundIp/checkServices 改走 _cmd 按上游 DTO fromJson 形状解析（stamp 顶层 epoch/version，字段防御填充），不再回不支持/[]。
- 测速：Dart 读 delay error 按节点记录、缺 value 抛 delay_failed（不用 core_unavailable，免一坏节点取消整组扫测）；信号量限并发 4（上游 32 并发压扩展）；删盲重试；去每探针 engineStatus，改读状态缓存 configLevel/lastError，level0（fallback 空配置）engineStatus 报 failed 带 fault，testDelay/probe 前报配置未生效带错。扩展 delay 缺 value/core error 带 error 回。
- 流量造零：扩展 traffic 无样本回 hasSample:false + subscribed/events/unparsed/failures/streamError 诊断（onlyProxy 无样本 error 带诊断）；Dart watchTraffic 无样本不造零、保留上一样本继续轮询，用量 snapshot/reset/take 见 hasSample:false 不入账不重定基；traffic 订阅加第二档重试（去 credit/maxBatch* 攒批键、保留 intervalMs/onlyProxy，trafficProxy 不再只有一档）。
- 排除页：每应用品牌色+首字头像替全同占位图标；官方 Scaffold 搜索（searchInBar）+ 全选/取消全选（只作用可见行）+ 启用开关（关时勾选保留、隧道不注入排除域名，IosTunnelSettings.load 认 ios.accessEnabled）；预置全勾选迁移：prefs 域名集恰等于全集且无 ios.accessTouched 交互标记时一次性清除，手动全选有标记不清。原路由/DNS/MTU/锁定/手动域名功能保留。
- 验证：selfcheck 25/0/3（与基线同）；overlay 叠上游副本 apply_overlay 实跑全锚点命中 EXIT=0；迁移/信号量逻辑仿真过。Dart/Swift 无本地 SDK 未编译，CI 首编为准；构建由主聊盯。

## 2026-12-30 打包 chmod 容错修复
- 根因：framework 未必有同名二进制（objective_c.framework 无 objective_c 文件），打包步 chmod 缺失文件在 set -e/pipefail 下 exit 杀步。
- 修 app-ios/flclash-ios-app.yml.txt 打包步：主二进制/扩展、Mach-O 全扫（find -print0 + file 识别）、framework 同名二进制三处均先 [ -f ] 判存、缺失跳过明示、chmod 失败 || true 不 exit。全仓（除上游 app/）扫 chmod 仅此文件三处，无同类残留。YAML 解析过；本地仿真 objective_c 缺失只跳过、EXIT_OK。
- 实际 workflow 须浏览器整文件替换 txt 后才生效。

## 2026-12-30 十路迭代第5-9版统一推送（不构建，待真机复验）
- 本批文件：app-ios/overlay/lib/core/ios_backend.dart、app-ios/overlay/lib/views/ios_access.dart、prototype/Tunnel/PacketTunnelProvider.swift、prototype/Tunnel/ConcordCore.swift、prototype/Shared/ConfigSanitizer.swift、app-ios/tools/apply_overlay.py、app-ios/overlay/ios/Runner/AppDelegate.swift、app-ios/overlay/ios/Runner/SceneDelegate.swift（新）、app-ios/flclash-ios-app.yml.txt、app-ios/README.md，及本 HANDOFF。
- 验证：docs/selfcheck.py 过 25 / 不过 0 / 警告 3（警告为既有口径：tunnel.geo/tunnel.start 通知名、App/Tunnel 未定义引用粗查白名单缺项）；推送前远端 main head 与上次同步一致，SceneDelegate.swift 远端不存在确认为新文件。
- 本批不构建、不发 Release；推送触发的 run 由主聊取消。

## 2026-12-30 功能复刻缺口清单（三路审计，修高影响中）
- 真可用主干：启停/模式/选节点/测速/流量/连接/日志/用量总量/订阅导入更新/附加规则/patch覆盖/http+file provider内联/备份WebDAV/主题手动色/排序名称。
- 假（P0修）：preview/validate恒过、providers list/update/sideLoad、inspectRuleSet不下载、dumpRuleSet/updateGeo/clearDnsCache空成功、onlyStatisticsProxy隧道不读、sniffer被settings写死false覆盖、externalController/auth/mixedPort/allowLan/findProcess/minimizeOnExit开关无效、跟随系统色回退固定红、ruleList恒空、validateProxies/Filters恒空、trustInbounds无效、恢复后可能不重应用、geo自动更新被清洗强制关。
- 缺/死路：内置编辑器全死（配置/script/provider/覆盖）、script执行抛错、age解密、proxyDefinition恒null（加入本地代理死）、离线代理页空、出口IP/服务状态/DNS查询段空、用量维度空+分流无数据、快捷方式/AppIntents/Widget全无、后台自动更新无BGTask、字体列表只剩默认、网络页空区、iOS设置不进备份、每应用排除/Tailscale/MITM/进程规则平台无解明说。
- 修法：preview真compose、隧道转发provider/rule/geo/dns命令、假开关iOS隐藏、proxyDefinition查表、离线列表、delay种子、accent色/UIFont/长按快捷方式、纯文本编辑器兜底。

## 2026-12-30 Swift 编译审计 + includeAllNetworks kill switch（待真机复验）
- 审计：AppDelegate/PacketTunnelProvider/ConcordCore(+ConfigSanitizer) 本地 swiftc -parse 全过、桩模块 typecheck 全过（桩保真度有限，CI 首编为准）；无重复定义、无 iOS17+ API（部署目标 17，includeAllNetworks 14/excludeLocalNetworks 14.2/excludeAPNs·excludeCellularServices 16.4 均无需 availability 守卫）；仅警告为 NSLock 在 async 上下文（SWIFT_VERSION 5.0 下是警告，升 Swift 6 语言模式前须改 scoped locking）。修真问题：punycode 超长 IDN 标签 UInt32 溢出陷阱（先限 63）、ConcordCore 流首响应无 sub 时 handler 泄漏、AppDelegate open(url) 未用返回值警告。
- kill switch：默认开 + 排除页开关（ios.killSwitch，下次开启生效）。AppDelegate 定版 proto.includeAllNetworks，excludeLocalNetworks/excludeAPNs/excludeCellularServices 显式 true（局域网/推送/蜂窝服务直连保可用），enforceRoutes 显式 false。与 excludedRoutes 系统互斥（锁定开时系统忽略排除路由）：有排除路由时优先排除、抑制锁定，启动结果 warning + 扩展 status.trafficGuard.includeAllNetworks/killSwitchSuppressedByExcludedRoutes + 启动警告明示，不静默。手动断开恢复直连（非 always-on，无 on-demand）；DHCP/强制门户/VoLTE/手表流量系统恒例外。原型 App TunnelManager 未同步（仍旧口径，待定是否跟）。
- 验证：selfcheck 25/0/3；Dart 无本地 SDK 未 analyze，CI 为准。

## 2026-12-30 持续迭代第三批（待真机复验）
- Dart：takeUsage 批次队列持久化去重（同 id 重放靠 DB、ack 只认队头、stop/reset 不丢批）、direct/node 分流（扩展 entries/分流总量/onlyProxy 探针/模式判定，无来源不编造）；日志级别别名折叠+按级过滤+去重按出现次数；connections 全字段安全映射；编辑器/MITM/Tailscale/按需连接/TUN 区 iOS 明说不支持，backend 不再假成功。
- 隧道：sniffing 启动定版进 YAML sniffer.enable（热改明说重启）；fail-closed guard 提前下发网络设置、fallback 先 MATCH,REJECT；geo 四件套种子校验（MMDB 魔数+体积）缺失不崩。
- workflow txt：geo sha256+大小钉版（上游只有滚动 latest，每日重建后须更新 env 钉值否则 geo 步真失败）、ASN.mmdb 打包（INCLUDE_ASN 可关）、验包改解 IPA 本体全扫（需浏览器整文件替换才生效）。
- 验证：selfcheck 25/0/3；overlay 锚点上游副本实跑全命中；清洗 harness 25 断言、geo 校验 8 断言、验包仿真三雷全报。Dart/Swift 未本地全编译，CI 首编为准。

## 2026-12-30 持续迭代第二批（待真机复验）
- Dart：applyConfig 真 compose（recipe.patch 全 op/condition、outbound 引用解析、file provider 内联、script 明说不支持不静默丢、失败回滚）；分享链接 decode/encode/convert（ss/vmess/vless/trojan/hy2/anytls 等）；start/stop/apply/patch/select 串行化；patch settings/mode 回读 confirmed 不符抛错回滚。
- 原生：NE start 等真 connected、stop 等真 disconnected（超时/失败附 lastDisconnectError，stop 返回 map）；启停串行；本地网络权限真探针、openAppSettings 真跳；link 通道 + iOS 深链走 androidLinks。
- Info.plist/图标：apply_overlay --ios-plist-icon 写相机/相册/本地网络/定位键、clash/clashmeta/flclash scheme、合成不透明 AppIcon；workflow txt 调用并验包断言（需浏览器整文件替换才生效）。
- 隧道：excludedDomains 注入形态/去重/IDN punycode、fake-ip-filter 并入 lan+排除域、system:// 死循环上游移除、dnsMode off 缺失警告、excludedRoutes 整段重叠保护；免责声明拒绝 iOS 循环重问不僵尸。
- 验证：selfcheck 25/0/3；隧道纯函数 harness 40+ 过；plist/图标沙盒实跑；Dart/Swift 未本地编译，CI 首编为准。

## 2026-12-30 持续迭代审计修复（待真机复验）
- Dart：apply 缺文件抛错、preview 坏订阅拒绝、_running 校准、patch 设置缓存/错误上抛、general 回读缓存、select 成功后落表、delay 缺失 -2、用量重置快照/总量回退处理、close 空列表不再关全部、连接强转安全、日志去重有界且只取一路、命令 15s 超时。
- Tunnel：KVC fd 须 >2 且扫描验证为 utun；worker 自动回 2。
- workflow txt：验包 nm 去 -g、全 Mach-O chmod 755、删全部 _CodeSignature（需浏览器整文件替换才生效）。

## 2026-12-29 原版 UI 包真机闪退修复

- 根因（双路审计）：首帧 ConnectivityManager 走 else 桌面分支调未初始化
  RustLib networkChanges 抛错→ErrorWidget→Navigator 未挂载→
  application.dart exit(0) 无声闪退；link/wifi 同类 else-Rust 触点一并门控，
  exit(0) 改 iOS 记日志重试 attach。
- AppDelegate 旧式注册与 UIScene 模板冲突：改 FlutterImplicitEngineDelegate
  didInitializeImplicitFlutterEngine 注册插件与双通道（window 时为 nil）。
- 打包：Mach-O 统一 chmod 755、删 Frameworks 旧 ad-hoc _CodeSignature，
  防 ESign 漏签 App/sqlite3 被 dyld 瞬杀。workflow txt 已改，实际 workflow
  须浏览器整文件替换后才生效。

## 2026-12-29 原版 Flutter UI 整包集成（app-ios overlay）

- kotiya 批准处理已克隆上游代码。仓内只放 overlay（app-ios/），CI 克隆
  FlClash 钉 3bd22c4 + 子模块 prism_ui/concord，叠 overlay 后构建；
  隧道 appex 单独 XcodeGen 构建后嵌入 Runner.app/PlugIns。
- iOS 后端 lib/core/ios_backend.dart：applyConfig 存配置、startEngine
  开隧道、stopEngine 关隧道，流量/代理/日志/连接轮询扩展命令；
  累积使用量差分入账原版 usage 数据库；排除页改路由/域名+DNS 模式+MTU
  （iOS 无 MDM 不能按应用排除，明说）；Tailscale/MITM 明说不支持。
- workflow 暂存 app-ios/flclash-ios-app.yml.txt，须浏览器补入
  .github/workflows/；prototype workflow 换新版 txt 同样待浏览器整文件替换。
- ⚠️ 同 Bundle ID com.lalve.livecontainer 覆盖 LiveContainer，装前备份。

## 2026-12-29 隧道性能/DNS 防泄漏/真机三 bug（只改隧道与清洗侧）

- 性能：MTU 默认 1280→1400（可调 1280/1400/1500，`providerConfiguration.mtu`）；worker 固定 2→自动按核数封顶 4（`workerThreads` 0=自动），内存看门狗 44MiB/6MiB 不变，进程复用时实际值 status 如实回读；logLevel 默认 info→warning 且 log.watch 跟随级别（旧版写死 info）、热改重订；sniffing 未传默认关（fake-ip 已有映射）；log/connection/engine 流攒批 250ms→1s 降载；status 编码缓存。
- 排除：`excludedRoutes`（[String] CIDR→NE excludedRoutes，覆盖隧道/DNS/fake-ip 段的条目跳过记诊断）；`excludedDomains`（[String]→注入 DOMAIN-SUFFIX,…,DIRECT 规则，NE 无域名路由排除，改 DNS matchDomains 会泄漏故不用）。
- DNS 防泄漏：`dnsMode` fake-ip（默认）/redir-host/off（off=不覆盖订阅）；fake-ip/redir-host 改写 dns 段定版 enable/enhanced-mode、`respect-rules: true` 远程解析走代理、`direct-nameserver` 国内分流、缺失上游补齐，订阅 nameserver/nameserver-policy 保留（清洗只删 dns.listen）；关 IPv6 时 dns.ipv6=false 拦 AAAA、v6 路由保留；注入被核心拒绝时 aggressive 用改写前 YAML 降级。节点出口 IP 质量（机房广播等）App 改不了，不误导。
- 真机三 bug：流量/连接恒 0——订阅失败最小参数重试+延迟重试+命令补订、事件 data 单对象不丢、traffic/connection 字段形状宽容归一化、status.streams 诊断计数（events/unparsed/lastEventAt/lastKeys）；节点名 emoji U0001F500——清洗 unquote 与输出 YAML 双引号 \U/\u 转义解码（单引号/普通文本不碰），本地解析同步；mode 切换无法识别——handleAppMessage 必回 JSON、mode 请求容错+回读确认统一 {ok,mode,confirmed}。
- 验证：selfcheck 25 过/0 不过/3 警告（与基线同）；本地 Swift 抽逻辑真编译断言全过（harness 抓到 maskedBytes UInt8 移位溢出崩溃已修）；未真机验证，CI 编译与真机测速/DNS 泄漏检测待验。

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

- 2027-01-02 #56 build run cancelled before runner assignment (no jobs); retriggering build, code unchanged (1e379b5).
