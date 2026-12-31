import 'dart:async' show unawaited;
import 'package:fl_clash/core/ios_backend.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/material.dart' as m;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iOS replacement for the Android per-app access page, built with the
/// same widgets as upstream access.dart (Scaffold with AppBar search
/// and select-all action, ListItem.checkbox rows at 72 extent,
/// FloatingFootBar status bar) so the buttons are identical to the
/// official page. iOS cannot exclude individual apps without MDM:
/// checking an app writes its domains to excludedDomains (forced
/// DIRECT). The master switch keeps the selection stored but sends
/// no excluded domains to the tunnel while off. Routes/DNS/MTU/
/// kill-switch below are retained.
class IosAccessView extends StatefulWidget {
  const IosAccessView({super.key});
  @override
  State<IosAccessView> createState() => _IosAccessViewState();
}

class _IosAccessViewState extends State<IosAccessView> {
  String _routes = '';
  String _domains = '';
  String _dnsMode = 'fake-ip';
  int _mtu = 1400;
  bool _killSwitch = true;
  bool _enabled = true;
  bool _touched = false;
  bool _loaded = false;
  String _query = '';
  late final AppBarSearchState _searchState = AppBarSearchState(
    onSearch: (value) {
      if (mounted) setState(() => _query = value);
    },
  );

