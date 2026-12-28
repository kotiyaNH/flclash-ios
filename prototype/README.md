# FlClash iOS 原型（第一阶段）

SwiftUI 主 App + Packet Tunnel 扩展，扩展内链接 Concord 核心
（上游 `bins/ios`，`concord-ios` staticlib）真跑流量。
这是原型验证包，不是正式版：界面与功能完整度以第一阶段范围为准。

## 规格

- 主 App：`com.lalve.livecontainer`，源码 `App/`（SwiftUI），
  entitlements `App/FlClash.entitlements`
- 扩展：`com.lalve.livecontainer.tunnel`，源码 `Tunnel/`，
  entitlements `Tunnel/FlClashPrototypeTunnel.entitlements`，
  主类 `PacketTunnelProvider`，embed 在主 App `PlugIns/` 下
- 版本 0.1.0 (1)，最低 iOS 17.0，只出真机 arm64（无模拟器切片）
- 工程由 XcodeGen 生成：`project.yml` 是唯一工程定义，
  `FlClashPrototype.xcodeproj` 是生成物，不要手改、不要入仓
- **不依赖 App Group**（第零阶段真机实测 Group 容器不可访问）：
  配置经 `providerConfiguration` 下发，运行时通信经
  `sendProviderMessage` / `handleAppMessage`；
  entitlements 只声明 `packet-tunnel-provider` + `allow-vpn`
  （主 App 的 `increased-memory-limit` 以其 entitlements 文件为准）

## ⚠️ 签名安装警告（先读完再装）

**本包主 App 与 LiveContainer 同 Bundle ID（`com.lalve.livecontainer`），
签名安装会直接覆盖替换容器 App，容器内装的应用与数据可能丢失。**

1. 安装前先备份/导出 LiveContainer 容器数据，并确认能恢复；
2. 测完要恢复容器时，重新安装 LiveContainer 并导入备份；
3. 签名时用同一份描述文件签主 App 与扩展（子 ID 扩展无自己的描述文件，
   第零阶段验证包已实测系统认这条路）；若签名工具剥掉 appex、
   要求改 Bundle ID 或拒绝给扩展签名，先停下来记录工具与报错，
   不要改 ID 硬装——改了 ID 就测的不是这条签名链了；
4. 未签名 IPA 内不含 entitlements（`CODE_SIGNING_ALLOWED=NO` 构建），
   签名工具须按随包的两份 `.entitlements` 规格应用权限，
   签完核对扩展还在包内再安装。

## 构建

### CI（主路径）

workflow 暂存为 `flclash-ios-prototype.yml.txt`，补入
`.github/workflows/flclash-ios-prototype.yml` 后，
推 `main` 且改动 `prototype/**`（或手动 workflow_dispatch）即触发，
macos-26 runner 全链：

1. 克隆 `concord-net/concord` 钉 commit
   `7305c410cbba7d09e75aef7f9e74c8cf85f375c3`，
   按其 `rust-toolchain.toml` 装工具链，
   `cargo build --release --target aarch64-apple-ios -p concord-ios`，
   产物放到 `prototype/build/concord/libconcord_ios.a` 并验 `concord_start` 符号；
2. 下载 geo 种子到 `prototype/Tunnel/Geo/`（见下节）；
3. 预检源码与两份 entitlements 齐全，XcodeGen 生成工程；
4. `xcodebuild` 未签名构建（Release / iphoneos /
   `CODE_SIGNING_ALLOWED=NO`），打包 `FlClashPrototype-unsigned.ipa`；
5. 验包：appex 在内、双 Bundle ID、扩展点与主类、版本 0.1.0 (1)、
   `nm` 查扩展二进制 `_concord_start`、geo 在 appex 根、体积报告；
6. 上传 artifact `FlClashPrototype-unsigned-ipa`
   （IPA + 两份 entitlements + 本 README），
   结果回写 `prototype/RESULT.md`（`[skip ci]`，push 前 rebase）。

原型期保留符号表（`STRIP_INSTALLED_PRODUCT=NO`）就是为了第 5 步
`nm` 能查到符号；正式版开 strip 时把该门移到静态库上。

### 本地（有 Mac 时）

```sh
# 1. 核心：同 CI 第 1 步，产物放到 prototype/build/concord/libconcord_ios.a
# 2. geo：同 CI 第 2 步，文件放到 prototype/Tunnel/Geo/
#    （没放也能生成工程，只是包内无 geo 种子、GEOIP/GEOSITE 规则首启不命中）
brew install xcodegen
cd prototype
xcodegen generate
xcodebuild -project FlClashPrototype.xcodeproj -scheme FlClashPrototype \
  -configuration Release -sdk iphoneos -derivedDataPath build/derived \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
# 打包：把 build/derived/Build/Products/Release-iphoneos/FlClashPrototype.app
# 放进 Payload/ 后 zip 成 .ipa（同 CI 第 4 步）
```

