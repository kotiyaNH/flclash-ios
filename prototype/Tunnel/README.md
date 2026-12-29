# FlClash iOS Packet Tunnel 扩展

扩展 Bundle ID `com.lalve.livecontainer.tunnel`，主 App `com.lalve.livecontainer`。
不依赖 App Group（真机验证签名后未生效）：配置与控制全部走 NetworkExtension
自带通道。核心为 Concord 上游 `bins/ios` 静态库 `libconcord_ios.a`
（concord-net/concord @ `7305c410cbba7d09e75aef7f9e74c8cf85f375c3`），
扩展 target 链接该 `.a` 即可，Swift 侧用 `@_silgen_name` 声明 C ABI，
不需要 bridging header。

## 文件

| 文件 | 内容 |
|---|---|
| `PacketTunnelProvider.swift` | 隧道生命周期、网络设置、fd 交接、主 App 消息协议、内存压力/网络变化监听 |
| `ConcordCore.swift` | C ABI 封装 + JSON-RPC 会话客户端（unary/stream/credit/超时）+ 日志环形缓冲 |
| `FlClashTunnel.entitlements` | 只取已授权子集：`packet-tunnel-provider` + `allow-vpn`（无 App Group） |

## 核心 C ABI（读上游源码核对，非猜测）

来源：`bins/ios/src/abi.rs`、`crates/ffi/src/abi.rs`、`crates/ffi/src/callback.rs`。

```c
// bins/ios：ConcordIosOptions { u32 worker_threads; u64 memory_limit;
//                               u64 memory_safety_margin; }  字段 0 = 核心默认值
int32_t  concord_start(const ConcordIosOptions *options);   // 0 成功，-1 失败；进程内只启动一次
void     concord_memory_pressure(int32_t level);            // 0 无 / 2 warning / 3 critical

// crates/ffi：JSON-RPC 会话（concord_open 是 Dart port 版，iOS 不用）
uint64_t concord_open_callback(deliver, context, release);  // 0 = 核心未启动
int32_t  concord_send(uint64_t session, const uint8_t *data, size_t len); // 1 已收 / 0 无会话
void     concord_close(uint64_t session);
uint64_t concord_adopt_fd(int32_t fd);  // 接管并负责关闭 fd，返回 tun.start 的 handle；0 = 失败且 fd 已关
```

`deliver(context, data, len) -> bool` 在核心线程上串行调用，字节只在回调期间
有效，返回 `false` 表示宿主消失、会话结束；`release(context)` 在核心不再持有
会话时调用一次（open 返回 0 时立即调用）。Swift 侧 `passRetained(self)` 与
`release` 配对保活。

JSON-RPC 口径（`crates/proto/src/registry.rs` 方法表、`crates/message` 信封）：

- 请求 `{"jsonrpc":"2.0","id":N,"method":"…","params":{…}}`，
  响应 `{"jsonrpc":"2.0","id":N,"result":…}` 或 `"error":{"code":…,"message":…}`。
- stream 方法首响应 `result={"sub":N,"snapshot":…?}`，之后事件以
  `{"method":"$/event","params":{"sub":N,"data":[…],"dropped":K?}}` 通知到达；
  客户端以 `$/credit {"sub":N,"n":K}` 补额度（初始额度在 params 里以
  `credit` 字段扁平传入，默认 4），以 `$/cancel {"id":原请求id}` 取消。
  事件溢出时核心发 `{"sub":N,"resync":true}`，宿主摘掉旧订阅、延迟 1 秒
  自动重订拿新快照（连接表先清空）；drop_oldest 流的 `dropped` 只计数偶尔记日志。
  RPC 超时自动发 `$/cancel`，避免 serial 方法（config.apply 等）继续占队；
  在途请求上限 64、单批事件上限 512，保护扩展约 50MB 内存。
- 字段名 wire 上一律 camelCase（如 Traffic 的 `totalUp/totalDown`）。

## 启动调用序列

1. 读 `providerConfiguration` 的 `yaml` / `name` / `mode`（rule|global|direct）/
   `selectedProxies`（组名→节点名）/ `settings`（与 settings 命令同口径），
   `startTunnel` options 同键兜底。
