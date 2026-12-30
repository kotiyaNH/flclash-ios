import 'dart:async' show unawaited;
import 'package:fl_clash/core/ios_backend.dart';
import 'package:flutter/material.dart' as m;
import 'package:shared_preferences/shared_preferences.dart';

/// iOS replacement for the Android per-app access page.
/// iOS cannot exclude individual apps without MDM, so this page edits
/// the equivalent that does work: excluded routes (CIDR, bypass the
/// tunnel), excluded domains (forced DIRECT), DNS mode and MTU.
/// Changes apply on the next tunnel start.
class IosAccessView extends m.StatefulWidget {
  const IosAccessView({super.key});

  @override
  m.State<IosAccessView> createState() => _IosAccessViewState();
}

class _IosAccessViewState extends m.State<IosAccessView> {
  final _routes = m.TextEditingController();
  final _domains = m.TextEditingController();
  String _dnsMode = 'fake-ip';
  int _mtu = 1400;
  bool _killSwitch = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    // DropdownButtonFormField asserts its value is one of the items, so
    // a stored value outside the offered set (older build, manual edit)
    // falls back to the default instead of crashing the page.
    final dnsMode = prefs.getString(IosTunnelSettings.dnsModeKey);
    final mtu = prefs.getInt(IosTunnelSettings.mtuKey);
    setState(() {
      _routes.text = prefs.getString(IosTunnelSettings.excludedRoutesKey) ?? '';
      _domains.text =
          prefs.getString(IosTunnelSettings.excludedDomainsKey) ?? '';
      _dnsMode = const {'fake-ip', 'redir-host', 'off'}.contains(dnsMode)
          ? dnsMode!
          : 'fake-ip';
      _mtu = const {1280, 1400, 1500}.contains(mtu) ? mtu! : 1400;
      _killSwitch = prefs.getBool(IosTunnelSettings.killSwitchKey) ?? true;
      _loaded = true;
    });
  }

  /// First invalid line in [text] per [valid], null when all pass.
  /// Saving a malformed CIDR/domain used to succeed silently and
  /// then do nothing at tunnel start.
  String? _firstInvalid(String text, bool Function(String) valid) {
    for (final line in text.split('\n')) {
      final value = line.trim();
      if (value.isNotEmpty && !valid(value)) return value;
    }
    return null;
  }

  bool _validRoute(String value) {
    final slash = value.lastIndexOf('/');
    final address = slash < 0 ? value : value.substring(0, slash);
    final isV4 = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(address) &&
        address.split('.').every((part) => int.parse(part) <= 255);
    final isV6 = address.contains(':') &&
        RegExp(r'^[0-9A-Fa-f:]+$').hasMatch(address);
    if (!isV4 && !isV6) return false;
    if (slash < 0) return true;
    final prefix = int.tryParse(value.substring(slash + 1));
    return prefix != null && prefix >= 0 && prefix <= (isV6 ? 128 : 32);
  }

  bool _validDomain(String value) =>
      RegExp(
        r'^(\*\.)?([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)*[A-Za-z]{2,}$',
      ).hasMatch(value);

  Future<void> _save() async {
    final badRoute = _firstInvalid(_routes.text, _validRoute);
    final badDomain = _firstInvalid(_domains.text, _validDomain);
    if (badRoute != null || badDomain != null) {
      if (mounted) {
        m.ScaffoldMessenger.of(context).showSnackBar(
          m.SnackBar(
            content: m.Text(
              badRoute != null
                  ? '排除路由不合法：$badRoute（应为 CIDR，如 192.168.0.0/16）'
                  : '排除域名不合法：$badDomain（如 example.com）',
            ),
          ),
        );
      }
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(IosTunnelSettings.excludedRoutesKey, _routes.text);
    await prefs.setString(
      IosTunnelSettings.excludedDomainsKey,
      _domains.text,
    );
    await prefs.setString(IosTunnelSettings.dnsModeKey, _dnsMode);
    await prefs.setInt(IosTunnelSettings.mtuKey, _mtu);
    await prefs.setBool(IosTunnelSettings.killSwitchKey, _killSwitch);
    if (mounted) {
      m.ScaffoldMessenger.of(context).showSnackBar(
        const m.SnackBar(content: m.Text('已保存，下次开启隧道生效')),
      );
    }
  }

  @override
  void dispose() {
    _routes.dispose();
    _domains.dispose();
    super.dispose();
  }

  @override
  m.Widget build(m.BuildContext context) {
    return m.Scaffold(
      appBar: m.AppBar(title: const m.Text('排除与 DNS（iOS）')),
      body: !_loaded
          ? const m.Center(child: m.CircularProgressIndicator())
          : m.ListView(
              padding: const m.EdgeInsets.all(16),
              children: [
                const m.Text(
                  'iOS 没有 MDM 时不能按应用排除流量，这里是等价做法：'
                  '排除路由绕过隧道直连，排除域名强制走 DIRECT。',
                ),
                const m.SizedBox(height: 16),
                m.TextField(
                  controller: _routes,
                  maxLines: 4,
                  // Refresh the kill-switch conflict hint below as the
                  // excluded-routes text changes.
                  onChanged: (_) => setState(() {}),
                  decoration: const m.InputDecoration(
                    labelText: '排除路由（每行一个 CIDR，如 192.168.0.0/16）',
                    border: m.OutlineInputBorder(),
                  ),
                ),
                const m.SizedBox(height: 16),
                m.TextField(
                  controller: _domains,
                  maxLines: 4,
                  decoration: const m.InputDecoration(
                    labelText: '排除域名（每行一个，如 example.com）',
                    border: m.OutlineInputBorder(),
                  ),
                ),
                const m.SizedBox(height: 16),
                m.DropdownButtonFormField<String>(
                  initialValue: _dnsMode,
                  decoration: const m.InputDecoration(
                    labelText: 'DNS 模式',
                    border: m.OutlineInputBorder(),
                  ),
                  items: const [
                    m.DropdownMenuItem(
                      value: 'fake-ip',
                      child: m.Text('fake-ip（防泄漏，默认）'),
                    ),
                    m.DropdownMenuItem(
                      value: 'redir-host',
                      child: m.Text('redir-host'),
                    ),
                    m.DropdownMenuItem(
                      value: 'off',
                      child: m.Text('off（不覆盖订阅 DNS）'),
                    ),
                  ],
                  onChanged: (v) => setState(() => _dnsMode = v ?? 'fake-ip'),
                ),
                const m.SizedBox(height: 16),
                m.DropdownButtonFormField<int>(
                  initialValue: _mtu,
                  decoration: const m.InputDecoration(
                    labelText: 'MTU',
                    border: m.OutlineInputBorder(),
                  ),
                  items: const [
                    m.DropdownMenuItem(value: 1280, child: m.Text('1280')),
                    m.DropdownMenuItem(value: 1400, child: m.Text('1400（默认）')),
                    m.DropdownMenuItem(value: 1500, child: m.Text('1500')),
                  ],
                  onChanged: (v) => setState(() => _mtu = v ?? 1400),
                ),
                const m.SizedBox(height: 16),
                m.SwitchListTile(
                  contentPadding: m.EdgeInsets.zero,
                  title: const m.Text('全流量锁定（防泄漏，默认开）'),
                  subtitle: const m.Text(
                    '连接中、重连和切换网络时，系统丢弃隧道外流量，'
                    '不让它直连泄漏；手动断开后恢复直连。'
                    '局域网（隔空投送/隔空播放等）、推送和蜂窝服务'
                    '仍走系统直连，保证可用。'
                    '注意：锁定开启时系统会忽略排除路由，两者只能选一——'
                    '填了排除路由时本次启动优先排除路由、锁定不生效，'
                    '清空排除路由后锁定自动恢复。排除域名不受影响。',
                  ),
                  value: _killSwitch,
                  onChanged: (v) => setState(() => _killSwitch = v),
                ),
                if (_killSwitch && _routes.text.trim().isNotEmpty)
                  const m.Text(
                    '当前已填排除路由：保存后下次开启隧道将优先排除路由，'
                    '全流量锁定不生效。',
                  ),
                const m.SizedBox(height: 24),
                m.FilledButton(onPressed: _save, child: const m.Text('保存')),
              ],
            ),
    );
  }
}

