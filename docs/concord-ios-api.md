# Concord iOS 核心 C ABI 与控制面

依据：上游 `concord-net/concord` commit `7305c410cbba7d09e75aef7f9e74c8cf85f375c3`
（2026-12-25）的 `bins/ios`、`crates/ffi`、`crates/embed`、`crates/api`、
`crates/proto`、`crates/message`、`crates/ipc`、`crates/engine` 源码，以及上游
`.agents/embedding.md`（宿主集成说明）和 `schema/api.json`（方法/类型 JSON Schema，
实现 RPC 客户端时以它为准生成 DTO）。安卓端用法参考 `concord-net/FlClash`
`lib/core/api/`（注意：FlClash HEAD 已有 `profile.preview` 等钉版 concord 没有的
方法，两边版本要对齐后再抄）。

一句话总览：`libconcord_ios.a` 是给 Packet Tunnel 扩展的静态库，C ABI 只有
「起核心 + 喂内存压力 + 开会话 + 交 TUN fd + 在 Unix socket 上听会话」几件事；
配置、home、启停、状态、流量、代理组、测速全走会话里的 JSON-RPC
（协议版本 1）。核心一个进程只有一个，起了就活到进程死，没有 C 层 stop。

## 1. C ABI 全部函数与结构体

上游**没有头文件**（仓里唯一的 `.h` 是 tsnet 的 Go 头），Swift 侧用
module map / bridging header 自己声明下面这份即可。导出符号共 10 个函数
加 1 个 jemalloc 配置符号：

```c
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct ConcordIosOptions {
    uint32_t worker_threads;        // tokio worker 线程数，0 = 默认 2
    uint64_t memory_limit;          // 内存看门狗上限（字节），0 = 默认 44 MiB
    uint64_t memory_safety_margin;  // 看门狗提前触发的余量（字节），0 = 默认 6 MiB
} ConcordIosOptions;                // repr(C)，24 字节，无填充坑

// 起核心。0 = 核心在跑，-1 = 起不来。options 可为 NULL（= 全 0 = 全默认），
// 调用返回前读完，不保留指针。
int32_t concord_start(const ConcordIosOptions *options);

// 喂系统内存压力，取值就是 dispatch_source_memorypressure 的原值：
// 0/1 = none，2 = warning，>=3 = critical。核心没起时是空操作。
void concord_memory_pressure(int32_t level);

// 进程内会话：deliver 在核心线程上逐条回调，字节只在回调期间有效；
// 返回 false 表示宿主已消失，会话随之结束。release（可为 NULL）在核心
// 不再持有 context 时调用一次；若因核心没起而返回 0，release 立即被调用。
// 返回 session id（永不为 0），0 = 核心没起。
typedef bool (*ConcordDeliver)(void *context, const uint8_t *data, size_t len);
typedef void (*ConcordRelease)(void *context);
uint64_t concord_open_callback(ConcordDeliver deliver, void *context,
                               ConcordRelease release);

// 往会话送一条完整 JSON-RPC 消息（核心会拷贝）。返回 1 = 已收，0 = 会话不存在。
int32_t concord_send(uint64_t session, const uint8_t *data, size_t len);

// 关会话，取消它启动的一切。重复关无害。
void concord_close(uint64_t session);

// 把一个 fd 交给核心（所有权转移，核心负责关）。返回 handle，之后用
// tun.start 的 {"kind":"inherited","handle":…} 引用。返回 0 = 核心没起，
// 且 fd 已被关闭。fd < 0 直接返回 0。
uint64_t concord_adopt_fd(int32_t fd);

// 在 Unix socket 上听跨进程会话（主 App 连扩展用），见第 4 节。返回 0 成功，
// 负数见下表。path/token 是 NUL 结尾字符串，调用内拷贝。
int32_t concord_listen(const char *path, const char *token);

// 停听：断开已接受的会话、删 socket 文件，不等在跑的请求。不可逆，
// 停了就不能再听（一个核心只听一次）。没在听时调用无害。
void concord_listen_stop(void);

// 以下两个是给 Dart 宿主的，Swift 侧不用（但符号在库里，勿重名）：
// int32_t concord_init_dart_api(const void *data);
// uint64_t concord_open(int64_t dart_port);
```

`concord_listen` 返回码：`-1` 核心没起；`-2` path 空或 token 不是
32 位小写 hex；`-3` path 超出 Unix socket 地址长度（Apple 上 103 字节）；
`-4` 已经在听；`-5` path 处有非 socket 文件（不动它）；`-6` socket 创建
失败（原因进日志）；`-7` 听过又停了，不能再听。

