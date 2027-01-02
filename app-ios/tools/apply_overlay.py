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
        "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
        # Localizations the Dart side actually ships (arb/ + l10n.dart
        # supportedLocales). Without this iOS treats the app as
        # English-only: system dialogs, shortcut labels and the
        # per-app language setting in Settings never localize.
        "CFBundleLocalizations": ["en", "es", "fr", "ja", "ko", "ru", "zh"],
        # Open config files from Files/other apps ("用 FlClash 打开").
        # SceneDelegate forwards the file URL to AppDelegate, which
        # copies it into the container and hands Dart a local-path
        # install-config link. In-place opening stays off so the copy
        # we import is ours to keep.
        "LSSupportsOpeningDocumentsInPlace": False,
        "CFBundleDocumentTypes": [
            {
                "CFBundleTypeName": "Clash 配置文件",
                "CFBundleTypeRole": "Viewer",
                "LSHandlerRank": "Alternate",
                "LSItemContentTypes": ["com.lalve.flclash.config"],
            },
        ],
        "UTImportedTypeDeclarations": [
            {
                "UTTypeIdentifier": "com.lalve.flclash.config",
                "UTTypeDescription": "Clash 配置文件",
                "UTTypeConformsTo": ["public.data", "public.text"],
                "UTTypeTagSpecification": {
                    "public.filename-extension": ["yaml", "yml"],
                },
            },
        ],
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
            "CFBundleURLName": "app.ursamajor7300.green9845",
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

    # Quick actions and deep links under the UIScene template are
    # delivered to the scene delegate, not the app delegate. The
    # overlay ships its own SceneDelegate.swift (forwarding both);
    # the workflow copies it over the template before this step.
    # Assert the hooks instead of patching the template in place, so
    # a template change cannot silently drop the forwarding.
    scene = root / "ios/Runner/SceneDelegate.swift"
    if not scene.exists():
        print(f"FAILED: {scene} missing; copy overlay SceneDelegate first")
        return 1
    text = scene.read_text()
    for hook in ("class SceneDelegate: FlutterSceneDelegate",
                 "openURLContexts", "handleIncomingLink",
                 "performActionFor", "handleShortcut",
                 "connectionOptions.shortcutItem",
                 "connectionOptions.urlContexts"):
        if hook not in text:
            print(f"FAILED: SceneDelegate missing forwarding hook: {hook}")
            return 1
    print(f"verified {scene} (shortcut + deep-link forwarding)")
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
# Real iOS major version, not a constant: the Rust native
# osMajorVersion() is not in the iOS package, and a hardcoded 17 would
# lie to core.init/version gates on every newer system.
# Platform.operatingSystemVersion looks like "Version 26.2 (Build ...)".
edit("lib/common/system.dart",
     "    if (isAndroid) {\n      final info = await androidDevice();",
     "    if (isIOS) {\n"
     "      final match = RegExp(r'(\\d+)')\n"
     "          .firstMatch(Platform.operatingSystemVersion);\n"
     "      return int.tryParse(match?.group(1) ?? '') ?? 17;\n"
     "    }\n"
     "    if (isAndroid) {\n      final info = await androidDevice();")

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

# Never silently exit(0) on first frame, and never let an attach
# failure take the rest of startup down with it: on iOS log, retry
# attach once, and still run the profile auto-update timer, link
# listener and shortcut init below (a thrown attach used to skip all
# three, leaving deep links dead for the whole session).
edit("lib/application.dart",
     "      if (globalState.navigatorKey.currentContext != null) {\n"
     "        await bootstrap.attach();\n"
     "      } else {\n"
     "        exit(0);\n"
     "      }",
     "      if (globalState.navigatorKey.currentContext != null) {\n"
     "        try {\n"
     "          await bootstrap.attach();\n"
     "        } catch (error) {\n"
     "          if (!Platform.isIOS) rethrow;\n"
     "          commonPrint.log('attach failed, retrying once: $error');\n"
     "          try {\n"
     "            await bootstrap.attach();\n"
     "          } catch (retryError) {\n"
     "            commonPrint.log('attach retry failed: $retryError');\n"
     "          }\n"
     "        }\n"
     "      } else if (Platform.isIOS) {\n"
     "        commonPrint.log('navigator not mounted on first frame, retrying attach');\n"
     "        WidgetsBinding.instance.addPostFrameCallback((_) async {\n"
     "          try {\n"
     "            await bootstrap.attach();\n"
     "          } catch (error) {\n"
     "            commonPrint.log('attach retry failed: $error');\n"
     "          }\n"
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
     "        if (!system.isIOS) const TailscaleEntry(),")