2. 写扩展沙盒 `Application Support/concord-home/profile.yaml`
   （geo/规则集/provider 缓存也落此 home）。
3. `concord_start`（显式传文档默认：2 worker、内存上限 44 MiB、安全余量
   6 MiB）→ `concord_open_callback` → `core.hello`（协议版本 1）。
4. `core.init {"home": …}` → 先订阅 `log.watch` / `traffic.watch`（1s）/
   `engine.state` / `connection.watch`（apply 期日志不丢；订阅失败不拦启动，
   tun 起后与 connections 命令时补订）→
   `config.apply {"source":{"whole":{"path":…,"selection":selectedProxies}}}`。
   apply 超时 90 秒：超时发 `$/cancel` 并 fail-closed 报错停止启动，
   绝不落空配置直连；带 selection 失败时去掉 selection 重试一次再逐组
   `proxy.select` 恢复，profile 本身有硬伤仍报错。
5. apply 后、tun.start 前：`config.general` 探明核心字段 →
   `config.patch` 热应用启动 `mode`/`settings`（失败记 warning 进 status，
   不拦隧道；合并 patch 失败时模式单独重试）。
6. fail-closed guard：参数解析完即 `setTunnelNetworkSettings` 下发双栈默认路由
   + DNS + MTU，清洗/apply/patch 全在 guard 内，启动期流量进 utun 不直连；
   fallback 先 `MATCH,REJECT` 兜底，空配置 fail-open 只作最后手段并明示。
   `status.trafficGuard` 回读 guard 时刻/黑洞时长/fallback 形态。
7. 取 utun fd 并 `dup` → `concord_adopt_fd` 得 handle →
   `tun.start {"source":{"kind":"inherited","handle":H},"mtu":1280,
   "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],
   "dns":["172.19.0.2","fdfe:dcba:9876::2"]}`。
   `tun.start` 成功即引擎 running（核心内部连带 reconcile listeners），
   不需要再调 `engine.start`。
8. 启动内存压力（三档 0/2/3，warning/critical 另瘦身日志/连接缓存，
   critical 再 `core.releaseMemory`）与物理网络变化监听
   （NWPathMonitor 签名变化去抖 800ms → `network.update {interfaceChanged:true}`；
   NWPath 拿不到物理 DNS，故不传 dnsServers，传空会清核心解析器配置；
   断网期不通知，恢复后统一通知）。`sleep` 释放内存，`wake` 做 `network.reset`。

停止：作废代际、取消全部流订阅、清缓存 → `tun.stop` → `engine.stop`
（各 2s 超时，尽力而为）→ `concord_close`。
核心没有停止 API，`concord_start` 进程内只启动一次；扩展进程被系统回收后
自然归零，进程被复用时靠重新 init/apply/tun.start 刷新。

## fd 获取方式

`packetFlow.value(forKeyPath: "socket.fileDescriptor")`——非公开但业界通行
（WireGuard、sing-box 同款）。关键点：该 fd 所有权归 `packetFlow`，而
`concord_adopt_fd` 接管后由核心关闭，所以必须先 `dup()` 一份再交，
原 fd 不动。`adopt` 返回 0 时交过去的 fd 已被核心关闭，不得再 close。

## 网络参数选择