结构体语义要点：

- `ConcordIosOptions` **只有这三个字段**，没有 home/config——那些全走 RPC
  （`core.init` / `config.apply`）。零值字段保留核心自己的默认值，
  所以传 NULL 或全零结构体就是官方默认配置。
- 默认值来自 `HostProfile::ios()`：worker 2 线程；看门狗 limit 44 MiB、
  margin 6 MiB（iOS 在 50 MiB 杀扩展）；另有不可经 ABI 改的 iOS 资源上限：
  TUN TCP 流 1024、UDP 流 4096、每连接收发缓冲 256 KiB / 512 KiB、
  DNS 缓存 1024 条、QUIC/H2 窗口 1 MiB / 4 MiB、MITM 一整套小上限
  （body 1 MiB、脚本并发 1、脚本堆 12 MiB、解密会话 48 等）。
- `memory_limit` / `memory_safety_margin` 只是看门狗的初始值，之后还能被
  `config.apply` / `config.patch` 的 `options.memoryLimit` 等覆盖
  （优先级：宿主 patch > 启动值 > profile YAML）。
- 所有 C 函数内部都有 panic 兜底（`catch_unwind`），不会把 Rust panic
  抛进 Swift；失败一律用返回值表达。

## 2. 启动流程：配置、home、geo、日志

`concord_start` 只建运行时和引擎，**不读任何配置**。之后必须经会话依次：

1. `core.hello`——每个会话的第一条消息必须是它，否则其它方法回
   `conflict` / `hello_required`。参数
   `{"protocol":{"min":1,"max":1},"client":{"name":"…","version":"…"}}`，
   返回协议版本、server/platform 信息（iOS 上 `platform.os="ios"`、
   `privileged=false`、`capabilities=["tun.inherited"]`）、
   `limits`（`maxMessage` 64 MiB、`maxBatchBytes` 51200）、全部方法名、
   `features`（`mitm`、`ech`、`systemStack`、`checksProfileSha256`）、
   当前 `engine` 状态。客户端应按 `capabilities`/`features` 判断能力，
   不要按 OS 名。
2. `core.init`——参数 `{"home":"<绝对路径>"}`（`sdkInt` 是安卓的，iOS 不传）。
   home 目录**必须预先存在且归扩展进程 uid 所有**，核心会校验属主，
   不存在或属主不对直接报错；宿主先在 App Group 容器里建好再传。
   可重复调用切 home（同目录重复 init 无害）。
3. `config.apply`——传 Clash YAML 的方式是**文件路径，不是字符串**：
   `{"source":{"whole":{"path":"<profile 文件>","sha256":"<可选小写 hex>",
   "selection":{组名:节点名},"options":{…},"host":{…}}}}`。
   - ⚠️ `path` 相对路径是相对**进程 CWD** 解析，不是相对 home（除非核心
     以提权模式跑）。扩展 CWD 不可控，**必须传绝对路径**（App Group 里
     主 App 写好的 profile 文件）。给了 `sha256` 时文件被换过会回
     `conflict`/`profile_changed` 且不改现行配置。
   - `selection` 是各代理组的当前选择，`options` 是测速 URL、超时、
     跳过证书校验、MITM 捕获/可信 CA、内存看门狗覆盖等宿主选项，
     `host` 是 external-controller 地址/secret/CORS/hostCredential
     （profile 里的 `external-controller`、`secret` 等宿主自有键在
     宿主驱动模式下被忽略，以这里为准）。
   - 另两种 source：`{"fallback":{"reason":"…",…}}` 用内置空配置
     （宿主拿不出 profile 时）；`{"replay":{"platform":{…},"legacy":{…}}}`
     重放上次 apply 保存的状态——扩展被系统单独拉起（主 App 没活着）时
     用这个。每次成功 apply（或被拒后落 fallback）核心会把 profile 原文、
     selection、options、后续 patch 和选节点都存进
     `<home>/accepted.json` + `<home>/accepted/`，replay 就读它。
     ⚠️ 保存的 body 含代理密码、authentication、provider 凭据等明文，
     home 必须放在只有主 App 和扩展能读的 App Group 容器里；
     `secret`/`hostCredential` 不落盘，replay 时经 `platform` 重新给。
   - 返回 `{"warnings":[…],"digest":"<所存 profile 的 SHA-256>"}`。
     配置有硬伤时回 `rejected` 错误（带 `issues` 列表，`fellBack:true`
     表示已落内置空配置）；扩展不可执行的设置（iOS 上 `routing-mark`、
     redir/tproxy 端口等）会被清空并以 warning 报告，其余照常生效，
     用 `core.lastWarnings` 可随时重读。