edit("lib/views/tools.dart",
     "      const MitmSection(),",
     "      if (!system.isIOS) const MitmSection(),")
edit("lib/views/config/general.dart",
     "      ListItem.open(\n"
     "        title: Text(appLocalizations.onDemand),\n"
     "        widget: const OnDemandView(),\n"
     "      ),",
     "      if (!system.isIOS)\n"
     "        ListItem.open(\n"
     "          title: Text(appLocalizations.onDemand),\n"
     "          widget: const OnDemandView(),\n"
     "        ),")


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

edit("lib/views/about.dart",
     "          _buildMoreSection(context, buildLeading),",
     "          generateSection(\n"
     "            title: '版权声明',\n"
     "            items: const [\n"
     "              ListItem(\n"
     "                title: Text('仅供 kotiya 本人自用'),\n"
     "                subtitle: Text('非官方移植，仅供 kotiya 本人自用，禁止分发与商用；他人取得使用与作者无关，后果自负。无任何担保，使用风险自担，请遵守当地法律法规。上游 FlClash / Concord 版权归原作者所有，按 GPL-3.0 许可，保留上游署名。'),\n"
     "              ),\n"
     "            ],\n"
     "          ),\n"
     "          _buildMoreSection(context, buildLeading),")
# First-launch disclaimer: prepend personal-use notice; existing consent
# flow already blocks entry until Agree (decline loops/exits).
edit("lib/views/disclaimer.dart",
     "  List<({String title, String content})> _terms(AppLocalizations l) => [",
     "  List<({String title, String content})> _terms(AppLocalizations l) => [\n"
     "    (title: '重要声明（不同意请勿使用）', content: '非官方移植，仅供 kotiya 本人自用，禁止分发与商用；他人取得使用与作者无关，后果自负。无任何担保，使用风险自担，请遵守当地法律法规。上游 FlClash / Concord 版权归原作者所有，按 GPL-3.0 许可，保留上游署名。'),")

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

# ---------------------------------------------------------------------------
# Batch C: high-impact gaps, deduped against earlier batches (shortcuts,
# fonts, accent color, app-channel enable, inbound/about/network hiding
# above are already landed and are not repeated here).
# ---------------------------------------------------------------------------

# Corrupt preferences: upstream deletes the file then handleExit()s.
# iOS cannot exit, so that path fell through into a half-initialized
# start with no explanation. Say what happened and continue on the
# in-memory defaults; the next save rewrites a clean file.
edit("lib/bootstrap.dart",
     "  Future<void> _handleFailedPreference() async {\n"
     "    if (await preferences.isInit) return;",
     "  Future<void> _handleFailedPreference() async {\n"
     "    if (await preferences.isInit) return;\n"
     "    if (Platform.isIOS) {\n"
     "      await dialogs.showMessage(\n"
     "        title: currentAppLocalizations.tip,\n"
     "        message: const TextSpan(\n"
     "          text: '偏好设置已损坏，无法读取。本次将以默认设置继续运行，'\n"
     "              '原有设置（不含配置文件与订阅）不会恢复；'\n"
     "              '之后保存的设置会写入新的偏好文件。',\n"
     "        ),\n"
     "      );\n"
     "      return;\n"
     "    }")

# Skip the upstream update check on iOS: sideloaded builds have no
# in-app update channel (the About entry is already hidden above), so
# the startup check only burned a GitHub request and could surface an
# update prompt whose download path cannot install anything.
edit("lib/bootstrap.dart",
     "    unawaited(_container.read(updateActionProvider.notifier).checkUpdate());",
     "    if (!Platform.isIOS) {\n"
     "      unawaited(_container.read(updateActionProvider.notifier).checkUpdate());\n"
     "    }")

