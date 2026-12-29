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
    （`flclash/ios_tunnel` start/stop/command + Android app 通道子集）。
- `tools/apply_overlay.py`：上游锚点补丁（hooks 关、isIOS、RustLib
  跳过、iOS 后端接线、工具页入口），锚点缺失直接失败。
- `tunnel-project.yml`：隧道 appex 单独 XcodeGen 工程，CI 构建后
  嵌入 Flutter Runner.app/PlugIns。
- `flclash-ios-app.yml.txt`：CI workflow 暂存，须浏览器补入
  `.github/workflows/flclash-ios-app.yml`（连接器无 workflows 权限）。

## 规格

- 主 App `com.lalve.livecontainer`、扩展 `com.lalve.livecontainer.tunnel`，
  最低 iOS 17，未签名 IPA，ESign 自签。
- ⚠️ 同 Bundle ID 覆盖 LiveContainer，装前备份容器。
- providerConfiguration：configYAML/name/mode/selectedProxies/settings/
  attemptID + mtu/workerThreads/excludedRoutes/excludedDomains/dnsMode。
- 已知缺口：Tailscale 不可用；每应用排除需 MDM（用路由/域名等价）；
  MITM/出口 IP 探测/分享链接编解码等核心离线方法暂桩；配置热应用
  等于重启隧道。