4. `engine.start`——开监听器（mixed/http/socks/DNS listen 等，
   参数只有安卓用的 `systemProxy`，iOS 传 `{}`）。
   ⚠️ 监听器或 TUN 没起来**不报错**，原因在 `engine.state` 的
   `faults` 里，start 后要读一次状态确认。`engine.stop` 关监听器
   （不清 TUN，见第 3 节）。
5. `tun.start` 交 TUN fd（第 3 节）。注意 inherited 模式下
   `tun.start` 若发现引擎没在跑会顺带把监听器也开起来，
   `tun.stop` 则顺带停监听器——所以 iOS 上实际可以只调
   init → apply → tun.start，engine.start/stop 主要用于无 TUN 时
   （如主 App 里跑一个只做校验/测速的核心）。

geo 数据放 home 根目录，文件名认这几个：MMDB 是 `geoip.metadb`
（也认 `Country.mmdb`、`geoip.db`、`GEOIP.metadb`），ASN 是 `ASN.mmdb`，
GeoSite 是 `GeoSite.dat`（或 `GEOSITE.dat`）。缺文件且规则需要时核心会
按 `geox-url`（默认 MetaCubeX 的 metadb/geosite 地址）自动下载，
进度经 `events.watch` 的 `resourceUpdate` 事件报（名字 `MMDB`/`ASN`/
`GEOSITE`）；也可 `geo.update` 手动触发（参数 `{"type":"MMDB"}` 等），
`config.patch` 可改 `geoAutoUpdate`/`geoUpdateInterval`/`geoxUrl`。
扩展里首次下载要走隧道本身的网络，首启最好由主 App 预置 geo 文件到
App Group，或接受第一次 apply 后规则等 geo 下完才全。

日志有两条路：

- 结构化日志走会话订阅 `log.watch`（第 4 节流式方法），条目
  `{"level":"info","time":<Unix 毫秒>,"text":"…"}`，可按级别过滤；
  release 构建里 trace 级别被编译掉，最低到 debug。
- 到不了会话的日志（核心启动期、会话生死、panic、listen 失败等）
  直接写 `syslog`，即统一日志，格式 `concord: <消息>`，
  info 用 `LOG_NOTICE`、error 用 `LOG_ERR`。**没有日志回调**，
  Swift 侧想看就读统一日志（Console / `log stream` 按进程过滤）。
- 核心启动时还会：忽略 SIGPIPE、抬高 fd 上限、装 panic hook
  （panic 信息进 syslog）。这些都是进程级副作用，扩展里无害但要知道。

## 3. TUN fd 交接

流程：宿主先用 `NEPacketTunnelNetworkSettings` 把隧道建起来
（地址、路由、DNS、MTU 都是宿主在 NE 设置里定的，核心不碰系统网络设置），
拿到 utun 的 fd，`dup` 一份，`concord_adopt_fd(dup_fd)` 换 handle，
再发 RPC：

```json
{"method":"tun.start","params":{
  "source":{"kind":"inherited","handle":123},
  "mtu":1400,
  "address":["172.19.0.1/30","fdfe:dcba:9876::1/126"],
  "dns":["172.19.0.2"],
  "congestionController":"bbr"
}}
```

语义与坑：

- **所有权**：`concord_adopt_fd` 之后 fd 归核心，任何路径下都由核心关
  （包括核心没起返回 0、tun.start 失败、tun.stop）。宿主绝不能再关
  或再用它。utun 原始 fd 归系统/`packetFlow`，所以**必须先 `dup`
  再交**，核心关掉 dup 不影响系统那份；停隧道重启时重新 dup、
  重新 adopt，handle 是一次性的。
- fd 必须是真 utun socket fd。核心经 tun-rs 读写，iOS 上 tun-rs 按
  utun 格式处理：读时剥掉 4 字节地址族头、写时按 IP 版本补
  `AF_INET`/`AF_INET6` 头。所以不能交 socketpair 之类自己喂包的 fd
  （除非对端也按 utun 帧格式说话）。核心**不提供**找 utun fd 的
  函数（tun-rs 的 `utun_fd` feature 没开），Swift 侧自己从
  `packetFlow` 拿（KVO `socket.fileDescriptor` 那套办法）。
