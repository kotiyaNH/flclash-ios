# FlClash iOS 空壳构建探针（第零阶段第 3 路）

公开仓 main 布局，workflow 见 `flutter-test/flclash-ios-flutter.yml.txt`（补入 `.github/workflows/` 后触发）。

## 目的

只求回答：FlClash（concord-net/FlClash，Flutter 界面 + Rust 核心，无 `ios/` 目录）
的界面层在补上 `ios/` 空壳后，能不能在 macOS runner 上 `flutter build ios --no-codesign`
编出 `.app`。不接核心、不做功能、不签名。

## 探针设计（一次 run 收集全证据）

workflow：`.github/workflows/flclash-ios-flutter.yml`，macos-26（与 save-decrypt 同口径），
Flutter 3.50.3 / Go 1.27.3（上游 CI 口径）/ Rust stable（含 iOS target）。

分步 `continue-on-error`：

1. `git clone --recursive` FlClash，记录 commit 与子模块状态；
2. `flutter create --platforms=ios` 补 `ios/`，备份并还原 `pubspec.yaml`/`pubspec.lock`/`lib/main.dart`；
3. Probe A：`flutter pub get`；
4. Probe B：`pod install`（看哪些插件有 iOS pod、哪些缺席）；
5. Probe C：默认 hooks 构建（预判 `plugins/native` Rust hook 的 target triple 表无 iOS 而爆）；
6. Probe D：`build_assets: false`（上游 CI 对 test 的同款手法）后再构建——空壳判定步；
7. 产物检查：`.app` 体积、Frameworks、链接库、Bundle ID；
8. 摘要写 `flutter-test/RESULT.md` 提交回 main，完整日志存 artifact（7 天）。

## 本地预判会爆的点（2026-12-29 只读分析）

- `plugins/native/hook/build.dart`：经 `setup_hooks` 的 `rustTriple()` 只认
  android/macos/linux/windows，iOS 直接抛 `No Rust target for iOS`（Probe C 预期爆点）；
  关 `build_assets` 可跳过，但 Dart 侧 FRB 生成代码运行时会找不到 Rust 库（编译期可能放行）。
- `plugins/setup` 的 `CoreBuilder`：只处理 linux/macos/windows，iOS 静默跳过（好消息，核心不拦空壳）。
- `plugins/dynamic_color`：无 ios 平台声明，iOS 上插件缺席，调用处需看是否兜底。
- `lib/core/controller.dart`：`system.isAndroid ? coreLib! : coreService!`，
  iOS 上两者皆 null——编译不拦、运行时必崩，属下一阶段接核心时改。
- `SupportPlatform.currentPlatform` 无 iOS 分支，运行时抛 `UnsupportedError`，同上。
- `mobile_scanner` / `image_picker` / `file_picker` 均有 iOS 实现，预期 pod 能装；
  相机/相册权限描述（Info.plist）空壳阶段不补，运行时才需要。
