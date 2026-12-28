# flclash-ios

把 [FlClash](https://github.com/concord-net/FlClash)（Flutter 界面 + Rust 核心
[Concord](https://github.com/concord-net/concord)）移植到 iOS 的工作仓。
目标：核心功能与原版一致（订阅、规则分流、代理组、TUN 全局接管、连接/日志/流量视图），
自签自用，不上 App Store。

## 现状：第零阶段验证

三路并行验证，结论未出之前不全量移植：

| 路 | 目录 | 验什么 |
|---|---|---|
| 1 验证包 | `probe/` | Packet Tunnel 扩展签名规格（主 App + 子 ID 扩展 + App Group）真机认不认 |
| 2 核心编译 | `core-test/` | Concord 上游 `bins/ios`（concord-ios staticlib）`aarch64-apple-ios` 能否编过、体积与符号 |
| 3 界面空壳 | `flutter-test/` | FlClash Flutter 界面补 `ios/` 后能否 `flutter build ios --no-codesign` 编出 |

每路的 workflow 先以 `.yml.txt` 暂存在各目录，补入 `.github/workflows/` 后触发，
结果自动回写各目录 `RESULT.md`。

## 已知边界

- iOS 上分应用代理做不了（需 MDM），系统代理模式无意义，快捷磁贴/开机自启
  用控制中心控件与按需连接等价替代。
- Concord 的 Tailscale 组网靠运行时动态加载外部库，iOS 扩展里载不了，该功能不可用。
- Packet Tunnel 扩展内存上限约 50MB，geo 数据库与规则集需实测裁剪。

## 许可证

本仓是 FlClash / Concord 的移植工作，沿用上游 **GPL-3.0**，见 [LICENSE](LICENSE)。
上游版权归其作者所有。