- `mtu`：不传或传 0 时核心默认 **9000**，和 NE 设置里实际 MTU
  对不上会出问题，**必须显式传**与 `networkSettings.mtu` 一致的值。
- `address`：CIDR 字符串数组，v4/v6 混排自动分。**没有默认值**，
  不传就是协议栈没有接口地址；必须原样镜像 NE 设置里给隧道的地址
  （含 v6 地址才有 v6 栈）。格式非法直接报错且 fd 被关。
- `dns`：IP 字符串数组，语义是 **dns-hijack 列表**——发往这些地址
  53 端口的 UDP/TCP 被核心截走自己答（fake-ip 等）。应填 NE 设置里
  `dnsSettings.servers` 的同一批地址（如 `172.19.0.2` 这种隧道内
  假 DNS）。不传则不劫持，系统 DNS 查询会按普通流量走规则。
- `congestionController`：协议栈 TCP 拥塞算法名（如 `bbr`、`cubic`），
  不认识的名字回落 CUBIC 并打 warning。不传用默认。
- IPv6：协议栈完整支持 v6（默认 profile `ipv6:true`，可
  `config.patch` 关）；隧道有没有 v6 由宿主 NE 设置和 `address`
  里有没有 v6 地址决定，核心不自己加。`tun.start` 不要求先
  `config.apply`（只要求 init 过），但没配置就起 TUN 没有意义，
  正常顺序仍是 apply 在前。⚠️ 若 init 都没做就发 tun.start，
  handle 对应的 fd 会先被取走再报错，fd 照样被关，handle 作废。
- 重复 `tun.start`（新 handle）会先关旧设备再换新设备，失败也
  不恢复旧的。`tun.stop` 关设备、清掉所有已 adopt 未用的 fd，
  并顺带停监听器（见第 2 节）。
- 核心自己的出站 socket 在 NE 扩展里天然不进隧道，所以没有
  Android 那种 `protect` 回调；`interface-name` 在 iOS 上是生效的
  （`IP_BOUND_IF` 绑接口）。进程归属查询（find-process）iOS 上
  恒返回空，相关规则别指望。

## 4. 控制面：JSON-RPC 帧与方法

### 传输层三种

1. **进程内**（扩展自己驱动核心）：`concord_open_callback` 开会话，
   `concord_send` 发一条完整 JSON，回复和事件经 deliver 回调逐条回来。
   无长度前缀，一次调用 = 一条消息。
2. **跨进程**（主 App ↔ 扩展）：扩展里 `concord_listen(path, token)`
   在 App Group 容器里的 Unix socket 上听，主 App 连上去。
   - token 是宿主生成的 **32 位小写 hex**（128 位），每次起隧道
     换新的，存在只有主 App 和扩展能读的地方；系统可能在主 App
     没活着时拉起扩展，所以 token 由扩展侧生成落盘、主 App 来读。
   - 握手（5 秒超时）：主 App 先发一帧 16 字节随机 nonce；核心回
     一帧 16 字节自己的 nonce + 32 字节证明；主 App 验过后发
     32 字节自己的证明。证明是
     `HMAC-SHA256(key=token 的 ASCII 字节, "concord-ipc/1" || role || initiator_nonce || responder_nonce)`，
     role 字节：发起方（主 App）=1，应答方（核心）=2。
     token 本身永不上线。
   - 握手后每条消息一帧：**u32 小端长度 + JSON 字节**。
     主 App→核心单帧上限 64 MiB，核心→主 App 上限 1 GiB。
   - socket 文件权限 0600，已存在的旧 socket 文件会被替换；
     一个核心只听一次，`concord_listen_stop` 后不能再听——
     停隧道即扩展进程结束，下次是新进程新核心。
   - 会话断开不影响核心运行；可同时多会话（主 App 重连不用等
     旧连接死）。
3. Dart port 会话（`concord_open`）：安卓/桌面 Flutter 用，iOS 不用。

### 消息格式

标准 JSON-RPC 2.0 外形，字段 camelCase，时间 Unix 毫秒：

```json
{"jsonrpc":"2.0","id":1,"method":"core.hello","params":{…}}
{"jsonrpc":"2.0","id":1,"result":{…}}
{"jsonrpc":"2.0","id":1,"error":{"code":-32012,"message":"…","data":{"kind":"conflict","state":"created"}}}
```