# InitError screen on iOS: the Exit button cannot exit (system.exit is
# Android-only, window is null), and clear-data-then-exit left a dead
# spinner. Hide Exit, and after clearing say to close the app manually.
edit("lib/pages/error.dart",
     "import 'dart:async';",
     "import 'dart:async';\nimport 'dart:io' show Platform;")
edit("lib/pages/error.dart",
     "    await widget.onExit();\n  }\n\n  Future<void> _exit() async {",
     "    if (Platform.isIOS) {\n"
     "      if (!mounted) return;\n"
     "      setState(() {\n"
     "        _isExiting = false;\n"
     "      });\n"
     "      _showNotice('数据已清除，请手动关闭应用后重新打开');\n"
     "      return;\n"
     "    }\n"
     "    await widget.onExit();\n  }\n\n  Future<void> _exit() async {")
edit("lib/pages/error.dart",
     "                ElasticButton(\n"
     "                  child: FilledButton(\n"
     "                    onPressed: _isExiting ? null : _exit,",
     "                if (!Platform.isIOS)\n"
     "                  ElasticButton(\n"
     "                    child: FilledButton(\n"
     "                      onPressed: _isExiting ? null : _exit,")

# findProxy on iOS must be DIRECT: the app's own HTTP already rides the
# system tunnel, and the mixed-port listener it would proxy through is
# stripped in the extension, so PROXY localhost:<mixedPort> only broke
# subscription/resource fetches while the tunnel was up.
edit("lib/providers/http.dart",
     "  static String findProxyFor(ProviderContainer container, Uri url) {\n"
     "    final read = container.read;",
     "  static String findProxyFor(ProviderContainer container, Uri url) {\n"
     "    if (Platform.isIOS) return 'DIRECT';\n"
     "    final read = container.read;")

# General page dead item: append-system-dns appends system://, which in
# the tunnel points back at the core's own DNS (loop). Hide on iOS;
# the value stays in config for other platforms.
edit("lib/views/config/general.dart",
     "      ConfigToggleItem(\n"
     "        key: const ValueKey(#appendSystemDns),",
     "      if (!system.isIOS)\n"
     "        ConfigToggleItem(\n"
     "          key: const ValueKey(#appendSystemDns),")

# DNS page subset on iOS: the tunnel deletes dns.listen, has no system
# hosts file, and (unless dnsMode=off in the exclude/DNS page) pins
# enable/enhanced-mode/respect-rules itself. Showing those keys only
# promises edits that never take effect; the rest of the DNS override
# (nameservers, fake-ip filter, fallback...) still applies.
edit("lib/views/config/dns.dart",
     "  List<DnsOverrideKey> get values =>\n"
     "      keys == null ? DnsOverrideKey.values : [...?keys];",
     "  List<DnsOverrideKey> get values {\n"
     "    final all = keys == null ? DnsOverrideKey.values : [...?keys];\n"
     "    if (!system.isIOS) return all;\n"
     "    const deadOnIos = {\n"
     "      DnsOverrideKey.enable,\n"
     "      DnsOverrideKey.listen,\n"
     "      DnsOverrideKey.listenRoutingMark,\n"
     "      DnsOverrideKey.useSystemHosts,\n"
     "      DnsOverrideKey.enhancedMode,\n"
     "      DnsOverrideKey.respectRules,\n"
     "    };\n"
     "    return [\n"
     "      for (final key in all)\n"
     "        if (!deadOnIos.contains(key)) key,\n"
     "    ];\n"
     "  }")

# Geo update failure must reach the user: the iOS backend throws with
# an explicit message when the extension cannot update, but the
# fire-and-forget onSync dropped it as an unhandled async error.
edit("lib/views/resources.dart",
     "        onSync: () => ref\n"
     "            .read(geoResourceActionProvider.notifier)\n"
     "            .updateGeoResource(type),",
     "        onSync: () async {\n"
     "          try {\n"
     "            await ref\n"
     "                .read(geoResourceActionProvider.notifier)\n"
     "                .updateGeoResource(type);\n"
     "          } catch (error) {\n"
     "            dialogs.showBanner('$error', level: BannerLevel.error);\n"
     "          }\n"
     "        },")