| 参数 | 值 | 理由 |
|---|---|---|
| IPv4 地址 | `172.19.0.1/30` | 与 FlClash 安卓端一致；核心 `vpn_options` 测试即以此口径为准 |
| IPv4 DNS | `172.19.0.2` | 核心据 `tun.start` 的 dns 做 `172.19.0.2:53` dns_hijack |
| IPv6 地址 | `fdfe:dcba:9876::1/126`，DNS `fdfe:dcba:9876::2` | 同安卓端；双栈默认路由防 v6 绕过隧道泄漏。配置里 ipv6 关时核心不回 AAAA，但系统侧 v6 路由仍需在 |
| 路由 | v4/v6 各一条默认路由；`excludedRoutes` 显式下发才排除 | 默认局域网流量也进隧道、由规则 DIRECT 放行；排除路由流量完全绕过隧道，与隧道段/fake-ip 段（含订阅自带 `fake-ip-range`）任意重叠的条目会被跳过并记诊断。`excludedDomains` 不走 NE（无域名路由排除），清洗（大小写/`*.`·`+.` 前缀/URL 取主机/IDN 转 punycode）后注入 `DOMAIN-SUFFIX,…,DIRECT` 规则置于 rules 最前，盖过订阅同域名规则；global/direct 模式规则不求值、排除不生效并进 warnings |
| DNS 设置 | 两台隧道 DNS + `matchDomains [""]`；`dnsMode` 默认 fake-ip | 全域名走隧道 DNS，核心 dns_hijack 接管不泄漏到物理 DNS。fake-ip/redir-host 时改写 dns 段：`respect-rules: true` 远程解析跟规则走代理、`direct-nameserver` 国内分流、上游补缺失/空列表、移除 `system://`/`dhcp://`/回环/隧道地址等隧道内不可用上游（移空回填默认）、fake-ip 时 `*.lan`/`*.local`/排除域名并入 `fake-ip-filter`（`fake-ip-filter-mode: whitelist/rule` 时不注入）；订阅已有 nameserver/nameserver-policy 保留，清洗只删 `dns.listen`。`dnsMode: off` = 不覆盖订阅 dns（不是关 DNS）；订阅 dns 缺失/关闭时解析可能全失败，进 warnings 明说。关 IPv6 时 `dns.ipv6: false` 拦 AAAA，v6 默认路由保留防绕过 |
| MTU | 默认 1400，可调 1280/1400/1500（NE 设置与 `tun.start` 同值） | 1500 在 PPPoE/蜂窝路径易分片或 PMTU 黑洞，1280 最稳但包数多约 9%；1400 留 100 字节封装余量为折中。经 `providerConfiguration.mtu` 启动带入，改后重启隧道 |
| 内存/worker | worker 自动按核数封顶 4（`workerThreads` 0=自动、1–4 显式）；44 MiB 上限 / 6 MiB 余量不变 | 扩展内存上限约 50MB，加线程不加内存上限，靠看门狗收缩；`concord_start` 进程内只生效一次，进程复用时 status 的 `workerThreads`（实际）与 `workerThreadsRequested`（请求）可不同 |
| 内存压力 | DispatchSource `.normal/.warning/.critical` → level 0/2/3 | 与 `concord_memory_pressure` 口径对齐；`sleep` 时另调 `core.releaseMemory` |
| 网络变化 | NWPathMonitor 签名变化 → `network.update {interfaceChanged:true}` | Wi-Fi/蜂窝切换时让核心关旧连接、重置解析器 |

## 主 App 消息协议（sendProviderMessage）

请求 JSON 字段平铺，响应字段平铺顶层 `{"ok":true,…}`，
错误 `{"ok":false,"error":"…"}`。命令名定死：