- `id` 数字或字符串均可，原样回；同一会话内 id 在飞时不可复用
  （复用会被以 null id 拒绝）。无 id 的消息是通知，除下面两个
  `$/` 通知外一律忽略。
- 错误按 `error.data.kind` 分支，`message` 只给人看。kind 与 code：
  `invalid_params` -32602（带 `path`）、`unsupported` -32601
  （带 `method` 或 `capability`）、`not_found` -32010（`entity`,`name`）、
  `rejected` -32011（`issues`,`fellBack`,`reason`）、`conflict` -32012
  （`state`，如 `created`=没 init、`initialized`=没 apply、
  `hello_required`、`profile_changed`、`accepted_absent`）、
  `cancelled` -32014、`timeout` -32015、`unavailable` -32016
  （`target`）、`payload_too_large` -32017（`limit`，id 为 null，
  会话继续）、`internal` -32603；解析失败 -32700、格式非法 -32600。
- 会话上限：同时在飞请求 200 个，在飞参数总字节不超过 64 MiB，
  超了立刻回 `unavailable`/`session` 且不执行。
- 取消：发通知 `{"method":"$/cancel","params":{"id":<请求 id>}}`，
  请求以 `cancelled` 错误收尾；流式订阅也靠它结束。
- 执行模型：改配置/启停类方法（`core.init`、`config.apply`、
  `config.patch`、`engine.start/stop`、`tun.start/stop`、
  `network.update`、dns 清理、mesh 写操作）是 **serial**——同一
  连接上排队不重叠；查询类并发；`*.watch` 订阅 inline 开。
  跨会话之间不保证顺序，主 App 和扩展内部会话同时改配置要自己协调，
  实际应只让一个会话当驱动者。

### 流式订阅（watch）

`*.watch` 方法的回复是 `{"sub":<订阅号>,"snapshot":<快照，可选>}`，
之后事件以通知形式推：

```json
{"jsonrpc":"2.0","method":"$/event","params":{"sub":3,"seq":7,"data":[<事件>,…],"dropped":2}}
```

- 流量控制靠 credit：订阅参数可带 `credit`（默认 4 批）、
  `maxBatchMs`（默认 16，攒批窗口）、`maxBatchBytes`（默认 51200）。
  批数用完核心就停发，宿主消费一批后发通知
  `{"method":"$/credit","params":{"sub":3,"n":1}}` 还 credit；
  `n:0` 表示「把手里攒的立刻发出来」。想要少唤醒就开大
  `maxBatchMs` + 小 credit。
- `seq` 是批序号；`dropped` 出现表示中间丢了多少条（策略
  `drop_oldest` 的流）。策略 `resync` 的流溢出时发
  `{"sub":3,"seq":8,"resync":true}` 并结束订阅，宿主重新订阅拿
  新快照。策略 `latest` 只保留最新值（流量、状态类）。
- 结束订阅：`$/cancel` 取消当初的 watch 请求 id，或关会话。

### 方法清单（钉版共 76 个，另有 `debug.crash` 仅 debug 构建；按用途分组）

生命周期与配置：

| 方法 | 说明 |
|---|---|
| `core.hello` | 会话握手，必须第一条 |
| `core.init` | `{home}` 初始化/切 home |
| `core.capabilities` | 代理类型/传输/规则类型等能力表 |
| `core.stats` | 内存统计；无参只回 `rss`，`{view:"summary"\|"detail"}` 给分项估算 |
| `core.releaseMemory` | 立刻释放共享缓冲池和空闲页 |
| `core.setPressure` | `{level}` 等价 `concord_memory_pressure` |
| `core.lastWarnings` | 当前配置的全部 warning |
| `config.apply` | 应用 profile（whole/fallback/replay，见第 2 节） |
| `config.patch` | 改通用设置（mode、logLevel、ipv6、mixedPort、allowLan、externalController/secret、geo、options…），返回 `{seq}` |
| `config.general` | 读当前通用设置 + selections + seq（状态同步用） |
| `config.validate` | `{profile:{path}}` 校验 profile 文件，回 issues |
| `config.decrypt` | 解密加密 profile |
| `profile.inspect` | 解析 profile 概览（节点/组/规则计数、digest） |
| `engine.state` | 流：状态快照+变化（`created/initialized/configured/running/failed` + `faults`） |
| `engine.start` / `engine.stop` | 开/关监听器 |
| `tun.start` / `tun.stop` | 开/关 TUN（inherited fd，见第 3 节） |
| `network.update` | `{dnsServers:[…], interfaceChanged:bool}` 网络变化时通知核心（见下） |
| `network.reset` | 重置解析器连接 |

