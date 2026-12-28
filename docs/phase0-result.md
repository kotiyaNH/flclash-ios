# 第零阶段三路构建结果（2026-12-29）

- probe：run 52349444699 成功，FlClashProbe-unsigned.ipa 50000 字节，appex 在包内、双 Bundle ID 本地验包全对。前两次 run 52343034078、52346208677 排队满 15 分钟被取消、无 runner 分配，失败记录待删。警告：与 LiveContainer 同 Bundle ID，交付 kotiya 前必须警告先备份容器、不要直接装。
- core：run 52343108257 成功，concord-ios 一次编过 aarch64-apple-ios，libconcord_ios.a 116492088 字节（未 strip），导出 concord_start/concord_adopt_fd 等符号；Tailscale 库未为 iOS 构建，该功能不可用。
- flutter：run 52343207252 结论 success 但各步全 failure，clone --recursive 卡子模块 SSH URL（prism_ui git@github.com: 在 CI 无密钥），空壳未验。修法：workflow clone 步前加 git config --global url."https://github.com/".insteadOf "git@github.com:"，待浏览器改 workflow 后重触发。
