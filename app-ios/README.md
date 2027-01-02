# FlClash iOS 原版 UI 整包

原版 Flutter UI（concord-net/FlClash 钉 3bd22c4）+ 已真机验证的
Packet Tunnel 扩展（prototype/Tunnel，Concord 核心钉 7305c410）。

## 结构

- `overlay/`：叠到上游 checkout 的文件
  - `lib/core/ios_backend.dart`：iOS CoreBackend/CoreApi。配置存主 App，
    startEngine 开隧道、stopEngine 关隧道；流量/代理/日志/连接轮询扩展
    命令；累积使用量差分入账进原版 usage 数据库（可清零）；
    Tailscale/MITM 等 iOS 无等价的方法明说不支持，不假装成功。
  - `lib/views/ios_access.dart`：排除与 DNS 页。iOS 无 MDM 不能按应用
    排除，改排除路由（CIDR 绕隧道）+ 排除域名（强制 DIRECT）+
    DNS 模式（fake-ip/redir-host/off）+ MTU，下次开启生效。
  - `ios/Runner/AppDelegate.swift`：MethodChannel 桥
    （`flclash/ios_tunnel` start/stop/command + Android app 通道子集）、
    长按快捷方式与 App Intents（Shortcuts/Siri 开/关/切换）。
  - `ios/Runner/SceneDelegate.swift`：UIScene 转发层，深链
    （clash/clashmeta/flclash + 打开的配置文件）与快捷方式转发
    AppDelegate；workflow 覆盖模板后硬断言转发钩子。
- `tools/apply_overlay.py`：上游锚点补丁（hooks 关、isIOS、RustLib
  跳过、iOS 后端接线、工具页入口），锚点缺失直接失败。
- `tunnel-project.yml`：隧道 appex 单独 XcodeGen 工程，CI 构建后
  嵌入 Flutter Runner.app/PlugIns。
- `flclash-ios-app.yml.txt`：CI workflow 暂存，须浏览器补入
  `.github/workflows/flclash-ios-app.yml`（连接器无 workflows 权限）。

## 规格

- 主 App `app.ursamajor7300.green9845`、扩展 `app.ursamajor7300.green9845.tunnel`，
  最低 iOS 17，未签名 IPA，ESign 自签。
- 新证书 App ID 与 LiveContainer 不同，不再覆盖容器，可与旧包共存；新包数据独立，订阅需重新导入。
- providerConfiguration：configYAML/name/mode/selectedProxies/settings/
  attemptID + mtu/workerThreads/excludedRoutes/excludedDomains/dnsMode。
- 已知缺口：Tailscale 不可用；每应用排除需 MDM（用路由/域名等价）；
  MITM/出口 IP 探测/分享链接编解码等核心离线方法暂桩；配置热应用
  等于重启隧道。

## geo 钉版 / ASN / 验包

- geo 三件套进 appex 根、首启拷进核心 home：`Country.mmdb`（GEOIP）、
  `GeoSite.dat`（GEOSITE）、`ASN.mmdb`（只服务 IP-ASN 规则，约
  8.7 MiB；缺失不阻塞启动、核心后台自下载）。
- 上游 MetaCubeX/meta-rules-dat 只有滚动 `latest`、无版本 tag。
  workflow 默认 `GEO_STRICT_PIN=false`：魔数/大小下限/上游
  `.sha256sum` 无条件校验（坏文件真失败），与 env 钉版参考值
  （`GEO_*_SHA256/SIZE`，2026-12-29 构建）不符只警告并把实际
  size/sha256 记录进 RESULT.md，上游每日重建不致构建失败。
  需要严格钉版时手动改 `GEO_STRICT_PIN=true`，届时不符真失败，
  确认新版无误后更新 env 钉版值再重跑。
- ASN 代价：IPA +~9 MB；扩展内存上限约 50 MiB，带 IP-ASN 规则时
  扩展常驻内存须真机实测，出问题改 `INCLUDE_ASN=false` 回退。
- 验包解 IPA 本体查：双 Bundle ID、appex、geo 三件、全部 Mach-O
  执行位、无 `_CodeSignature` 残留、`_concord_start` 符号、
  Info.plist 关键键；逐项记账、任一失败整步失败。

<!-- retrigger build 2027-01-02: #56 runner assignment failure, code unchanged -->