/// Plain-text fallback editor for iOS, where the CodeForge/Rust editor
/// core is not in the package. EditorPage (patched by apply_overlay.py)
/// drives it with the same load/save/dirty contract as the real editor;
/// there is no syntax highlighting, find, or schema completion, and very
/// large files will scroll slowly, but viewing and editing config,
/// script, provider and override text works instead of a dead end.
class IosPlainTextEditor extends m.StatelessWidget {
  const IosPlainTextEditor({
    super.key,
    required this.controller,
    required this.readOnly,
  });

  /// Null while the document is still loading.
  final m.TextEditingController? controller;
  final bool readOnly;

  @override
  m.Widget build(m.BuildContext context) {
    final controller = this.controller;
    if (controller == null) {
      return const m.Center(child: m.CircularProgressIndicator());
    }
    final large = controller.text.length > 512 * 1024;
    return m.Column(
      children: [
        if (large)
          const m.Padding(
            padding: m.EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: m.Text('文件较大，纯文本编辑可能卡顿，请谨慎修改。'),
          ),
        m.Expanded(
          child: m.TextField(
            controller: controller,
            readOnly: readOnly,
            expands: true,
            maxLines: null,
            minLines: null,
            keyboardType: m.TextInputType.multiline,
            textInputAction: m.TextInputAction.newline,
            autocorrect: false,
            enableSuggestions: false,
            smartDashesType: m.SmartDashesType.disabled,
            smartQuotesType: m.SmartQuotesType.disabled,
            style: const m.TextStyle(fontFamily: 'Menlo', fontSize: 13),
            decoration: const m.InputDecoration(
              border: m.InputBorder.none,
              contentPadding: m.EdgeInsets.all(16),
            ),
          ),
        ),
      ],
    );
  }
}

/// Explicit unsupported page for features with no iOS equivalent.
/// Entries that would otherwise open a working-looking page whose
/// actions silently do nothing (MITM, Tailscale, on-demand rules,
/// desktop TUN options) land here instead, with the reason and the
/// closest working alternative.
class IosUnsupportedView extends m.StatelessWidget {
  const IosUnsupportedView({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  m.Widget build(m.BuildContext context) {
    return m.Scaffold(
      appBar: m.AppBar(title: m.Text(title)),
      body: m.ListView(
        padding: const m.EdgeInsets.all(16),
        children: [
          m.Text(
            'iOS 不支持此功能',
            style: m.Theme.of(context).textTheme.titleMedium,
          ),
          const m.SizedBox(height: 8),
          m.Text(message),
        ],
      ),
    );
  }
}
