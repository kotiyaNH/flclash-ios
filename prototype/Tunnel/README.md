# FlClash iOS Packet Tunnel 扩展（原型第一阶段）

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
  事件溢出时核心发 `{"sub":N,"resync":true}`，本原型只记日志、不自动重订。
- 字段名 wire 上一律 camelCase（如 Traffic 的 `totalUp/totalDown`）。

## 启动调用序列

1. 读 `providerConfiguration` 的 `yaml` / `name`（`startTunnel` options 同键兜底）。
2. 写扩展沙盒 `Application Support/concord-home/profile.yaml`
   （geo/规则集/provider 缓存也落此 home）。
3. `concord_start`（options 全 0 = 核心 iOS profile：2 worker、内存上限
   44 MiB、安全余量 6 MiB）→ `concord_open_callback` → `core.hello`
   （协议版本 1）。
4. `core.init {"home": …}` → `config.apply {"source":{"whole":{"path": …}}}`。
5. 订阅 `log.watch` / `traffic.watch`（1s）/ `engine.state`，喂消息协议缓存；
   订阅失败不拦启动。
6. `setTunnelNetworkSettings` 下发双栈默认路由 + DNS + MTU。
7. 取 utun fd 并 `dup` → `concord_adopt_fd` 得 handle →
   `tun.start {"source":{"kind":"inherited","handle":H},"mtu":1280,
   "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],
   "dns":["172.19.0.2","fdfe:dcba:9876::2"]}`。
   `tun.start` 成功即引擎 running（核心内部连带 reconcile listeners），
   不需要再调 `engine.start`。
8. 启动内存压力与物理网络变化监听。

停止：`tun.stop` → `engine.stop`（各 2s 超时，尽力而为）→ `concord_close`。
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
| 路由 | v4/v6 各一条默认路由，无 excludedRoutes | 局域网流量也进隧道、由规则 DIRECT 放行；避免私网排除段与隧道 /30、fake-ip 段（`198.18.0.1/16`）的优先级纠缠。代价：局域网发现类流量（mDNS 等组播）进不了隧道，本就不经 TUN |
| DNS 设置 | 两台隧道 DNS + `matchDomains [""]` | 全域名走隧道 DNS，核心 hijack 后按配置解析 |
| MTU | 1280（NE 设置与 `tun.start` 同值） | 核心默认 9000 是桌面/安卓 TUN 口径；iOS utun + 蜂窝路径取 IPv6 最小 MTU 保证不分片，代价小包开销略增。常量在 `TunnelNet.mtu`，真机测速后可调 |
| 内存 | options 全 0（44 MiB 上限 / 6 MiB 余量） | 扩展内存上限约 50MB，核心 iOS profile 已按此调好；jemalloc 立即还页 |
| 内存压力 | DispatchSource `.normal/.warning/.critical` → level 0/2/3 | 与 `concord_memory_pressure` 口径对齐；`sleep` 时另调 `core.releaseMemory` |
| 网络变化 | NWPathMonitor 签名变化 → `network.update {interfaceChanged:true}` | Wi-Fi/蜂窝切换时让核心关旧连接、重置解析器 |

## 主 App 消息协议（sendProviderMessage）

请求 JSON：`{"cmd":"status"|"traffic"|"logs"|"proxies"|"select", …}`
响应 JSON：`{"ok":true,"result":…}` 或 `{"ok":false,"error":"…"}`。

| cmd | 额外请求字段 | result |
|---|---|---|
| `status` | — | `{running, coreStarted, name, mtu, startedAt?, uptimeSeconds?, engine?, traffic?}`，engine 为核心 EngineStatus 原样 |
| `traffic` | — | 核心 Traffic 原样 `{up, down, totalUp, totalDown}`（字节/秒、累计字节）；尚无样本时全 0 |
| `logs` | `limit?`（默认 200） | 最近日志行数组（核心 log.watch + 宿主事件，环形保留 500 行，带 ISO8601 时间戳） |
| `proxies` | — | 核心 `proxy.groups` 原样 `{order, groups, nodes}` |
| `select` | `group`, `name` | 核心 `proxy.select` 原样 `{changed, seq}`；`name` 为空串 = 清除选择（核心口径） |

`providerConfiguration` 键：`yaml`（String，完整配置）、`name`（String，配置名）。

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
  可能超过系统给扩展的启动时限被杀；已给 apply 120s RPC 超时，
  但系统时限不由我们控制。缓解方向：主 App 预热缓存后再启隧道（无
  App Group 时缓存只能放扩展沙盒，靠上次运行留存）。
- **内存**：44 MiB 核心上限 + Swift/NE 开销，逼近扩展约 50MB 上限；
  大规则集/geo 库需真机实测裁剪，内存压力回调是否够及时未验。
- **MTU 1280** 未经真机测速，与 1500/9000 的吞吐差异待测。
- **resync 不自动重订**：log/traffic 流溢出后缓存会停更（traffic 是
  Latest 策略不易溢出，log 是 DropOldest 带 dropped 计数）；原型可接受，
  正式版应重订。
- **进程复用**：stop 后系统未杀扩展进程时再次 start，走的是同一核心
  进程的 re-init/re-apply 路径，未真机验证；旧订阅靠 closeSession 清理。
- **Tailscale/mesh**：核心 iOS 构建无此能力（动态加载外部库），配置含
  mesh 时核心会报错或降级，未验。
- 本地回环监听（mixed-port 等）随 `tun.start` 一并 reconcile 在扩展内
  监听，是否与预期一致（主 App 能否连）未验；不需要时可在配置里关。