代理组与测速：

| 方法 | 说明 |
|---|---|
| `proxy.groups` | 组列表（`order` GLOBAL 在前、`groups` 含 `now`/`all`/`testUrl`、`nodes`） |
| `proxy.watch` | 流：组/节点增量（latest 策略） |
| `proxy.select` | `{group, proxy}` 选节点，空 proxy 清除选择；回 `{changed, seq}` |
| `proxy.states` | 节点存活/延迟历史（可按 `names` 过滤） |
| `proxy.definition` | 某节点的完整定义 JSON |
| `delay.test` | `{proxy, url?, timeout?, expected?}` 单测；回 `value` 毫秒，-1 超时，-2 失败 |
| `delay.run` | 流：批量测速，逐条 `{type:"result",name,url,value}`，最后 `{type:"done"}` |

流量、连接、日志：

| 方法 | 说明 |
|---|---|
| `traffic.watch` | 流：`{up,down,totalUp,totalDown}` 字节/秒与累计（latest） |
| `traffic.reset` | 累计清零 |
| `usage.take` / `usage.ack` / `usage.stop` | 按应用/域名/节点的 15 分钟用量槽（take/ack 两阶段，内存里，停核心前先收） |
| `connection.watch` | 流：连接快照 + 增量（opened/closed/counters/ended，resync 策略） |
| `connection.close` | `{ids:[…]}` 或 `{all:true}` 断连接 |
| `log.watch` | 流：日志条目（drop_oldest） |
| `dns.watch` | 流：DNS 查询记录 |
| `dns.query` | 主动查一条 DNS |
| `dns.clearCache` / `dns.flushFakeIp` | 清 DNS 缓存 / fake-ip 映射 |
| `route.watch` | 流：路由版本戳 |
| `events.watch` | 流：资源更新（provider/geo 拉取进度）、延迟结果、脚本通知、状态变更（`state:true` 时，dashboard 同步用） |

资源与规则：`provider.list/get/update/sideLoad/healthCheck`、
`rule.list`、`ruleSet.dump/compile/inspect`、`geo.update`、
`validate.proxies`、`validate.filters`、`convert.subscription`
（订阅转节点）、`convert.encodeLinks`/`decodeLinks`（分享链接编解码）、
`probe.outboundIp`、`probe.services`（出口 IP / 服务解锁探测）。

MITM（iOS 构建带 script feature，`features.mitm=true`）：
`mitm.certificate`、`mitm.generateCertificate`、`mitm.validate`、
`mitm.readModule`、`mitm.moduleStatus`、`mitm.fetchModule`、
`mitm.issueCertificate`、`mitm.runScript`、`mitm.exchanges`、
`mitm.query`、`mitm.exchange`、`mitm.body`。注意扩展内存上限下
MITM 限额被压得很小（第 1 节），且 CA 文件在 home 里；
若主 App 也跑一个核心共用同一 home，只有**一个**核心能生成 CA，
且只有扩展的核心能 apply 配置（上游 embedding 文档有三条细则）。

mesh（Tailscale）：`mesh.status/watch/setExitNode/logout/login/ping`
方法都在，但 tsnet 是运行时动态加载的外部 Go 库，iOS 扩展里载不了，
实际不可用，UI 上应隐藏。宿主驱动模式下 `mesh.setExitNode` 还会
直接回 `unsupported`/`exit_node_live`。

`network.update` 是 iOS 必接的一条：隧道起来后系统解析器就是隧道
自己，核心不知道底层网络的 DNS。宿主监听路径变化（`NWPathMonitor`
或 NE 的网络变化回调），把当前物理网络的 DNS 服务器以
`dnsServers`（IP:端口或 IP 字符串数组）发给核心，接口切换时
`interfaceChanged:true`（核心会断掉旧网络上的连接）；只变 DNS
不换接口则 `false`。

## 5. 停止、重启、内存压力

- **没有核心级 stop**。C ABI 和 RPC 都没有 shutdown；核心随扩展
  进程生死。停隧道 = `tun.stop`（+ 需要时 `concord_listen_stop`）
  后由系统回收扩展进程；再起隧道是新进程、新核心、重新
  `concord_start`。这也意味着扩展进程被系统保活复用时核心还在，
  状态（已 apply 的配置、连接表）都还在，宿主逻辑要按
  `engine.state` 的实际状态走，不要假设冷启动。
