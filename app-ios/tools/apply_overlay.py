#!/usr/bin/env python3
"""Apply the iOS overlay to a fresh upstream FlClash checkout.

Run from the upstream root after copying overlay/ over it.
Every edit is anchored; a missing anchor fails loudly so an upstream
bump cannot silently produce a half-patched tree.
"""
import binascii
import json
import pathlib
import plistlib
import struct
import sys
import zlib

root = pathlib.Path.cwd()
failures = []


# ---------------------------------------------------------------------------
# iOS Info.plist + AppIcon. Run AFTER `flutter create --platforms=ios`
# (upstream has no ios/ tree; the template generates it):
#   python3 apply_overlay.py --ios-plist-icon     (cwd = upstream root)
# Permission keys mirror what upstream actually uses:
#   camera       mobile_scanner QR scan page (lib/pages/scan.dart)
#   photo library image_picker gallery QR import (lib/common/picker.dart)
#   local network link_receiver HttpServer on LAN + allow-lan proxy;
#                 NSBonjourServices is for the TN3179 permission probe in
#                 AppDelegate.requestLocalNetworkPermission
#   location     Wi-Fi SSID detection (Android ACCESS_FINE_LOCATION,
#                 macOS Info.plist has the same key; iOS host is stubbed
#                 denied for now, key kept so enabling it cannot crash)
# URL schemes mirror AndroidManifest intent-filter / macOS CFBundleURLTypes
# (clash, clashmeta, flclash + install-config host handled in Dart).
# FlutterDeepLinkingEnabled=false matches Android flutter_deeplinking_enabled
# so install-config links are not also pushed as Flutter routes.
# ---------------------------------------------------------------------------

def _png_decode_rgba(data):
    """Decode an 8-bit non-interlaced RGB/RGBA PNG to (w, h, bytearray RGBA).

    Stdlib only (CI runner has no Pillow guarantee). Anything outside that
    subset fails loudly instead of producing a wrong icon.
    """
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, idat, header = 8, b"", None
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        chunk = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", chunk)
        elif kind == b"IDAT":
            idat += chunk
        elif kind == b"IEND":
            break
        pos += 12 + length
    width, height, depth, color, _comp, _filt, interlace = header
    if depth != 8 or color not in (2, 6) or interlace != 0:
        raise ValueError(
            f"unsupported icon PNG depth={depth} color={color} "
            f"interlace={interlace}; convert assets/images/icon.png to "
            "8-bit RGB/RGBA non-interlaced")
    channels = 4 if color == 6 else 3
    raw = zlib.decompress(idat)
    stride = width * channels
    out = bytearray(width * height * 4)
    prev = bytearray(stride)
    p = 0
    for y in range(height):
        ftype = raw[p]
        line = bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        for i in range(stride):
            a = line[i - channels] if i >= channels else 0
            b = prev[i]
            c = prev[i - channels] if i >= channels else 0
            if ftype == 1:
                line[i] = (line[i] + a) & 0xFF
            elif ftype == 2:
                line[i] = (line[i] + b) & 0xFF
            elif ftype == 3:
                line[i] = (line[i] + (a + b) // 2) & 0xFF
            elif ftype == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pred = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pred) & 0xFF
            elif ftype != 0:
                raise ValueError(f"bad PNG filter {ftype}")
        prev = line
        for x in range(width):
            src = x * channels
            dst = (y * width + x) * 4
            out[dst:dst + 3] = line[src:src + 3]
            out[dst + 3] = line[src + 3] if channels == 4 else 255
    return width, height, out


def _png_encode_rgb(width, height, rgb):
    def chunk(kind, payload):
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", binascii.crc32(kind + payload) & 0xFFFFFFFF))

    raw = b"".join(
        b"\x00" + bytes(rgb[y * width * 3:(y + 1) * width * 3])
        for y in range(height))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