| cmd | 额外请求字段 | 响应（顶层平铺） | 核心 RPC |
|---|---|---|---|
| `status` | — | `{running, coreStarted, name, mtu, mode?, settings?, selectedProxies?, warnings?, startedAt?, uptimeSeconds?, engine?, traffic?, connections}` | 缓存 |
| `traffic` | `onlyProxy?` | 全量 `{up, down, totalUp, totalDown, onlyProxy:false, splitKnown, proxyUp?, proxyDown?, directUp?, directDown?}`（字节/秒、累计；有 onlyProxy 样本且不超全量才附分流总量）；`onlyProxy:true` 回代理分流同四字段，无样本回 `ok:false` 不拿未过滤总量冒充 | `traffic.watch` 双订阅缓存（全量 + `onlyProxy:true`，后者订不上不降级未过滤） |
| `logs` | `limit?`（默认 200，上限 500）、`level?` | `{logs:[String], entries:[{level,time,text,source}], startupLogs:[String], startupEntries:[{level,time,text,source:"startup",stage?}]}`（环形 500、单行截断 1024；level 按级过滤、未知级保留） | `log.watch` 结构化缓存 + 启动打点 |
| `providers`（别名 `providerList`/`provider.list`） | `limit?`（默认/上限 512） | `{providers:[…], total, truncated}` | `provider.list` |
| `provider`（别名 `provider.get`） | `name` | `{provider:{…}|null, found, …ProviderInfo 平铺}`；未找到 `found:false` 不报错 | `provider.get {name}` |
| `updateProvider`（别名 `provider.update`） | `name` | `{name, updated:true, …}` | `provider.update {name}`（RPC 超时 120s） |
| `sideLoadProvider`（别名 `provider.sideLoad`） | `name`, `data`（≤8MB） | `{name, sideLoaded:true, bytes}` | `provider.sideLoad {name,data}` |
| `providerHealthCheck`（别名 `provider.healthCheck`） | `name`, `url?`, `timeout?` | `{name, healthChecked:true, …}` | `provider.healthCheck {name,…}`（RPC 超时 120s） |
| `rules`（别名 `ruleList`/`rule.list`） | `limit?`（默认 2000，上限 10000）、`offset?` | `{rules:[…], total, shown, offset, limit, truncated}` | `rule.list` |
| `updateGeo`（别名 `geo.update`） | `kind`/`type`/`name`（MMDB/ASN/GEOSITE，geoip/geosite 等别名归一） | `{type, updated:true}` | `geo.update {type}`（RPC 超时 180s） |
| `clearDnsCache`（别名 `dns.clearCache`） | `flushFakeIp?` | `{cleared:true, flushedFakeIp}` | `dns.clearCache`（+可选 `dns.flushFakeIp`，第二步失败整单报错并说明缓存已清） |
| `flushFakeIp`（别名 `dns.flushFakeIp`） | — | `{flushed:true}` | `dns.flushFakeIp` |
| `proxyDefinition`（别名 `proxy.definition`） | `name` | `{name, found, proxy:{…}|null, definition:同}`；未找到 `found:false` | `proxy.definition {name}` |
| `proxies` | — | `proxy.groups` 原样 `{order, groups, nodes}` | `proxy.groups` |
| `select` | `group`, `name` | `{changed, seq, group, name}`；`name` 空串 = 清除选择 | `proxy.select {group, proxy}` |
| `mode` | `mode?`（rule\|global\|direct） | `{mode, seq?}`；无参查询核心真值 | `config.patch {mode}` / `config.general` |
| `connections` | `limit?`（默认 256，上限 512）、`offset?` | `{connections:[…], total, shown, offset, limit, truncated, responseTruncated, cacheDropped, uploadTotal?, downloadTotal?}`（缓存上限 512；无 offset 回最新 limit 条，带 offset 按插入序分页 `offset+=shown`；`truncated`=本页未回全或缓存淘汰过） | `connection.watch` 缓存（未订上时按需补订） |
| `closeConnection` | `id`（字符串/数字原样透传） | `{closed:1, id}` | `connection.close {ids:[id]}` |
| `closeAllConnections` | — | `{closedAll:true, closed:N}` | `connection.close {all:true}` |
| `delay` | `name?` 单节点或 `group?` 整组，`url?`，`timeout?`（毫秒，默认 5000，钳制 100–30000），`expected?` | 单节点 `{name, value, results:[…]}`；整组 `{group, results:[{name, value, error?, url?}]}`；value 毫秒，-1 超时，-2 失败 | `delay.test {proxy,url?,timeout?,expected?}` 逐节点并发上限 4（整组先 `proxy.groups` 展开成员，默认 url 用组 testUrl） |
| `settings` | 无参查询；或平铺/`settings:{…}` 给字段 | 查询 `{settings:{…}}`；应用 `{settings:{…}, seq?, confirmed}`（回读核心确认，读不到标 `confirmed:false`） | `config.patch` / `config.general` |

settings 可控字段：`ipv6`、`lan`/`allowLan`、`mode`、`logLevel`
（silent/error/warning/info/debug）、`mixedPort`、`geoAutoUpdate`、
`geoUpdateInterval`、`geoxUrl`；`sniff`/`sniffing` 只在启动时定版进喂核心
YAML 的 `sniffer.enable`（订阅段其余字段保留、无段注入规范段），热改明说
改后重启隧道，不猜核心字段；`testUrl` 先探 `config.general` 再映射，探不到如实报错；未知字段仅当 general
里有同名标量字段才透传；`externalController`/`secret`/`options`/内存上限
等宿主自有项拒绝。任一不可控项整单回 error、不部分应用假装成功。
布尔与数字严格区分（JSON 数字 1 不当 true）。