# Status bar follows the theme on iOS too (was Android-only, so a dark
# theme kept dark status-bar icons on a dark background).
# statusBarBrightness is the iOS knob; icon brightness covers Android.
edit("lib/manager/theme_manager.dart",
     "    if (!system.isAndroid) {\n      return child;\n    }",
     "    if (!system.isAndroid && !system.isIOS) {\n      return child;\n    }")
edit("lib/manager/theme_manager.dart",
     "            statusBarIconBrightness: iconBrightness,",
     "            statusBarIconBrightness: iconBrightness,\n"
     "            statusBarBrightness: brightness,")

# Backup carries the iOS tunnel settings (exclude routes/domains, DNS
# mode, MTU, kill switch live in SharedPreferences, outside Config):
# without this a restore silently reset them. Keys must match
# ios_backend.dart. Restore writes them back before the next start.
edit("lib/providers/action.dart",
     "import 'package:riverpod_annotation/riverpod_annotation.dart';",
     "import 'package:riverpod_annotation/riverpod_annotation.dart';\n"
     "import 'package:shared_preferences/shared_preferences.dart';")
edit("lib/providers/actions/backup.dart",
     "    configMap['version'] = await preferences.getVersion();",
     "    configMap['version'] = await preferences.getVersion();\n"
     "    if (system.isIOS) {\n"
     "      final prefs = await SharedPreferences.getInstance();\n"
     "      configMap['iosTunnel'] = {\n"
     "        'dnsMode': prefs.getString('ios.dnsMode'),\n"
     "        'excludedRoutes': prefs.getStringList('ios.excludedRoutes'),\n"
     "        'excludedDomains': prefs.getStringList('ios.excludedDomains'),\n"
     "        'mtu': prefs.getInt('ios.mtu'),\n"
     "        'killSwitch': prefs.getBool('ios.killSwitch'),\n"
     "      };\n"
     "    }")
edit("lib/providers/actions/backup.dart",
     "    if (config != null) {\n"
     "      _restoreSettings(config, configMap?['patchClashConfig']);\n"
     "    }",
     "    if (config != null) {\n"
     "      _restoreSettings(config, configMap?['patchClashConfig']);\n"
     "    }\n"
     "    if (system.isIOS && configMap?['iosTunnel'] is Map) {\n"
     "      final iosTunnel = configMap!['iosTunnel'] as Map;\n"
     "      final prefs = await SharedPreferences.getInstance();\n"
     "      Future<void> restoreString(String key, Object? value) async {\n"
     "        if (value is String) {\n"
     "          await prefs.setString(key, value);\n"
     "        } else {\n"
     "          await prefs.remove(key);\n"
     "        }\n"
     "      }\n"
     "\n"
     "      Future<void> restoreList(String key, Object? value) async {\n"
     "        if (value is List) {\n"
     "          await prefs.setStringList(\n"
     "            key,\n"
     "            [for (final item in value) '$item'],\n"
     "          );\n"
     "        } else {\n"
     "          await prefs.remove(key);\n"
     "        }\n"
     "      }\n"
     "\n"
     "      await restoreString('ios.dnsMode', iosTunnel['dnsMode']);\n"
     "      await restoreList('ios.excludedRoutes', iosTunnel['excludedRoutes']);\n"
     "      await restoreList('ios.excludedDomains', iosTunnel['excludedDomains']);\n"
     "      if (iosTunnel['mtu'] is int) {\n"
     "        await prefs.setInt('ios.mtu', iosTunnel['mtu'] as int);\n"
     "      } else {\n"
     "        await prefs.remove('ios.mtu');\n"
     "      }\n"
     "      if (iosTunnel['killSwitch'] is bool) {\n"
     "        await prefs.setBool('ios.killSwitch', iosTunnel['killSwitch'] as bool);\n"
     "      } else {\n"
     "        await prefs.remove('ios.killSwitch');\n"
     "      }\n"
     "    }")

