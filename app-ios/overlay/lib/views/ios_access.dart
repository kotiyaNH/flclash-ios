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

  static const _apps = <(String, List<String>)>[
    ('微信', ['weixin.qq.com', 'wx.qq.com', 'wechat.com', 'qpic.cn']),
    ('QQ', ['qq.com', 'qzone.qq.com', 'gtimg.cn']),
    ('支付宝', ['alipay.com', 'alipayobjects.com', 'antgroup.com']),
    ('淘宝', ['taobao.com', 'tmall.com', 'alicdn.com', 'tbcdn.cn']),
    ('京东', ['jd.com', '360buyimg.com', 'jdcloud.com']),
    ('哔哩哔哩', ['bilibili.com', 'bilivideo.com', 'hdslb.com', 'biliapi.net']),
    ('抖音', ['douyin.com', 'douyinvod.com', 'byteimg.com', 'snssdk.com']),
    ('网易云音乐', ['music.163.com', 'music.126.net', 'netease.com']),
    ('银行/支付', ['icbc.com.cn', 'ccb.com', 'abchina.com', 'boc.cn', 'bankcomm.com', 'cmbchina.com', 'unionpay.com']),
    ('美团', ['meituan.com', 'meituan.net', 'dianping.com']),
    ('拼多多', ['pinduoduo.com', 'yangkeduo.com', 'pddpic.com']),
    ('小红书', ['xiaohongshu.com', 'xhscdn.com']),
    ('微博', ['weibo.com', 'weibo.cn', 'sinaimg.cn']),
    ('高德/百度地图', ['amap.com', 'autonavi.com', 'baidu.com', 'bdstatic.com']),
    ('Apple 服务', ['apple.com', 'icloud.com', 'mzstatic.com']),
  ];

  Set<String> get _domainSet => _domains.text
      .split('\n')
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toSet();

  Future<void> _toggleApp(List<String> domains, bool on) async {
    final set = _domainSet;
    if (on) {
      set.addAll(domains);
    } else {
      set.removeAll(domains);
    }
    setState(() => _domains.text = set.join('\n'));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(IosTunnelSettings.excludedDomainsKey, _domains.text);
  }

  m.Widget _row(String title, String subtitle, bool checked, void Function(bool) onChanged) {
    return m.GestureDetector(
      behavior: m.HitTestBehavior.opaque,
      onTap: () => onChanged(!checked),
      child: m.Padding(
        padding: const m.EdgeInsets.symmetric(vertical: 12),
        child: m.Row(
          children: [
            m.Icon(
              checked ? m.Icons.check_box : m.Icons.check_box_outline_blank,
              color: checked ? m.Theme.of(context).colorScheme.primary : null,
            ),
            const m.SizedBox(width: 12),
            m.Expanded(
              child: m.Column(
                crossAxisAlignment: m.CrossAxisAlignment.start,
                children: [
                  m.Text(title, style: const m.TextStyle(fontSize: 16)),
                  m.Text(subtitle, style: const m.TextStyle(fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  m.Widget build(m.BuildContext context) {
    // NOTE: no TextField/Dropdown/Switch here — under PrismApp (no
    // MaterialApp ancestor) those render as a grey error block.
    return m.Scaffold(
      appBar: m.AppBar(title: const m.Text('排除应用（iOS）')),
      body: !_loaded
          ? const m.Center(child: m.CircularProgressIndicator())
          : m.ListView(
              padding: const m.EdgeInsets.all(16),
              children: [
                const m.Text(
                  '勾选的应用强制直连（不走代理）。iOS 没有 MDM 时系统不允许真按应用排除，'
                  '这里按应用常用域名强制 DIRECT 实现等价效果，个别流量可能仍走代理。'
                  '改动下次开启隧道生效。',
                ),
                const m.SizedBox(height: 8),
                for (final (name, domains) in _apps)
                  _row(
                    name,
                    domains.join('、'),
                    domains.every(_domainSet.contains),
                    (on) => unawaited(_toggleApp(domains, on)),
                  ),
                const m.Divider(),
                _row('全流量锁定（防泄漏）', '连接中丢弃隧道外流量；填了排除路由时锁定让步', _killSwitch,
                    (v) => setState(() => _killSwitch = v)),
                _row('DNS: fake-ip（防泄漏）', '点按切换 fake-ip / redir-host / off，当前 $_dnsMode', _dnsMode == 'fake-ip',
                    (_) => setState(() => _dnsMode = switch (_dnsMode) {
                          'fake-ip' => 'redir-host',
                          'redir-host' => 'off',
                          _ => 'fake-ip',
                        })),
                _row('MTU $_mtu', '点按切换 1280 / 1400 / 1500', _mtu == 1400,
                    (_) => setState(() => _mtu = switch (_mtu) { 1280 => 1400, 1400 => 1500, _ => 1280 })),
                const m.SizedBox(height: 16),
                m.GestureDetector(
                  onTap: _save,
                  child: m.Container(
                    padding: const m.EdgeInsets.symmetric(vertical: 14),
                    alignment: m.Alignment.center,
                    decoration: m.BoxDecoration(
                      color: m.Theme.of(context).colorScheme.primary,
                      borderRadius: m.BorderRadius.circular(12),
                    ),
                    child: const m.Text('保存设置', style: m.TextStyle(color: m.Colors.white, fontSize: 16)),
                  ),
                ),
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
