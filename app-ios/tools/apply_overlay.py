#!/usr/bin/env python3
"""Apply the iOS overlay to a fresh upstream FlClash checkout.

Run from the upstream root after copying overlay/ over it.
Every edit is anchored; a missing anchor fails loudly so an upstream
bump cannot silently produce a half-patched tree.
"""
import pathlib
import sys

root = pathlib.Path.cwd()
failures = []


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
     "              ? const Stream<Uri>.empty()\n"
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

if failures:
    print("\nFAILED anchors:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print("overlay applied")