# App-channel enable guards (app is non-null on iOS now): the Android
# DownloadManager path and the Android asset extractor must not be
# taken on iOS, where AppDelegate answers nil and the callers would
# believe a download/extraction happened.
edit("lib/common/request.dart",
     "      if (app case final android?) {",
     "      if (Platform.isIOS) {\n"
     "        throw UnsupportedError(\n"
     "          'iOS 不支持应用内下载更新包，请手动安装新版 IPA',\n"
     "        );\n"
     "      }\n"
     "      if (app case final android?) {")
edit("lib/core/controller.dart",
     "        if (app case final app?) {\n"
     "          await app.extractAsset(asset, geoFile.path);",
     "        if (system.isAndroid) {\n"
     "          await app!.extractAsset(asset, geoFile.path);")

# Opened config files: AppDelegate wraps the copied file as
# flclash://install-config?url=<local path>. Accept local paths here
# and import them as file profiles instead of downloading.
edit("lib/common/link.dart",
     "  if (url == null ||\n"
     "      url.isEmpty ||\n"
     "      _linkControlChars.hasMatch(url) ||\n"
     "      !(url.isUrl || url.isShareLink)) {",
     "  if (url == null ||\n"
     "      url.isEmpty ||\n"
     "      _linkControlChars.hasMatch(url) ||\n"
     "      !(url.isUrl || url.isShareLink || url.startsWith('/'))) {")
edit("lib/providers/actions/profiles.dart",
     "      () => link.isShareLink",
     "      () => link.startsWith('/')\n"
     "          ? _withAgeSecretKey(\n"
     "              Profile.normal(\n"
     "                label: label ?? basename(link),\n"
     "              ).copyWith(ageSecretKey: ageSecretKey),\n"
     "              (profile) async => profile.saveFile(\n"
     "                await File(link).readAsBytes(),\n"
     "                validate: _validateProfile,\n"
     "              ),\n"
     "            )\n"
     "          : link.isShareLink")


# Subscription download on iOS: first import has no tunnel yet, so the
# fetch is DIRECT and many subscription hosts are slow/blocked direct;
# upstream 20s timeout always expired on device. Give 60s, send the
# clash UA as a real header (client.userAgent set inside findProxy is
# too late for some servers), and retry once on timeout.
edit("lib/common/constant.dart",
     "const downloadTimeoutDuration = Duration(seconds: 20);",
     "const downloadTimeoutDuration = Duration(seconds: 60);")
edit("lib/common/request.dart",
     "          options: Options(responseType: responseType, headers: target.headers),",
     "          options: Options(responseType: responseType, headers: {\n"
     "            ...target.headers,\n"
     "            if (_userAgent != null) 'User-Agent': _userAgent!(),\n"
     "          }),")
edit("lib/common/request.dart",
     "  Future<Response<Uint8List>> getFileResponseForUrl(String url) async =>\n"
     "      _download<Uint8List>(url, ResponseType.bytes);",
     "  Future<Response<Uint8List>> getFileResponseForUrl(String url) async {\n"
     "    try {\n"
     "      return await _download<Uint8List>(url, ResponseType.bytes);\n"
     "    } on DioException catch (e) {\n"
     "      if (e.type != DioExceptionType.receiveTimeout &&\n"
     "          e.type != DioExceptionType.connectionTimeout) rethrow;\n"
     "      return _download<Uint8List>(url, ResponseType.bytes);\n"
     "    }\n"
     "  }")
edit("lib/common/request.dart",
     "      return await _download<String>(url, ResponseType.plain);",
     "      try {\n"
     "        return await _download<String>(url, ResponseType.plain);\n"
     "      } on DioException catch (e) {\n"
     "        if (e.type != DioExceptionType.receiveTimeout &&\n"
     "            e.type != DioExceptionType.connectionTimeout) rethrow;\n"
     "        return await _download<String>(url, ResponseType.plain);\n"
     "      }")


