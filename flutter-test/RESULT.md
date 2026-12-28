# FlClash iOS 空壳构建探针 RESULT

- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52343207252
- 时间(UTC): 2026-12-28T17:16:26Z
- runner: macos-26

## 环境与版本
```
runner: arm64 macOS 26.7.3
Xcode 26.6
Build version 17F113
pod: 1.17.0
git: git version 2.56.1
Flutter 3.50.3 • channel stable • https://github.com/flutter/flutter.git
Framework • revision 493b58a7f9 (3 weeks ago) • 2026-12-10 11:52:49 -0800
Engine • hash c2f14115add05f48beb96e5b5fbd13086b6e8dd7 (revision 9512202666) (18 days ago) • 2026-12-10 00:27:21.000Z
Tools • Dart 3.14.3 • DevTools 2.61.0
go version go1.27.3 darwin/arm64
rustc 1.101.0 (4fe83d837 2026-12-22)
cargo 1.101.0 (6b5fa4792 2026-12-16)
```

## FlClash 上游
```
(缺失)
```

## 各步成败

| 步骤 | outcome |
|---|---|
| clone --recursive | failure |
| flutter create 补 ios/ | failure |
| Probe A pub get | failure |
| Probe B pod install | failure |
| Probe C build（默认 hooks=true） | failure |
| Probe D build（build_assets=false 空壳） | failure |

## flutter create 改动面
```
```

## Probe A pub get 关键行
```
Because fl_clash depends on prism_ui from path which doesn't exist (No pubspec.yaml found for package prism_ui in /Users/runner/work/flclash-ios/flclash-ios/FlClash-src/plugins/prism_ui.), version solving failed.
Failed to update packages.
```

## Probe B pod install 关键行
```
```

## Probe C 默认构建关键报错
```
Because fl_clash depends on prism_ui from path which doesn't exist (No pubspec.yaml found for package prism_ui in /Users/runner/work/flclash-ios/flclash-ios/FlClash-src/plugins/prism_ui.), version solving failed.
Failed to update packages.
--- 尾巴 ---
Resolving dependencies...
Because fl_clash depends on prism_ui from path which doesn't exist (No pubspec.yaml found for package prism_ui in /Users/runner/work/flclash-ios/flclash-ios/FlClash-src/plugins/prism_ui.), version solving failed.
Failed to update packages.
```

## Probe D 空壳构建关键报错
```
Because fl_clash depends on prism_ui from path which doesn't exist (No pubspec.yaml found for package prism_ui in /Users/runner/work/flclash-ios/flclash-ios/FlClash-src/plugins/prism_ui.), version solving failed.
Failed to update packages.
--- 尾巴 ---
hooks:
  user_defines:
    setup:
      build_assets: false
    native:
Resolving dependencies...
Because fl_clash depends on prism_ui from path which doesn't exist (No pubspec.yaml found for package prism_ui in /Users/runner/work/flclash-ios/flclash-ios/FlClash-src/plugins/prism_ui.), version solving failed.
Failed to update packages.
```

## 产物
```
APP_EXISTS: no
(无 build/ios)
```