def _make_app_icon(src_png, dst_png):
    """Upstream assets/images/icon.png is a transparent glyph (1024x1024,
    artwork touching top/bottom). iOS icons must be opaque full-bleed
    squares: composite the glyph at 70% on the Android launcher plate
    color (#FDFCFC, ic_launcher_background) so the system corner mask
    does not crop it."""
    width, height, rgba = _png_decode_rgba(src_png.read_bytes())
    size, glyph = 1024, int(1024 * 0.70)
    bg = (0xFD, 0xFC, 0xFC)
    canvas = bytearray(bytes(bg) * size * size)
    origin = (size - glyph) // 2
    for dy in range(glyph):
        sy = (dy + 0.5) * height / glyph - 0.5
        y0 = max(0, min(height - 1, int(sy)))
        y1 = min(height - 1, y0 + 1)
        fy = max(0.0, min(1.0, sy - y0))
        for dx in range(glyph):
            sx = (dx + 0.5) * width / glyph - 0.5
            x0 = max(0, min(width - 1, int(sx)))
            x1 = min(width - 1, x0 + 1)
            fx = max(0.0, min(1.0, sx - x0))
            dst = ((origin + dy) * size + origin + dx) * 3
            for ch in range(3):
                top = rgba[(y0 * width + x0) * 4 + ch] * (1 - fx) \
                    + rgba[(y0 * width + x1) * 4 + ch] * fx
                bottom = rgba[(y1 * width + x0) * 4 + ch] * (1 - fx) \
                    + rgba[(y1 * width + x1) * 4 + ch] * fx
                value = top * (1 - fy) + bottom * fy
                alpha_top = rgba[(y0 * width + x0) * 4 + 3] * (1 - fx) \
                    + rgba[(y0 * width + x1) * 4 + 3] * fx
                alpha_bottom = rgba[(y1 * width + x0) * 4 + 3] * (1 - fx) \
                    + rgba[(y1 * width + x1) * 4 + 3] * fx
                alpha = (alpha_top * (1 - fy) + alpha_bottom * fy) / 255.0
                canvas[dst + ch] = int(value * alpha + bg[ch] * (1 - alpha) + 0.5)
    dst_png.parent.mkdir(parents=True, exist_ok=True)
    dst_png.write_bytes(_png_encode_rgb(size, size, canvas))