# Delay test with the VPN off must prompt, not paint nodes red: the
# iOS backend throws tunnel_off/config_not_effective (see
# ios_backend.dart _requireEffectiveConfig), but upstream _probeDelay
# only logs and silently cancels on core_unavailable, so the sweep
# ended with no explanation. Show the backend's message once per
# sweep window, then cancel the rest; no delay value is written, so
# no node turns red for a test that never ran. Other platforms never
# emit these codes, so their behavior is unchanged.
edit("lib/providers/actions/proxies.dart",
     "class _DelayWindow {\n"
     "  final TaskPool pool = TaskPool(maxConcurrentDelayTests);\n"
     "  final Map<String, Future<void>> probes = {};\n"
     "  final Completer<void> cancelled = Completer<void>();\n"
     "}",
     "class _DelayWindow {\n"
     "  final TaskPool pool = TaskPool(maxConcurrentDelayTests);\n"
     "  final Map<String, Future<void>> probes = {};\n"
     "  final Completer<void> cancelled = Completer<void>();\n"
     "  bool promptShown = false;\n"
     "}")
edit("lib/providers/actions/proxies.dart",
     "      if (error is CoreMethodException && error.isCoreUnavailable) {\n"
     "        cancelDelayTests();\n"
     "      }",
     "      if (error is CoreMethodException &&\n"
     "          (error.code == 'tunnel_off' ||\n"
     "              error.code == 'config_not_effective')) {\n"
     "        if (!window.promptShown) {\n"
     "          window.promptShown = true;\n"
     "          dialogs.showBanner(error.message, level: BannerLevel.warning);\n"
     "        }\n"
     "        cancelDelayTests();\n"
     "      } else if (error is CoreMethodException &&\n"
     "          error.isCoreUnavailable) {\n"
     "        cancelDelayTests();\n"
     "      }")


# Exclusion-page wiring must land whole: a stale overlay copy or a
# half-applied tools/network patch once presented as "new code in the
# package, old page on device". Fail loudly here instead.
for _path, _markers in {
    "lib/views/tools.dart": ("_IosAccessItem", "IosAccessView"),
    "lib/views/config/network.dart": ("IosAccessView",),
    "lib/views/ios_access.dart": (
        "启用排除", "searchInBar: true", "AppGlyphs.selectAll", "_avatar",
    ),
}.items():
    _text = (root / _path).read_text() if (root / _path).exists() else ""
    for _marker in _markers:
        if _marker not in _text:
            failures.append(f"{_path}: exclusion marker missing: {_marker!r}")

# Always keep the logs feed active on iOS even while upstream's
# openLogs preference defaults to false: otherwise watchLogs() is
# never subscribed and start failures, disconnect reasons, and delay
# errors never appear on the Logs page.
edit("lib/manager/core_manager.dart",
     "  void _syncLogFeed() {\n"
     "    if (ref.read(coreStatusProvider) != CoreStatus.connected) {\n"
     "      return;\n"
     "    }\n"
     "    if (ref.read(appSettingProvider).openLogs) {\n"
     "      _feed('logs', _core.api.watchLogs(), _onLogs);\n"
     "    } else {\n"
     "      unawaited(_feeds.remove('logs')?.cancel());\n"
     "    }\n"
     "  }",
     "  void _syncLogFeed() {\n"
     "    if (ref.read(coreStatusProvider) != CoreStatus.connected) {\n"
     "      return;\n"
     "    }\n"
     "    if (system.isIOS || ref.read(appSettingProvider).openLogs) {\n"
     "      _feed('logs', _core.api.watchLogs(), _onLogs);\n"
     "    } else {\n"
     "      unawaited(_feeds.remove('logs')?.cancel());\n"
     "    }\n"
     "  }")


# iOS: trustCoreRoots replaces system roots with core bundle asset;
# incomplete asset makes every TLS cert invalid (subscription update).
edit("lib/providers/http.dart",
     "  static Future<void> trustCoreRoots() async {\n",
     "  static Future<void> trustCoreRoots() async {\n"
     "    if (Platform.isIOS) return;\n")