`build/`、`Tunnel/Geo/`、`Payload/`、生成的 `.xcodeproj` 都是构建产物，不入仓。

## geo 数据

Concord 从核心 home 目录读（上游 `docs/usage.md` Geodata 节）：

| 文件（home 目录内名） | 服务规则 | 是否打包 |
|---|---|---|
| `Country.mmdb`（或 `geoip.metadb`） | `GEOIP` | ✅ 种子 |
| `GeoSite.dat` | `GEOSITE` | ✅ 种子 |
| `ASN.mmdb` | `IP-ASN` | ❌ 默认不打（workflow `INCLUDE_ASN=true` 可开） |

注意 Concord 的 `GEOIP` **只读 mmdb，不读 `GeoIP.dat`**
（`geodata-mode` / `geox-url.geoip` 被忽略，见上游 `docs/compatibility.md`），
所以 FlClash 桌面/安卓 `assets/data` 里的 `GEOIP.dat` 在这里用不上，不要打进来。

来源与可复现性：

- 从 Concord 默认 geox-url 同源的 `MetaCubeX/meta-rules-dat` releases 下载：
  `country.mmdb` → 改名 `Country.mmdb`，`geosite.dat` → 改名 `GeoSite.dat`
  （上游资产名小写、home 目录内名大小写敏感）；
- `GEO_TAG=latest` 是滚动 tag、每日重建，字节级不可复现；
  要复现就把 workflow 里 `GEO_TAG` 钉成具体 release tag。
  每轮构建都在 `RESULT.md` 记录实际 sha256 与体积；
  上游提供 `.sha256sum` 时 workflow 会验，不提供则只记录；
  另有体积下限与 HTML 误下载拦截；
- 种子文件平铺在 appex 根目录。**扩展首启必须把它们拷到核心 home 目录**
  （appex 内只读）：Concord 缺文件时虽会按 `geox-url` 自行下载，
  但隧道未起时下载链路不可靠，首启正确性不能押在自下载上。
  `ASN.mmdb` 缺失不阻塞启动（`IP-ASN` 规则暂不命中、后台重试下载），
  这是它默认不打包的原因；
- geo 体积与扩展内存：Packet Tunnel 扩展内存上限约 50 MiB，
  geo 数据库加载方式直接影响常驻内存，真机清单里要实测（见下）。

## 产物

- `FlClashPrototype-unsigned.ipa`：未签名包，签名后安装（警告见上）
- `prototype/RESULT.md`：每轮 CI 的各步结果、核心与 geo 哈希、
  验包与体积报告、失败日志尾部
- 包体量级（预估，以 RESULT.md 实测为准）：静态库未 strip 约 111 MiB，
  但那是 `.a` 全量；链接进扩展后经 dead-strip 只保留用到的部分，
  再加 geo 种子（mmdb + geosite 合计数 MB 到十余 MB）与主 App，
  IPA 预估在数十 MB 量级。原型保留符号表会再多几 MB。

## 真机待验清单

签名与安装：

- [ ] 装前已备份 LiveContainer 容器数据且确认可恢复
- [ ] 签名工具接受同一描述文件签主 App + 子 ID 扩展，签后 appex 还在包内
- [ ] 安装成功（覆盖容器属预期），桌面图标与名称正确

隧道与流量：

- [ ] 首次开启弹「添加 VPN 配置」确认，允许后状态走到已连接
- [ ] 直连与代理出站各测一个站点，出口 IP 符合预期
- [ ] DNS 解析正常（国内/国外域名各一），无解析泄漏到预期外
- [ ] `GEOIP,CN` 与 `GEOSITE,cn` 规则各命中一次（验 geo 种子拷贝与加载）
- [ ] 关闭隧道后网络恢复正常；再次开启能重连（不靠杀 App）
- [ ] Wi-Fi ↔ 蜂窝切换、锁屏唤醒后隧道不掉或能自动恢复
- [ ] 长时间挂机（≥30 分钟）不被系统杀扩展；高流量下载不中断
- [ ] 扩展内存：观察是否因 50 MiB 上限被杀（频繁断连/重连即嫌疑），
      尤其带 geo 规则与大订阅时
- [ ] App 退出/划掉后隧道行为符合预期（不留后台残留）

恢复：

- [ ] 测完重装 LiveContainer 并恢复备份，容器内应用与数据完好

已知边界：Tailscale 功能 iOS 不可用（运行时动态加载外部库，
扩展里载不了）；分应用代理需 MDM、做不了；
MITM/脚本在 iOS 隧道内有上游写死的更低限额（内存、并发、body 大小）。