def ios_plist_and_icon():
    plist_path = root / "ios/Runner/Info.plist"
    if not plist_path.exists():
        print(f"FAILED: {plist_path} missing; run flutter create first")
        return 1
    with plist_path.open("rb") as fh:
        plist = plistlib.load(fh)
    plist.update({
        "CFBundleDisplayName": "FlClash",
        "NSCameraUsageDescription": "FlClash 需要相机扫描二维码导入配置文件",
        "NSPhotoLibraryUsageDescription": "FlClash 需要访问相册选择二维码图片导入配置文件",
        "NSLocalNetworkUsageDescription":
            "FlClash 需要访问本地网络，用于局域网代理与从其他设备接收配置链接",
        "NSBonjourServices": ["_flclash._tcp"],
        "NSLocationWhenInUseUsageDescription":
            "FlClash 需要定位权限检测当前 Wi-Fi 名称，用于连接状态判断",
        "FlutterDeepLinkingEnabled": False,
        # Static home-screen quick actions, shown before first launch;
        # AppDelegate replaces them with dynamic items (localized labels
        # + live status) once the app has run. Types must match
        # AppDelegate.shortcut*Type.
        "UIApplicationShortcutItems": [
            {
                "UIApplicationShortcutItemType": "flclash.shortcut.toggle",
                "UIApplicationShortcutItemTitle": "开启/关闭",
                "UIApplicationShortcutItemIconType":
                    "UIApplicationShortcutIconTypePlay",
            },
            {
                "UIApplicationShortcutItemType": "flclash.shortcut.start",
                "UIApplicationShortcutItemTitle": "开启",
                "UIApplicationShortcutItemIconType":
                    "UIApplicationShortcutIconTypePlay",
            },
            {
                "UIApplicationShortcutItemType": "flclash.shortcut.stop",
                "UIApplicationShortcutItemTitle": "关闭",
                "UIApplicationShortcutItemIconType":
                    "UIApplicationShortcutIconTypePause",
            },
        ],
    })
    schemes = ["clash", "clashmeta", "flclash"]
    url_types = plist.get("CFBundleURLTypes") or []
    existing = {s for entry in url_types
                for s in entry.get("CFBundleURLSchemes", [])}
    if not set(schemes) <= existing:
        url_types.append({
            "CFBundleTypeRole": "Editor",
            "CFBundleURLName": "com.lalve.livecontainer",
            "CFBundleURLSchemes": schemes,
        })
        plist["CFBundleURLTypes"] = url_types
    with plist_path.open("wb") as fh:
        plistlib.dump(plist, fh, sort_keys=False)
    print(f"patched {plist_path} (permissions, URL schemes {schemes})")

    src_icon = root / "assets/images/icon.png"
    if not src_icon.exists():
        print(f"FAILED: upstream icon missing: {src_icon}")
        return 1
    iconset = root / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    _make_app_icon(src_icon, iconset / "Icon-1024.png")
    # Single-size 1024 universal icon (Xcode 14+ actool derives the rest);
    # replaces the Flutter template's default icon set wholesale.
    for stale in iconset.glob("*.png"):
        if stale.name != "Icon-1024.png":
            stale.unlink()
    (iconset / "Contents.json").write_text(json.dumps({
        "images": [{
            "filename": "Icon-1024.png",
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        }],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n")
    print(f"patched {iconset} (Icon-1024.png from assets/images/icon.png)")

    # Quick actions under the UIScene template are delivered to the
    # scene delegate, not the app delegate: forward both the cold-launch
    # item (connectionOptions) and warm performActionFor to AppDelegate.
    scene = root / "ios/Runner/SceneDelegate.swift"
    if not scene.exists():
        print(f"FAILED: {scene} missing; flutter create template changed")
        return 1
    text = scene.read_text()
    anchor = "class SceneDelegate: FlutterSceneDelegate {"
    if anchor not in text:
        print(f"FAILED: SceneDelegate anchor not found in {scene}:\n{text}")
        return 1
    if "handleShortcut" not in text:
        scene.write_text(text.replace(anchor, anchor + """
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let item = connectionOptions.shortcutItem,
       let delegate = UIApplication.shared.delegate as? AppDelegate {
      delegate.handleShortcut(item)
    }
  }

  override func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    if let delegate = UIApplication.shared.delegate as? AppDelegate {
      delegate.handleShortcut(shortcutItem)
    }
    // FlutterSceneDelegate forwards to plugins and calls the handler.
    super.windowScene(
      windowScene, performActionFor: shortcutItem,
      completionHandler: completionHandler)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    // applicationDidBecomeActive is not called under UIScene.
    (UIApplication.shared.delegate as? AppDelegate)?.refreshShortcuts()
  }
""", 1))
        print(f"patched {scene} (quick action forwarding)")
    return 0


if "--ios-plist-icon" in sys.argv:
    sys.exit(ios_plist_and_icon())


def edit(path, old, new, count=1):
    p = root / path
    text = p.read_text()
    if old not in text:
        failures.append(f"{path}: anchor not found: {old[:80]!r}")
        return
    p.write_text(text.replace(old, new, count))
    print(f"patched {path}")


# Hooks: no Rust native assets / core build on iOS (core is the
# prebuilt concord-ios static library inside the tunnel extension).
edit("pubspec.yaml", "    setup:\n      build_assets: true",
     "    setup:\n      build_assets: false")
edit("pubspec.yaml", "    native:\n      build_assets: true",
     "    native:\n      build_assets: false")

# system: isIOS + init must not call the Rust lib on iOS.
edit("lib/common/system.dart",
     "  bool get isAndroid => Platform.isAndroid;",
     "  bool get isAndroid => Platform.isAndroid;\n\n  bool get isIOS => Platform.isIOS;")
edit("lib/common/system.dart",
     "    if (isAndroid) {\n      final info = await androidDevice();",
     "    if (isIOS) {\n      return 17;\n    }\n    if (isAndroid) {\n      final info = await androidDevice();")

# main: RustLib is not built for iOS.
edit("lib/main.dart", "        await RustLib.init();",
     "        if (!Platform.isIOS) {\n          await RustLib.init();\n        }")

# Core controller: iOS backend (exported through the core.dart barrel,
# which controller.dart already imports).
edit("lib/core/core.dart", "export 'lib.dart';",
     "export 'ios_backend.dart';\nexport 'lib.dart';")
edit("lib/core/controller.dart",
     "      system.isAndroid ? coreLib! : coreService!,",
     "      system.isIOS\n          ? iosCoreBackend!\n          : system.isAndroid\n              ? coreLib!\n              : coreService!,")

# Tools page: show the iOS exclude/DNS entry where Android shows access.
edit("lib/views/tools.dart",
     "        if (system.isAndroid) const _AccessItem(),",
     "        if (system.isAndroid) const _AccessItem(),\n"
     "        if (system.isIOS) const _IosAccessItem(),")
edit("lib/views/tools.dart",
     "import 'config/dns.dart';",
     "import 'config/dns.dart';\nimport 'ios_access.dart';")
tools = root / "lib/views/tools.dart"
tools.write_text(tools.read_text() + """

class _IosAccessItem extends StatelessWidget {
  const _IosAccessItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: const Text('排除与 DNS（iOS）'),
      widget: const IosAccessView(),
    );
  }
}
""")
print("patched lib/views/tools.dart (IosAccessItem)")

# SupportPlatform: iOS must not throw on dashboard build.
edit("lib/enum/enum.dart", "  Android;", "  Android,\n  IOS;")
edit("lib/enum/enum.dart",
     "    } else if (system.isAndroid) {\n      return SupportPlatform.Android;\n    }",
     "    } else if (system.isAndroid) {\n      return SupportPlatform.Android;\n    } else if (system.isIOS) {\n      return SupportPlatform.IOS;\n    }")
edit("lib/enum/enum.dart",
     "vpnButton(platforms: [SupportPlatform.Android]),",
     "vpnButton(platforms: [SupportPlatform.Android, SupportPlatform.IOS]),")
edit("lib/models/config.dart",
     "final List<DashboardWidget> platformDefaultDashboardWidgets = system.isAndroid",
     "final List<DashboardWidget> platformDefaultDashboardWidgets =\n    (system.isAndroid || system.isIOS)")


# iOS has no RustLib: every "not Android = desktop Rust" else-branch on the
# startup path must be gated, or first frame throws -> ErrorWidget ->
# navigator never mounts -> application.dart exit(0) (silent flash-exit).
edit("lib/manager/connectivity_manager.dart",
     "(system.isAndroid ? app!.networkChanges : networkChanges());",
     "(system.isAndroid\n            ? app!.networkChanges\n"
     "            : system.isIOS\n"
     "                ? const Stream<NetworkState>.empty()\n"
     "                : networkChanges());")
edit("lib/common/link.dart",
     "      Platform.isAndroid ? androidLinks() : desktopLinks();",
     "      Platform.isAndroid\n"
     "          ? androidLinks()\n"
     "          : Platform.isIOS\n"
     "              ? androidLinks()\n"
     "              : desktopLinks();")
edit("lib/plugins/wifi_ssid.dart",
     "  WifiSsidHost _host = system.isAndroid\n"
     "      ? const AndroidWifiSsidHost()\n"
     "      : const _RustWifiSsidHost();",
     "  WifiSsidHost _host = system.isAndroid\n"
     "      ? const AndroidWifiSsidHost()\n"
     "      : system.isIOS\n"
     "          ? const _IosWifiSsidHost()\n"
     "          : const _RustWifiSsidHost();")
wifi = root / "lib/plugins/wifi_ssid.dart"
wifi.write_text(wifi.read_text() + """

/// iOS: SSID needs HotspotConfiguration entitlement + location permission;
/// answer denied/null instead of touching the uninitialized RustLib.
class _IosWifiSsidHost implements WifiSsidHost {
  const _IosWifiSsidHost();

  @override
  Future<String?> getSsid() async => null;

  @override
  Future<rust.WifiSsidPermission> checkPermission() async =>
      rust.WifiSsidPermission.denied;

  @override
  Future<rust.WifiSsidPermission> requestPermission() async =>
      rust.WifiSsidPermission.denied;
}
""")
print("patched lib/plugins/wifi_ssid.dart (IosWifiSsidHost)")

# Never silently exit(0) on first frame: log and retry attach next frame.
edit("lib/application.dart",
     "      if (globalState.navigatorKey.currentContext != null) {\n"
     "        await bootstrap.attach();\n"
     "      } else {\n"
     "        exit(0);\n"
     "      }",
     "      if (globalState.navigatorKey.currentContext != null) {\n"
     "        await bootstrap.attach();\n"
     "      } else if (Platform.isIOS) {\n"
     "        commonPrint.log('navigator not mounted on first frame, retrying attach');\n"
     "        WidgetsBinding.instance.addPostFrameCallback((_) async {\n"
     "          await bootstrap.attach();\n"
     "        });\n"
     "      } else {\n"
     "        exit(0);\n"
     "      }")

# Disclaimer decline: upstream handleExit() cannot exit on iOS
# (system.exit() only pops the Android activity; window is null off
# desktop, so forceExit's exit(0) never runs). _initApp then returns
# with initProvider never set and isAttach latched true: a dead
# loading screen that only a force-quit escapes. iOS apps must not
# exit programmatically anyway, so re-present consent until accepted
# (declining/swiping back just asks again; killing the app is the
# user's way out, and relaunch asks again since nothing was saved).
edit("lib/bootstrap.dart",
     "    final isDisclaimerAccepted =\n"
     "        _isDisclaimerAcceptedByEnvironment || await requestDisclaimerConsent();\n"
     "    if (!isDisclaimerAccepted) {\n"
     "      await _container.read(systemActionProvider.notifier).handleExit();\n"
     "      return false;\n"
     "    }",
     "    var isDisclaimerAccepted =\n"
     "        _isDisclaimerAcceptedByEnvironment || await requestDisclaimerConsent();\n"
     "    while (!isDisclaimerAccepted && Platform.isIOS) {\n"
     "      isDisclaimerAccepted = await requestDisclaimerConsent();\n"
     "    }\n"
     "    if (!isDisclaimerAccepted) {\n"
     "      await _container.read(systemActionProvider.notifier).handleExit();\n"
     "      return false;\n"
     "    }")


# Dead-end features on iOS must say so instead of opening a
# working-looking page whose actions silently do nothing:
# MITM/Tailscale (tools), on-demand rules (general), desktop TUN
# options (network; the working iOS equivalents live in the
# exclude/DNS page), and the code editor (RustLib is not in the iOS
# package, so its error must explain that, not leak a StateError).
edit("lib/views/tools.dart",
     "        const TailscaleEntry(),",
     "        if (system.isIOS)\n"
     "          const _IosUnsupportedItem(\n"
     "            title: 'Tailscale',\n"
     "            message: 'iOS 隧道扩展未集成 Tailscale，登录与组网在此不可用。',\n"
     "          )\n"
     "        else\n"
     "          const TailscaleEntry(),")
edit("lib/views/tools.dart",
     "      const MitmSection(),",
     "      if (system.isIOS)\n"
     "        generateSection(\n"
     "          title: 'MITM',\n"
     "          items: const [\n"
     "            _IosUnsupportedItem(\n"
     "              title: 'MITM（HTTPS 解密）',\n"
     "              message: 'iOS 隧道扩展未集成 MITM，证书生成、模块与抓包在此不可用，'\n"
     "                  '开启也不会解密任何流量。',\n"
     "            ),\n"
     "          ],\n"
     "        )\n"
     "      else\n"
     "        const MitmSection(),")
tools = root / "lib/views/tools.dart"
tools.write_text(tools.read_text() + """

class _IosUnsupportedItem extends StatelessWidget {
  const _IosUnsupportedItem({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      title: Text(title),
      subtitle: const Text('iOS 不支持'),
      widget: IosUnsupportedView(title: title, message: message),
    );
  }
}
""")
print("patched lib/views/tools.dart (IosUnsupportedItem)")

edit("lib/views/config/general.dart",
     "import 'package:fl_clash/views/config/on_demand.dart';",
     "import 'package:fl_clash/views/config/on_demand.dart';\n"
     "import 'package:fl_clash/views/ios_access.dart';")
edit("lib/views/config/general.dart",
     "      ListItem.open(\n"
     "        title: Text(appLocalizations.onDemand),\n"
     "        widget: const OnDemandView(),\n"
     "      ),",
     "      ListItem.open(\n"
     "        title: Text(appLocalizations.onDemand),\n"
     "        subtitle: system.isIOS ? const Text('iOS 不支持') : null,\n"
     "        widget: system.isIOS\n"
     "            ? const IosUnsupportedView(\n"
     "                title: '按需连接',\n"
     "                message: 'iOS 未接按需连接规则（NEOnDemandRule），'\n"
     "                    '按 Wi-Fi 名称自动启停在此不可用，保存的规则不会生效。'\n"
     "                    '请手动开关隧道，或用排除路由/域名绕过指定流量。',\n"
     "              )\n"
     "            : const OnDemandView(),\n"
     "      ),")

edit("lib/views/config/network.dart",
     "import 'package:fl_clash/views/config/tun.dart';",
     "import 'package:fl_clash/views/config/tun.dart';\n"
     "import 'package:fl_clash/views/ios_access.dart';")
edit("lib/views/config/network.dart",
     "        TunSection(\n"
     "          isDesktop: system.isDesktop,\n"
     "          isLinux: system.isLinux,\n"
     "          isWindows: system.isWindows,\n"
     "        ),",
     "        if (system.isIOS)\n"
     "          generateSection(\n"
     "            title: 'TUN',\n"
     "            footer: '桌面 TUN 选项（严格路由、接口/UID 排除等）在 iOS 不生效；'\n"
     "                'iOS 隧道由系统 Packet Tunnel 承载。',\n"
     "            items: [\n"
     "              ListItem.open(\n"
     "                title: const Text('排除与 DNS（iOS）'),\n"
     "                subtitle: const Text('排除路由、排除域名、DNS 模式与 MTU'),\n"
     "                widget: const IosAccessView(),\n"
     "              ),\n"
     "            ],\n"
     "          )\n"
     "        else\n"
     "          TunSection(\n"
     "            isDesktop: system.isDesktop,\n"
     "            isLinux: system.isLinux,\n"
     "            isWindows: system.isWindows,\n"
     "          ),")

edit("lib/pages/editor_view.dart",
     "      _initError = StateError('RustLib is not initialized');",
     "      _initError = StateError(\n"
     "        system.isIOS\n"
     "            ? 'iOS 暂不支持内置编辑器：编辑核心未随 iOS 包提供，'\n"
     "                  '配置请通过订阅更新或重新导入修改。'\n"
     "            : 'RustLib is not initialized',\n"
     "      );")

# Fake switches on iOS: the tunnel extension strips/ignores the inbound
# listeners (mixed port, allow-lan, external controller + secret/CORS,
# proxy authentication), process lookup and minimize-on-exit, so showing
# them only promises behaviour that never happens. Hide the whole
# inbound section and the two stray toggles; values stay in config for
# other platforms / backup restore.
edit("lib/views/config/general.dart",
     "          generateSection(\n"
     "            title: appLocalizations.inbound,",
     "          if (!system.isIOS)\n"
     "            generateSection(\n"
     "              title: appLocalizations.inbound,")
# Re-indent the inbound section body to match its new nesting is cosmetic;
# dart format in CI is not run, so only the closing paren needs care:
# the section call already ends with `),` at section level, which now
# closes the if-collection element unchanged.
edit("lib/views/config/general.dart",
     "      _appSettingToggle(\n"
     "        title: (l) => l.minimizeOnExit,",
     "      if (!system.isIOS)\n"
     "        _appSettingToggle(\n"
     "          title: (l) => l.minimizeOnExit,")
edit("lib/views/config/general.dart",
     "      const FindProcessItem(),",
     "      if (!system.isIOS) const FindProcessItem(),")

# Network page empty zones on iOS: options (TUN/interface, desktop only)
# and outbound (keep-alive/routing-mark, desktop/Linux only) render as
# titled sections with zero rows. The iOS TUN section above replaces
# them; drop both empty sections.
edit("lib/views/config/network.dart",
     "        const NetworkOptionsSection(),",
     "        if (!system.isIOS) const NetworkOptionsSection(),")
edit("lib/views/config/network.dart",
     "        generateSection(\n"
     "          title: context.appLocalizations.outbound,",
     "        if (!system.isIOS)\n"
     "          generateSection(\n"
     "            title: context.appLocalizations.outbound,")

# About page: iOS builds are sideloaded, there is no in-app update
# channel; hide the check-update button and the whole update section
# (auto-check + channel are equally inert).
edit("lib/views/about.dart",
     "          generateSection(\n"
     "            title: appLocalizations.update,",
     "          if (!system.isIOS)\n"
     "            generateSection(\n"
     "              title: appLocalizations.update,")
edit("lib/views/about.dart",
     "          const SizedBox(height: 20),\n"
     "          TonalButton(\n"
     "            size: TonalButtonSize.bar,\n"
     "            glyph: AppGlyphs.sync,\n"
     "            label: appLocalizations.checkUpdate,\n"
     "            onPressed: onCheckUpdate,\n"
     "          ),",
     "          if (!system.isIOS) ...[\n"
     "            const SizedBox(height: 20),\n"
     "            TonalButton(\n"
     "              size: TonalButtonSize.bar,\n"
     "              glyph: AppGlyphs.sync,\n"
     "              label: appLocalizations.checkUpdate,\n"
     "              onPressed: onCheckUpdate,\n"
     "            ),\n"
     "          ],")

# Follow-system color: dynamic_color has no iOS accent, so the seed fell
# back to the fixed brand red. Ask AppDelegate for the real system
# accent (UIColor.systemBlue resolved for the appearance) instead.
edit("lib/bootstrap.dart",
     "    try {\n"
     "      accentColor = await DynamicColorPlugin.getAccentColor();",
     "    try {\n"
     "      accentColor = Platform.isIOS\n"
     "          ? await const MethodChannel('com.follow.clash/app')\n"
     "              .invokeMethod<int>('getAccentColor')\n"
     "              .then((value) => value == null ? null : Color(value))\n"
     "          : await DynamicColorPlugin.getAccentColor();")

# Fonts: the Rust native font list is not in the iOS package, so the
# picker only ever showed Default. AppDelegate returns UIFont family
# names, which Flutter resolves by name on iOS.
edit("lib/common/system_fonts.dart",
     "import 'package:fl_clash/enum/enum.dart';",
     "import 'dart:io' show Platform;\n\n"
     "import 'package:fl_clash/enum/enum.dart';\n"
     "import 'package:flutter/services.dart' show MethodChannel;")
edit("lib/common/system_fonts.dart",
     "    return await systemFontFamiliesReader();",
     "    if (Platform.isIOS) {\n"
     "      return await const MethodChannel('com.follow.clash/app')\n"
     "              .invokeListMethod<String>('getFontFamilies') ??\n"
     "          const [];\n"
     "    }\n"
     "    return await systemFontFamiliesReader();")

# Quick actions: initShortcuts is already called at startup, but the
# app plugin instance is Android-only, so iOS never sent the labels.
# Enabling it on iOS is safe: AppDelegate answers the app channel
# subset and returns nil for the rest.
edit("lib/plugins/app.dart",
     "final app = system.isAndroid ? App() : null;",
     "final app = (system.isAndroid || system.isIOS) ? App() : null;")

# Plain-text editor fallback: CodeForge documents are Rust ropes, absent
# on iOS, so every editor page was a dead end. On iOS a document carries
# plain text instead (openFile/fromText/fromUtf8 skip the rope), and
# EditorPage edits it with a plain TextField under the same
# load/save/dirty/onPop contract. No highlighting/find/schema, and very
# large files scroll slowly, but config/script/provider/override text
# is viewable and editable.
edit("plugins/code_forge/lib/code_forge/controller/document.dart",
     "  final Rope _rope;\n  final String? _text;",
     "  // Null on iOS, where the Rust rope is not in the package and the\n"
     "  // document carries plain text in _text instead.\n"
     "  final Rope? _rope;\n"
     "  final String? _text;\n\n"
     "  String? get plainText => _text;")
edit("plugins/code_forge/lib/code_forge/controller/document.dart",
     "  static Future<CodeForgeDocument> openFile(String path) async {\n"
     "    try {",
     "  static Future<CodeForgeDocument> openFile(String path) async {\n"
     "    if (Platform.isIOS) {\n"
     "      return CodeForgeDocument._(null, await File(path).readAsString());\n"
     "    }\n"
     "    try {")
edit("plugins/code_forge/lib/code_forge/controller/document.dart",
     "  static Future<CodeForgeDocument> fromUtf8(Uint8List bytes) async {\n"
     "    try {",
     "  static Future<CodeForgeDocument> fromUtf8(Uint8List bytes) async {\n"
     "    if (Platform.isIOS) {\n"
     "      return CodeForgeDocument._(null, utf8.decode(bytes));\n"
     "    }\n"
     "    try {")
edit("plugins/code_forge/lib/code_forge/controller/document.dart",
     "  static Future<CodeForgeDocument> fromText(String text) async {\n"
     "    if (text.length < backgroundTextLength) {",
     "  static Future<CodeForgeDocument> fromText(String text) async {\n"
     "    if (Platform.isIOS) {\n"
     "      return CodeForgeDocument._(\n"
     "        null,\n"
     "        CodeForgeController.normalizeLineBreaks(text),\n"
     "      );\n"
     "    }\n"
     "    if (text.length < backgroundTextLength) {")
edit("plugins/code_forge/lib/code_forge/controller/document.dart",
     "  void dispose() => _rope.dispose();",
     "  void dispose() => _rope?.dispose();")
edit("plugins/code_forge/lib/code_forge/controller.dart",
     "    _replaceDocument(document._rope.snapshot(), cachedText: document._text);",
     "    _replaceDocument(document._rope!.snapshot(), cachedText: document._text);")
edit("plugins/code_forge/lib/code_forge/controller.dart",
     "    if (_rope.sameText(document._rope)) return false;",
     "    if (_rope.sameText(document._rope!)) return false;")
edit("plugins/code_forge/lib/code_forge/controller.dart",
     "    _replaceRope(document._rope.snapshot(), _selection);",
     "    _replaceRope(document._rope!.snapshot(), _selection);")

edit("lib/pages/editor.dart",
     "import 'editor_view.dart';",
     "import 'package:fl_clash/views/ios_access.dart';\n\n"
     "import 'editor_view.dart';")
edit("lib/pages/editor.dart",
     "  CodeForgeDocument? _heldDocument;",
     "  CodeForgeDocument? _heldDocument;\n"
     "  TextEditingController? _plainController;\n"
     "  String? _plainInitial;\n\n"
     "  // iOS edits plain text (see IosPlainTextEditor); the CodeForge\n"
     "  // controller never exists there.\n"
     "  bool get _plain => system.isIOS;")
edit("lib/pages/editor.dart",
     "  bool get _isDirty {\n"
     "    final controller = _editor?.controller;\n"
     "    return controller != null &&\n"
     "        (controller.isModified || _titleController.text != widget.title);\n"
     "  }",
     "  bool get _isDirty {\n"
     "    if (_plain) {\n"
     "      return _plainController != null &&\n"
     "          (_plainController!.text != _plainInitial ||\n"
     "              _titleController.text != widget.title);\n"
     "    }\n"
     "    final controller = _editor?.controller;\n"
     "    return controller != null &&\n"
     "        (controller.isModified || _titleController.text != widget.title);\n"
     "  }")
edit("lib/pages/editor.dart",
     "    if (!isEditorNativeReady) {\n      return;\n    }",
     "    if (!isEditorNativeReady && !_plain) {\n      return;\n    }")
edit("lib/pages/editor.dart",
     "        content != oldWidget.content &&\n"
     "        isEditorNativeReady) {",
     "        content != oldWidget.content &&\n"
     "        (isEditorNativeReady || _plain)) {")
edit("lib/pages/editor.dart",
     "  void _show(CodeForgeDocument document) {\n"
     "    final previous = _document;",
     "  void _show(CodeForgeDocument document) {\n"
     "    final previous = _document;\n"
     "    if (_plain) {\n"
     "      final text = document.plainText ?? '';\n"
     "      _plainInitial = text;\n"
     "      // widget.edit lands as an unsaved change, as on other platforms.\n"
     "      (_plainController ??= TextEditingController()\n"
     "            ..addListener(_syncBarState))\n"
     "          .text = widget.edit?.call(text) ?? text;\n"
     "    }")
edit("lib/pages/editor.dart",
     "    _document?.dispose();\n    _heldDocument?.dispose();",
     "    _document?.dispose();\n"
     "    _heldDocument?.dispose();\n"
     "    _plainController?.dispose();")
edit("lib/pages/editor.dart",
     "    final controller = _editor?.controller;\n"
     "    if (controller == null) return back;",
     "    final controller = _editor?.controller;\n"
     "    if (controller == null && !_plain) return back;")
edit("lib/pages/editor.dart",
     "      controller.readOnly = readOnly || saving;",
     "      controller?.readOnly = readOnly || saving;")
edit("lib/pages/editor.dart",
     "      if (controller.hasPendingEdits) await controller.waitForEdits();",
     "      if (controller?.hasPendingEdits ?? false) {\n"
     "        await controller!.waitForEdits();\n"
     "      }")
edit("lib/pages/editor.dart",
     "      final body = _EditedContent(controller);",
     "      final body = _plain\n"
     "          ? _TextContent(_plainController?.text ?? '')\n"
     "          : _EditedContent(controller!);")
edit("lib/pages/editor.dart",
     "                    onPressed: isReady ? _handleSearch : null,",
     "                    onPressed: isReady && !_plain ? _handleSearch : null,")
edit("lib/pages/editor.dart",
     "                body: AbsorbPointer(\n"
     "                  absorbing: _saving,\n"
     "                  child: EditorView(",
     "                body: AbsorbPointer(\n"
     "                  absorbing: _saving,\n"
     "                  child: _plain\n"
     "                      ? IosPlainTextEditor(\n"
     "                          controller: _plainController,\n"
     "                          readOnly: readOnly || _saving,\n"
     "                        )\n"
     "                      : EditorView(")

if failures:
    print("\nFAILED anchors:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print("overlay applied")