# Mode switch feedback: the selected segment alone was too weak to
# tell which mode is active or whether a tap landed. Reuse the
# upstream banner (dialogs.showBanner) and put the current mode in
# the card title. Core rejection still surfaces its own error banner
# from the patch path.
edit("lib/views/dashboard/widgets/outbound_mode.dart",
     "void changeOutboundMode(WidgetRef ref, Mode mode) {\n"
     "  if (ref.read(patchClashConfigProvider).mode == mode) return;\n"
     "  ref.read(setupActionProvider.notifier).changeMode(mode);\n"
     "}",
     "void changeOutboundMode(WidgetRef ref, Mode mode) {\n"
     "  if (ref.read(patchClashConfigProvider).mode == mode) {\n"
     "    dialogs.showBanner('当前已是${mode.label}模式');\n"
     "    return;\n"
     "  }\n"
     "  ref.read(setupActionProvider.notifier).changeMode(mode);\n"
     "  dialogs.showBanner('已切换到${mode.label}模式');\n"
     "}")
edit("lib/views/dashboard/widgets/outbound_mode.dart",
     "          DashboardCardHeader(\n"
     "            glyph: AppGlyphs.split,\n"
     "            title: context.appLocalizations.outbound,\n"
     "          ),",
     "          DashboardCardHeader(\n"
     "            glyph: AppGlyphs.split,\n"
     "            title: '${context.appLocalizations.outbound} · ${mode.label}',\n"
     "          ),")

if failures:
    print("\nFAILED anchors:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print("overlay applied")



# Dashboard exit IP must re-probe when VPN running state flips,
# otherwise turning VPN off keeps showing the node exit (Taiwan).
edit("lib/views/dashboard/widgets/current_outbound.dart",
     "  @override\n  void dispose() {\n    _probe.unwatch(routedOutbound);",
     "  @override\n  void didUpdateWidget(covariant ExitStatusContent oldWidget) {\n"
     "    super.didUpdateWidget(oldWidget);\n"
     "    if (oldWidget.running != widget.running) {\n"
     "      _probe.refresh(const [routedOutbound]);\n"
     "      for (final d in const [2, 5, 10, 20]) {\n"
     "        Future<void>.delayed(Duration(seconds: d), () {\n"
     "          if (mounted) _probe.refresh(const [routedOutbound]);\n"
     "        });\n"
     "      }\n"
     "    }\n"
     "  }\n\n"
     "  @override\n  void dispose() {\n    _probe.unwatch(routedOutbound);")


# PRE corner banner: upstream defaults APP_ENV to 'pre' when the
# build passes no --dart-define, so every self-signed iOS build
# carried the red prerelease ribbon. This build is the user's
# stable self-use package; default to stable (banner off). isPre
# has no other effect besides the banner and canCrashCore (dev).
edit("lib/bootstrap.dart",
     "      'APP_ENV',\n"
     "      defaultValue: 'pre',",
     "      'APP_ENV',\n"
     "      defaultValue: 'stable',")

# Bottom dock margin: the user's iOS 27 has no home indicator,
# but the system still reports a bottom safe-area inset, so
# following it verbatim left a blank band under the capsule.
# Capping at 8 fixed the band but broke corner harmony on the
# large-R screen (iPhone Air): side margin 21, bottom 8, the
# capsule corner no longer concentric with the screen corner.
# Match the side edge margin instead (21 on every side, pill
# radius 31, screen R ~55: 55-21=34, near-concentric), still
# capped by the reported inset so no indicator reserve returns
# where the system reports less. insetOf derives from the same
# margin, so page bottom padding stays in step and the last
# card scrolls fully clear.
edit("plugins/prism_ui/lib/navigation_dock.dart",
     "  static double _bottomMarginOf(BuildContext context) =>\n"
     "      math.max(_edgeMargin, MediaQuery.paddingOf(context).bottom);",
     "  static double _bottomMarginOf(BuildContext context) =>\n"
     "      math.min(_edgeMargin,\n"
     "          math.max(12, MediaQuery.paddingOf(context).bottom));")

# Dashboard card corner: 34 at a 16 page margin reads squarer
# than the large-R screen corner; 38 is near-concentric
# (screen R ~55 minus margin) without touching layout.
edit("lib/views/dashboard/style.dart",
     "  static const mobileCard = 34.0;",
     "  static const mobileCard = 38.0;")

if failures:
    print("\nFAILED anchors:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print("overlay applied (trailing edits checked)")