`providerConfiguration` 键：`configYAML`/`yaml`（String）、`name`（String）、
`mode`（String?）、`selectedProxies`（[String:String]?）、
`settings`（[String:Any]?，plist 类型；`logLevel` 默认 warning、
`sniffing` 默认 false）、性能/排除项（顶层优先，settings 同名兜底，
只在启动生效）：`mtu`（Int 1280/1400/1500，默认 1400）、
`workerThreads`（Int 0=自动封顶 4）、`excludedRoutes`（[String] CIDR）、
`excludedDomains`（[String] 域名，后缀匹配）、
`dnsMode`（String fake-ip/redir-host/off，默认 fake-ip）。
`status` 回读 `mtu/workerThreads/workerThreadsRequested/logLevel/
dnsMode/dnsEnhancedMode/excludedRouteCount/excludedDomainCount/streams`
（各流 events/unparsed/lastEventAt/lastKeys 诊断，含 trafficProxy）、
`proxyTraffic`（onlyProxy 样本，有才带）、`connectionsDropped`。
下载类转发命令（updateProvider/providerHealthCheck/updateGeo）RPC
超时 120–180s，主 App 通道若仍 15s 超时会在下载完成前先报超时
（扩展侧操作继续），主 App 须对这几条放宽超时。

## 已知风险 / 未验点

- **未编译验证**：本机无 Xcode/Swift 工具链，只做了 API 级人工核对。
  需在 CI（macOS runner）上与 `libconcord_ios.a` 一起编过才算数；
  Swift 5 模式编写，Swift 6 严格并发下 `PacketTunnelProvider` 的
  `@Sendable` 闭包捕获会有警告需处理。
- **`socket.fileDescriptor` KVC**：非公开 API，iOS 大版本升级可能失效；
  失效时 `startTunnel` 以 `tunnelFDUnavailable` 报错，不会假装连上。
- **providerConfiguration 体积**：YAML 全文存 VPN 偏好 plist，大订阅
  （数百 KB 以上）可能撞系统限制或拖慢保存；后续若超限需改通道
  （如主 App 起本地回环服务、扩展拉取），第一阶段先直传实测。
- **startTunnel 时限**：`config.apply` 若触发 provider/geo 首次下载，
  可能超过系统给扩展的启动时限被杀；已给 apply 90s RPC 超时并 fail-closed，
  但系统时限不由我们控制。缓解方向：主 App 预热缓存后再启隧道（无
  App Group 时缓存只能放扩展沙盒，靠上次运行留存）。
- **内存**：44 MiB 核心上限 + Swift/NE 开销，逼近扩展约 50MB 上限；
  大规则集/geo 库需真机实测裁剪，内存压力回调是否够及时未验。
- **MTU 1400** 未经真机测速，与 1280/1500 的吞吐差异待测；弱网大包卡死可切 1280 对比。
- **connection.watch 事件形状**：文档只给了 opened/closed/counters/ended
  与 resync 策略，未给字段级 schema；连接缓存按多种形状容错解析
  （快照数组/对象、type/kind/event、嵌套 connection），真机需核对实际形状，
  对不上的增量会表现为连接表不更新（快照仍准）。`config.general`、
  `proxy.groups` 的 groups/all 形状同理容错。
- **进程复用**：stop 后系统未杀扩展进程时再次 start，走的是同一核心
  进程的 re-init/re-apply 路径，未真机验证；旧订阅靠 closeSession 清理。
- **Tailscale/mesh**：核心 iOS 构建无此能力（动态加载外部库），配置含
  mesh 时核心会报错或降级，未验。
- 本地回环监听（mixed-port 等）随 `tun.start` 一并 reconcile 在扩展内
  监听，是否与预期一致（主 App 能否连）未验；不需要时可在配置里关。