- `concord_start` 重复调用安全：只有第一次真正建核心，后续调用
  忽略 options、只报告核心是否在跑。⚠️ 第一次若失败（返回 -1），
  **不会重试**，之后每次都返回 -1——这个进程就废了，只能等系统
  重启扩展。失败原因看统一日志。
- 引擎层启停可反复：`engine.start/stop`、`tun.start/stop`、
  `config.apply` 换配置都可重复；`config.apply` 在运行中换
  profile 是正常路径（连接按新配置走，旧连接不强制断，
  需要断就 `connection.close {all:true}`）。
- 内存压力：宿主建 `dispatch_source_memorypressure`
  （`DISPATCH_SOURCE_TYPE_MEMORYPRESSURE`，监听
  `DISPATCH_MEMORYPRESSURE_WARN | CRITICAL`），事件值原样传
  `concord_memory_pressure(level)`。语义：level>=2 立刻释放共享
  缓冲池 + 归还空闲页 + 唤醒看门狗复查；压力等级被**保持 60 秒**，
  期间更低的信号被忽略（dispatch 本身也只在变化时发事件，
  所以不用宿主自己发「恢复」信号，核心到时自动降）。
  核心没起时调用无害，起核心前不用补发。
- 看门狗（与压力信号独立）：核心自己采样进程内存，逼近
  `memory_limit - memory_safety_margin`（默认 38 MiB）先发布
  warning 压力（缓冲池收缩、MITM 降级），再逼近 limit 则
  **强制断开全部连接**、重置出站会话和 DNS 缓存来保命
  （`options.memoryReportOnly:true` 可改成只报告不断连接，
  调试用）。`core.stats` 可看 rss 和分项估算，`core.releaseMemory`
  可手动触发一次释放（宿主收到 memory warning 时也可调）。
- 扩展被系统因内存杀掉没有回调可接，保命全靠看门狗余量和
  iOS profile 的资源上限；`memory_limit` 不要往 50 MiB 上贴，
  默认 44 MiB 是上游按 50 MiB 杀线留的余量。

## 6. 链接要求

- 产物：`cargo build --release --target aarch64-apple-ios -p concord-ios`
  出 `libconcord_ios.a`（staticlib，含 QuickJS/MITM、aws-lc、
  BoringSSL 等 C 依赖的静态对象）。模拟器目标
  （`aarch64-apple-ios-sim`）也能编，但分配器不同（见下）。
- 上游**未声明最低 iOS 版本**，由构建时 `IPHONEOS_DEPLOYMENT_TARGET`
  决定（我们第零阶段 workflow 设的 15.0）。扩展 target 的
  deployment target 必须 ≥ .a 里记录的 minos，否则链接警告或拒绝；
  改最低版本要重编 .a，不能只改 Xcode 工程。
- 链接时宿主需补的系统库（cargo 的 link 指令进不了 .a）：
  - `Security.framework` + `CoreFoundation.framework`——
    rustls-native-certs 读系统根证书（security-framework）。
  - `libc++`——BoringSSL / QuickJS 的 C++ 部分。
  - `libSystem` 默认就有（libc、libm、pthread、resolv 都在里面，
    syslog、malloc_zone_pressure_relief 也在）。
  - 核心在 iOS 上**不引用** `SystemConfiguration` 和 `Network`
    框架（SystemConfiguration 代码是 macOS 专属的 cfg）；
    扩展本身链 `NetworkExtension` 是 NE 的事，与核心无关。
  - 最终以链接器未定义符号为准：拿到 .a 后 `nm -gu` 扫一遍
    未定义符号，对照上面清单补齐，别凭经验猜。
- jemalloc：真机 build 用 tikv-jemallocator 作 **Rust 全局分配器**，
  配置 `narenas:2,dirty_decay_ms:0,muzzy_decay_ms:0`（经导出符号
  `_rjem_malloc_conf` 注入），空闲页立刻还系统，避免被 iOS 压缩
  内存后重复计费。注意它带 `_rjem_` 前缀，**不替换系统 malloc**：
  Swift/ObjC 和 C 依赖（BoringSSL、QuickJS）的分配仍走系统
  allocator，两边互不干扰，也不要再链第二份 jemalloc。
  模拟器 build 因 jemalloc 的 configure 不认识该 target 而用
  系统分配器——模拟器测内存行为不代表真机。