  @override
  void initState() { super.initState(); unawaited(_load()); }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final dnsMode = prefs.getString(IosTunnelSettings.dnsModeKey);
    final mtu = prefs.getInt(IosTunnelSettings.mtuKey);
    var domains = prefs.getString(IosTunnelSettings.excludedDomainsKey) ?? '';
    final touched = prefs.getBool(IosTunnelSettings.accessTouchedKey) ?? false;
    // Migration: an earlier build pre-checked every preset app. A
    // stored set exactly equal to the full preset with no recorded
    // user interaction is that preset, not a choice — clear it once.
    // Any real interaction (toggle, select-all, manual edit) sets
    // the marker, so a deliberate select-all survives.
    final stored = domains
        .split('\n').map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty).toSet();
    final preset = {for (final app in _apps) ...app.$2};
    var migrated = false;
    if (!touched && stored.length == preset.length &&
        stored.containsAll(preset)) {
      domains = '';
      migrated = true;
    }
    setState(() {
      _routes = prefs.getString(IosTunnelSettings.excludedRoutesKey) ?? '';
      _domains = domains;
      _dnsMode = const {'fake-ip','redir-host','off'}.contains(dnsMode) ? dnsMode! : 'fake-ip';
      _mtu = const {1280,1400,1500}.contains(mtu) ? mtu! : 1400;
      _killSwitch = prefs.getBool(IosTunnelSettings.killSwitchKey) ?? true;
      _enabled = prefs.getBool(IosTunnelSettings.accessEnabledKey) ?? true;
      _touched = touched || migrated;
      _loaded = true;
    });
    if (migrated) unawaited(_persist());
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(IosTunnelSettings.excludedRoutesKey, _routes);
    await prefs.setString(IosTunnelSettings.excludedDomainsKey, _domains);
    await prefs.setString(IosTunnelSettings.dnsModeKey, _dnsMode);
    await prefs.setInt(IosTunnelSettings.mtuKey, _mtu);
    await prefs.setBool(IosTunnelSettings.killSwitchKey, _killSwitch);
    await prefs.setBool(IosTunnelSettings.accessEnabledKey, _enabled);
    await prefs.setBool(IosTunnelSettings.accessTouchedKey, _touched);
  }

  bool _validRoute(String v) {
    final slash = v.lastIndexOf('/');
    final a = slash < 0 ? v : v.substring(0, slash);
    final v4 = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(a) &&
        a.split('.').every((e) => int.parse(e) <= 255);
    final v6 = a.contains(':') && RegExp(r'^[0-9A-Fa-f:]+$').hasMatch(a);
    if (!v4 && !v6) return false;
    if (slash < 0) return true;
    final pre = int.tryParse(v.substring(slash + 1));
    return pre != null && pre >= 0 && pre <= (v6 ? 128 : 32);
  }

  bool _validDomain(String v) => RegExp(
        r'^(\*\.)?([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)*[A-Za-z]{2,}$',
      ).hasMatch(v);

  String? _firstInvalid(String text, bool Function(String) valid) {
    for (final line in text.split(RegExp(r'[\n,]'))) {
      final v = line.trim();
      if (v.isNotEmpty && !valid(v)) return v;
    }
    return null;
  }

  /// Preset apps: (name, domains, brand color). The avatar is the
  /// brand color with the app's first character, replacing the
  /// identical placeholder glyph every row used to show.
  static const _apps = <(String, List<String>, int)>[
    ('微信', ['weixin.qq.com','wx.qq.com','wechat.com','qpic.cn'], 0xFF07C160),
    ('QQ', ['qq.com','qzone.qq.com','gtimg.cn'], 0xFF12B7F5),
    ('支付宝', ['alipay.com','alipayobjects.com','antgroup.com'], 0xFF1677FF),
    ('淘宝', ['taobao.com','tmall.com','alicdn.com','tbcdn.cn'], 0xFFFF5000),
    ('京东', ['jd.com','360buyimg.com','jdcloud.com'], 0xFFE1251B),
    ('哔哩哔哩', ['bilibili.com','bilivideo.com','hdslb.com','biliapi.net'], 0xFFFB7299),
    ('抖音', ['douyin.com','douyinvod.com','byteimg.com','snssdk.com'], 0xFF161823),
    ('网易云音乐', ['music.163.com','music.126.net','netease.com'], 0xFFEC4141),
    ('银行/支付', ['icbc.com.cn','ccb.com','abchina.com','boc.cn','bankcomm.com','cmbchina.com','unionpay.com'], 0xFF8C6A3F),
    ('美团', ['meituan.com','meituan.net','dianping.com'], 0xFFFFC300),
    ('拼多多', ['pinduoduo.com','yangkeduo.com','pddpic.com'], 0xFFE02E24),
    ('小红书', ['xiaohongshu.com','xhscdn.com'], 0xFFFF2442),
    ('微博', ['weibo.com','weibo.cn','sinaimg.cn'], 0xFFE6162D),
    ('高德/百度地图', ['amap.com','autonavi.com','baidu.com','bdstatic.com'], 0xFF2F7CF6),
    ('Apple 服务', ['apple.com','icloud.com','mzstatic.com'], 0xFF555555),
  ];

  Set<String> get _domainSet => _domains
      .split('\n').map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty).toSet();

  int get _selectedCount =>
      _apps.where((a) => a.$2.every(_domainSet.contains)).length;

  List<(String, List<String>, int)> get _visibleApps {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _apps;
    return [
      for (final app in _apps)
        if (app.$1.toLowerCase().contains(query) ||
            app.$2.any((domain) => domain.contains(query)))
          app,
    ];
  }

  void _toggleApp(List<String> domains, bool? on) {
    final set = _domainSet;
    if (on ?? false) { set.addAll(domains); } else { set.removeAll(domains); }
    setState(() { _domains = set.join('\n'); _touched = true; });
    unawaited(_persist());
  }

  /// Official select-all semantics: acts on the visible (searched)
  /// rows only, toggling between all-selected and none.
  void _toggleSelectAll() {
    final visible = _visibleApps;
    if (visible.isEmpty) return;
    final set = _domainSet;
    final allSelected =
        visible.every((app) => app.$2.every(set.contains));
    for (final app in visible) {
      if (allSelected) { set.removeAll(app.$2); } else { set.addAll(app.$2); }
    }
    setState(() { _domains = set.join('\n'); _touched = true; });
    unawaited(_persist());
  }

  Widget _avatar(String name, int colorValue) {
    final color = Color(colorValue);
    final foreground = color.computeLuminance() > 0.55
        ? const Color(0xFF1A1A1A)
        : const Color(0xFFFFFFFF);
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        name.substring(0, 1),
        style: TextStyle(
          color: foreground,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final visible = _visibleApps;
    final allVisibleSelected = visible.isNotEmpty &&
        visible.every((app) => app.$2.every(_domainSet.contains));
    final selectAllAction = _enabled
        ? IconButtonData(
            glyph: allVisibleSelected
                ? AppGlyphs.deselect
                : AppGlyphs.selectAll,
            tooltip: allVisibleSelected ? '取消全选' : '全选',
            onPressed: visible.isEmpty ? null : _toggleSelectAll,
          )
        : null;
    return Scaffold(
      title: '排除应用（iOS）',
      isLoading: !_loaded,
      searchState: _searchState,
      searchActions: [?selectAllAction],
      searchInBar: true,
      iconActions: [?selectAllAction],
      body: FloatingFootBar(
        bar: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 6),
          child: Row(
            spacing: 12,
            children: [
              GlyphIcon(AppGlyphs.appsList, size: 20,
                  color: colorScheme.onSurfaceVariant),
              Expanded(
                child: Text(
                  _enabled
                      ? '勾选强制直连。iOS 无 MDM 不能真按应用排除，按域名 DIRECT 实现，个别流量可能仍走代理。下次开启隧道生效。'
                      : '排除已关闭：勾选保留，但下次开启隧道不注入排除域名。',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote.of(context)
                      .copyWith(color: colorScheme.onSurface),
                ),
              ),
              if (_enabled)
                TonalChip(
                  label: '已选 $_selectedCount',
                  color: colorScheme.primary.opacity15,
                  foregroundColor: colorScheme.primary,
                )
              else
                TonalButton(
                  size: TonalButtonSize.compact,
                  label: '开启',
                  onPressed: () {
                    setState(() { _enabled = true; _touched = true; });
                    unawaited(_persist());
                  },
                ),
            ],
          ),
        ),
        body: ListView(
          padding: EdgeInsets.only(
            top: context.contentTopPadding,
            bottom: context.bottomInset,
          ),
          children: [
            ListItem.toggle(
              title: const Text('启用排除'),
              subtitle: const Text('关闭时勾选保留，不注入排除域名'),
              value: _enabled,
              onChanged: (v) {
                setState(() { _enabled = v; _touched = true; });
                unawaited(_persist());
              },
            ),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 24, 16, 24),
                child: Text('没有匹配的应用'),
              ),
            for (final (name, domains, color) in visible)
              SizedBox(
                height: 72,
                child: IgnorePointer(
                  ignoring: !_enabled,
                  child: Opacity(
                    opacity: _enabled ? 1 : 0.45,
                    child: ListItem.checkbox(
                      leading: _avatar(name, color),
                      title: Text(name,
                          style: const TextStyle(overflow: TextOverflow.ellipsis),
                          maxLines: 1),
                      subtitle: Text(domains.join('、'),
                          style: const TextStyle(overflow: TextOverflow.ellipsis),
                          maxLines: 1),
                      value: domains.every(_domainSet.contains),
                      onChanged: (v) => _toggleApp(domains, v),
                    ),
                  ),
                ),
              ),
            ListItem.toggle(
              title: const Text('全流量锁定（防泄漏）'),
              subtitle: const Text('填了排除路由时锁定让步'),
              value: _killSwitch,
              onChanged: (v) { setState(() => _killSwitch = v); unawaited(_persist()); },
            ),
            ListItem<String>.options(
              title: const Text('DNS 模式'),
              options: const ['fake-ip', 'redir-host', 'off'],
              value: _dnsMode,
              textBuilder: (v) => v,
              onChanged: (v) { setState(() => _dnsMode = v); unawaited(_persist()); },
            ),
            ListItem<int>.options(
              title: const Text('MTU'),
              options: const [1280, 1400, 1500],
              value: _mtu,
              textBuilder: (v) => '$v',
              onChanged: (v) { setState(() => _mtu = v); unawaited(_persist()); },
            ),
            ListItem.input(
              title: const Text('排除路由（CIDR）'),
              subtitle: Text(_routes.isEmpty ? '未填，逗号分隔' : _routes,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              dialogTitle: '排除路由（CIDR，逗号分隔）',
              value: _routes.replaceAll('\n', ','),
              validator: (v) {
                final bad = _firstInvalid(v ?? '', _validRoute);
                return bad == null ? null : '不合法：$bad';
              },
              onChanged: (v) {
                if (v == null) return;
                setState(() => _routes = v.split(',')
                    .map((e) => e.trim()).where((e) => e.isNotEmpty).join('\n'));
                unawaited(_persist());
              },
            ),
            ListItem.input(
              title: const Text('排除域名（手动）'),
              subtitle: Text(_domains.isEmpty ? '未填，逗号分隔' : _domains.replaceAll('\n', '、'),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              dialogTitle: '排除域名（逗号分隔）',
              value: _domains.replaceAll('\n', ','),
              validator: (v) {
                final bad = _firstInvalid(v ?? '', _validDomain);
                return bad == null ? null : '不合法：$bad';
              },
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _domains = v.split(',')
                      .map((e) => e.trim().toLowerCase())
                      .where((e) => e.isNotEmpty).join('\n');
                  _touched = true;
                });
                unawaited(_persist());
              },
            ),
            // Install identity: every CI build stamps IOS_BUILD (the
            // workflow run number, also CFBundleVersion). Sideload
            // caches keyed on the old fixed version/filename once
            // left a stale binary on device while the IPA already
            // carried new code; this row proves which build runs.
            const ListItem(
              title: Text('iOS 构建号'),
              subtitle: Text(
                '#${String.fromEnvironment('IOS_BUILD', defaultValue: 'dev')}',
              ),
            ),
          ],
        ),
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
