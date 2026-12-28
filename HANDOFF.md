# HANDOFF

## 2026-12-29 第零阶段三路构建结果

- probe 验证包：run 52349444699 成功，FlClashProbe-unsigned.ipa 50000 字节，
  appex 在包内、双 Bundle ID 与 NSExtensionPointIdentifier 本地验包全对。
  前两次 run（52343034078、52346208677）排队满 15 分钟被系统取消、无 runner
  分配，失败记录待删。⚠️ 与 LiveContainer 同 Bundle ID，交付 kotiya 前必须
  警告先备份容器数据、不要直接装。
- core 核心：run 52343108257 成功，concord-ios（bins/ios，含 script/QuickJS）
  一次编过 aarch64-apple-ios，libconcord_ios.a 116492088 字节（静态库未 strip），
  导出 concord_start/concord_adopt_fd 等符号；Tailscale 库未为 iOS 构建，该功能不可用。
- flutter 空壳：run 52343207252 结论 success 但各步全 failure——clone --recursive
  卡在子模块 SSH URL（prism_ui 的 git@github.com: 在 CI 无密钥），pub get 起全灭，
  空壳未验。修法：workflow clone 步前加
  `git config --global url."https://github.com/".insteadOf "git@github.com:"`
  （workflow 文件连接器改不了，待浏览器改后重触发）。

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