- 构建环境变量：仓内 `.cargo/config.toml` 默认设
  `AWS_LC_SYS_NO_JITTER_ENTROPY=1`（关 aws-lc 的 jitter 熵收集，
  省约 37 ms 首连延迟，熵仍由 OS 提供）；自己搭构建脚本时保留。
  Release 构建要给 C 依赖加 `-DNDEBUG`（`CFLAGS_<target>` /
  `CXXFLAGS_<target>`），否则 BoringSSL/aws-lc/QuickJS 的 assert
  活着，坏证书或第三方脚本能直接 abort 整个扩展。
- 工具链：`rust-toolchain.toml` 钉 Rust 1.100.0；上游 CI 的
  target 列表里**没有 iOS**，iOS 构建是上游提供代码但 CI 不覆盖
  的路径，升级 concord 时 iOS 编译要自己回归（第零阶段已实测
  钉版 commit 一次编过）。

## 7. 最小调用序列伪代码

扩展侧（PacketTunnelProvider）：

```swift
// startTunnel(options:completionHandler:)
let home = appGroupContainer.appendingPathComponent("concord-home")
try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

guard concord_start(nil) == 0 else { /* 统一日志看原因；本进程无救 */ }
installMemoryPressureSource { level in concord_memory_pressure(level) }

// 进程内会话驱动核心（也可只用跨进程会话，但扩展自启时必须能自理）
let session = concord_open_callback(deliver, context, release)   // 收 JSON-RPC 回复/事件
rpc(session, "core.hello", ["protocol": ["min": 1, "max": 1],
                            "client": ["name": "flclash-ios", "version": "…"]])
rpc(session, "core.init", ["home": home.path])

// 有主 App 写好的 profile 就 whole，没有就 replay 上次保存的
if profileFileExists {
    rpc(session, "config.apply", ["source": ["whole": [
        "path": profileURL.path,               // 绝对路径！
        "sha256": sha256Hex(profileData),
        "selection": savedSelections,
        "options": ["testUrl": "…"],
    ]]])
} else {
    rpc(session, "config.apply", ["source": ["replay": ["platform": [:]]]])
}

// 建隧道（地址/DNS/MTU 与下面 tun.start 的参数必须一致）
let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
settings.ipv4Settings = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
settings.ipv4Settings?.includedRoutes = [NEIPv4Route.default()]
settings.ipv6Settings = NEIPv6Settings(addresses: ["fdfe:dcba:9876::1"], networkPrefixLengths: [126])
settings.ipv6Settings?.includedRoutes = [NEIPv6Route.default()]
settings.dnsSettings = NEDNSSettings(servers: ["172.19.0.2"])
settings.mtu = 1400
try await setTunnelNetworkSettings(settings)

// 交 fd：dup 一份再 adopt，原 fd 归系统
let utunFd = packetFlow.value(forKeyPath: "socket.fileDescriptor") as! Int32
let handle = concord_adopt_fd(dup(utunFd))
precondition(handle != 0)
rpc(session, "tun.start", [
    "source": ["kind": "inherited", "handle": handle],
    "mtu": 1400,
    "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
    "dns": ["172.19.0.2"],
])
// 读 engine.state 确认 faults 为空，再 completionHandler(nil)

// 给主 App 开跨进程会话：token 每次起隧道新生成，存 App Group
let token = randomHex32()
writeTokenToAppGroup(token)
concord_listen(appGroupContainer.appendingPathComponent("core.sock").path, token)

// 路径变化时：rpc(session, "network.update",
//   ["dnsServers": currentPhysicalDNSServers, "interfaceChanged": changed])

// stopTunnel:
rpc(session, "tun.stop", [:])
concord_listen_stop()
concord_close(session)
completionHandler()   // 之后等系统回收进程；核心不单独停
```

主 App 侧（连扩展核心）：

```swift
let sock = connectUnixSocket(appGroupContainer + "/core.sock")
let token = readTokenFromAppGroup()
try handshake(sock, token)          // nonce + HMAC-SHA256 证明，见第 4 节
sendFrame(sock, ["jsonrpc": "2.0", "id": 1, "method": "core.hello", "params": […]])
// 之后：proxy.groups / proxy.select / delay.run / traffic.watch /
// connection.watch / log.watch …，watch 记得还 $/credit、结束发 $/cancel
```

要点回顾：扩展必须能脱离主 App 自启（replay + 自生成 token）；
主 App 只是另一个 RPC 客户端，改配置/选节点都经会话发，
不要和扩展内部会话同时当驱动者。
