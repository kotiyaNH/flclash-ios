# FlClash iOS 空壳构建探针 RESULT

- run: https://github.com/kotiyaNH/flclash-ios/actions/runs/52351762112
- 时间(UTC): 2026-12-28T17:58:45Z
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
HEAD: 3bd22c49e67c1ae805a6278d102bd317435ad844
HEAD_DATE: 2026-12-23 15:24:21 +0800
HEAD_MSG: perf(site): keep a phone's frames short, stop a flick at each scene and match the app's dashboard
ios/ 不存在（预期）
 75f4014f32e149732979cf167485820199263400 concord (v0.1.0+3-93-g75f4014f)
 c661c8040033daac613f12e8bedae0f4d061e69f plugins/prism_ui (v0.1.3-80-gc661c80)
```

## 各步成败

| 步骤 | outcome |
|---|---|
| clone --recursive | success |
| flutter create 补 ios/ | success |
| Probe A pub get | success |
| Probe B pod install | failure |
| Probe C build（默认 hooks=true） | failure |
| Probe D build（build_assets=false 空壳） | success |

## flutter create 改动面
```
--- create 后 git status（还原三文件之后）---
 M .metadata
?? ios/
?? test/widget_test.dart
--- ios/ 内容 ---
Flutter
Runner
Runner.xcodeproj
Runner.xcworkspace
RunnerTests
				PRODUCT_BUNDLE_IDENTIFIER = com.example.flClash;
```

## Probe A pub get 关键行
```
```

## Probe B pod install 关键行
```
```

## Probe C 默认构建关键报错
```
Failed to build iOS app
Encountered error while building for device.
--- 尾巴 ---
     in the project settings
  3- Make sure a 'Development Team' is selected under Signing & Capabilities > Team. 
     You may need to:
         - Log in with your Apple ID in Xcode first
         - Ensure you have a valid unique Bundle ID
         - Register your device with your Apple Developer Account
         - Let Xcode automatically provision a profile for your app
  4- Build or run your project again

For more information, please visit:
  https://flutter.dev/to/ios-development-team

Or run on an iOS simulator without code signing
════════════════════════════════════════════════════════════════════════════════
Encountered error while building for device.
```

## Probe D 空壳构建关键报错
```
--- 尾巴 ---
  test 1.32.0 (1.34.0 available)
  test_api 0.7.14 (0.7.16 available)
  test_core 0.6.20 (0.6.22 available)
  uuid 4.6.0 (4.7.0 available)
  vector_graphics_compiler 1.3.8 (1.3.10 available)
  windows_file_picker 2.1.0 (2.2.0 available)
  xml 7.0.1 (7.4.0 available)
Got dependencies!
58 packages have newer versions incompatible with dependency constraints.
Try `flutter pub outdated` for more information.
Warning: Building for device with codesigning disabled. You will have to manually codesign before deploying to device.
Building com.example.flClash for device (ios-release)...
Running Xcode build...                                          
Xcode build done.                                           82.1s
✓ Built build/ios/iphoneos/Runner.app (47.9MB)
```

## 产物
```
APP_EXISTS: yes
 47M	/Users/runner/work/flclash-ios/flclash-ios/FlClash-src/build/ios/iphoneos/Runner.app
 45M	/Users/runner/work/flclash-ios/flclash-ios/FlClash-src/build/ios/iphoneos/Runner.app/Frameworks
App.framework
Flutter.framework
objective_c.framework
sqlite3.framework
com.example.flClash
15.0
--- Runner 二进制链接库 ---
/Users/runner/work/flclash-ios/flclash-ios/FlClash-src/build/ios/iphoneos/Runner.app/Runner:
	/System/Library/Frameworks/Foundation.framework/Foundation (compatibility version 300.0.0, current version 5026.5.4)
	/usr/lib/libobjc.A.dylib (compatibility version 1.0.0, current version 228.0.0)
	/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1356.0.0)
	/System/Library/Frameworks/AVFoundation.framework/AVFoundation (compatibility version 1.0.0, current version 2.0.0)
	/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation (compatibility version 150.0.0, current version 5026.5.4)
	/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics (compatibility version 64.0.0, current version 1965.5.1)
	/System/Library/Frameworks/CoreImage.framework/CoreImage (compatibility version 1.0.0, current version 7.0.0)
	/System/Library/Frameworks/CoreMedia.framework/CoreMedia (compatibility version 1.0.0, current version 3320.8.1)
	/System/Library/Frameworks/CoreServices.framework/CoreServices (compatibility version 1.0.0, current version 1226.0.0)
	/System/Library/Frameworks/CoreVideo.framework/CoreVideo (compatibility version 1.2.0, current version 734.4.0)
	/System/Library/Frameworks/ImageIO.framework/ImageIO (compatibility version 1.0.0, current version 1.0.0)
	/System/Library/Frameworks/Photos.framework/Photos (compatibility version 1.0.0, current version 852.0.102)
	/System/Library/Frameworks/PhotosUI.framework/PhotosUI (compatibility version 1.0.0, current version 852.0.102)
	/System/Library/Frameworks/SafariServices.framework/SafariServices (compatibility version 1.0.0, current version 1.0.0)
	/System/Library/Frameworks/UIKit.framework/UIKit (compatibility version 1.0.0, current version 9126.5.5)
	/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox (compatibility version 1.0.0, current version 3320.8.1)
	/System/Library/Frameworks/Vision.framework/Vision (compatibility version 1.0.0, current version 9.5.4)
	/usr/lib/libc++.1.dylib (compatibility version 1.0.0, current version 2100.43.0)
	/usr/lib/libsqlite3.dylib (compatibility version 9.0.0, current version 382.0.0)
	/usr/lib/swift/libswiftAVFoundation.dylib (compatibility version 1.0.0, current version 2420.7.1)
	/usr/lib/swift/libswiftAccelerate.dylib (compatibility version 1.0.0, current version 77.100.2, weak)
	/usr/lib/swift/libswiftCore.dylib (compatibility version 0.0.0, current version 0.0.0)
	/usr/lib/swift/libswiftCoreAudio.dylib (compatibility version 1.0.0, current version 411.255.0, weak)
	/usr/lib/swift/libswiftCoreFoundation.dylib (compatibility version 1.0.0, current version 120.100.0)
	/usr/lib/swift/libswiftCoreImage.dylib (compatibility version 1.0.0, current version 2.2.0, weak)
	/usr/lib/swift/libswiftCoreLocation.dylib (compatibility version 1.0.0, current version 53.0.0, weak)
	/usr/lib/swift/libswiftCoreMIDI.dylib (compatibility version 1.0.0, current version 6.0.0, weak)
	/usr/lib/swift/libswiftCoreMedia.dylib (compatibility version 1.0.0, current version 3320.8.1, weak)
	/usr/lib/swift/libswiftDarwin.dylib (compatibility version 1.0.0, current version 377.120.8, weak)
```
