# FlClash iOS 探针（Packet Tunnel 权限验证包）

第零阶段最小验证包：SwiftUI 空壳 App + PacketTunnel Network Extension。
隧道只建空接口（虚拟 IP 198.18.0.1/32、默认路由、DNS 198.18.0.2 占位），
**不转发真实流量**，连上后网络会不通属预期，测完请关闭隧道。

## 规格（按描述文件实测修正）

- 主 App Bundle ID：`com.lalve.livecontainer`（描述文件显式 App ID，非通配）
- 扩展 Bundle ID：`com.lalve.livecontainer.tunnel`（子 ID，无自己的描述文件——这正是要测的点）
- App Group：`group.com.lalve.livecontainer`
- Entitlements 只取描述文件已授权子集：
  - 主 App + 扩展：`networkextension=[packet-tunnel-provider]`、`vpn.api=[allow-vpn]`、`application-groups=[group.com.lalve.livecontainer]`
  - 主 App 另带 `increased-memory-limit`，扩展不带，避免超授权
- 最低 iOS 17.0（可调）

## ⚠️ 安装前警告

**本包与 LiveContainer 同 Bundle ID，直接安装会覆盖替换容器 App，
容器内应用和数据可能受影响。安装前必须先备份/导出容器数据，不要拿到包就装。**

## 签名时观察什么

用 .p12 + 描述文件签未签名 IPA（`FlClashProbe-unsigned.ipa`）时逐项看：

1. 签名工具是否允许给扩展（PlugIns/FlClashTunnel.appex）用同一份描述文件签，
   还是报错/要求扩展单独的描述文件；
2. 签完后扩展是否还在包内（有没有被工具剥掉 appex）；
3. 工具是否要求改 Bundle ID（若要求改，说明它没认这份显式 App ID 描述文件）；
4. 装好后打开 App 点「开启隧道」，系统是否弹「添加 VPN 配置」确认；
5. 允许后状态是否走到「已连接（connected）」，权限回读区 Group 容器是否可访问、
   扩展标记是否写入。

失败分别说明什么：

- 工具不让扩展用同一描述文件 / 剥扩展 → 子 ID 扩展无描述文件这条路在签名环节就不通，
  需找卖家按 `com.lalve.livecontainer.tunnel` 补一份描述文件；
- 能签能装但点开启不弹添加 VPN 配置、或保存配置报错 → entitlements 没被系统认
  （多半是扩展权限未被描述文件覆盖）；
- 弹了配置但连接一直 connecting 后断开 → 扩展进程起不来或被系统杀，
  同样指向扩展签名/权限不被认；
- 走到 connected 且扩展标记写入 → 同一份描述文件签子 ID 扩展这条路成立，
  可在此规格上做正式 FlClash 移植（但仍与 LiveContainer 同 ID 冲突，见下）。

## 已知冲突与备选路线

同 Bundle ID 意味着正式版 FlClash 也会与 LiveContainer 互斥覆盖，二选一常驻。
备选：(a) 找卖家按 `com.lalve.livecontainer.tunnel` 再出一份描述文件
（仍解决不了主 App 同 ID 冲突，除非卖家另开新 App ID）；
(b) 把隧道扩展做进 LiveContainer 本体、FlClash 界面作访客运行的合并方案
（扩展随容器本体签名，访客界面经 App Group 与扩展通信；代价是改 LiveContainer
源码并维护合并构建，访客进程与扩展的通信/生命周期要自理）。
