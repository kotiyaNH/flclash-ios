import 'dart:async' show Timer, unawaited;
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
  bool _killSwitch = false;
  bool _enabled = true;
  bool _touched = false;
  bool _loaded = false;
  String _query = '';
  String _coreMode = 'rule';
  bool _tunnelRunning = false;
  bool _modeKnown = false;
  bool _checking = false;
  String? _checkResult;
  String? _verdict;
  Timer? _statusTimer;
  Timer? _reapplyTimer;
  Set<String> _setCache = const {};
  late final AppBarSearchState _searchState = AppBarSearchState(
    onSearch: (value) {
      if (mounted) setState(() => _query = value);
    },
  );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // The dashboard polls engine status every 2s; this page used
    // to read it once on open, so it could keep showing
    // "not connected" while the dashboard showed running.
    // Poll at the same cadence while the page is alive.
    _statusTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_loadMode()),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _reapplyTimer?.cancel();
    super.dispose();
  }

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
    // Xianyu preset gained its image/API CDN domains; a selection
    // stored by an older build has only goofish/xianyu, which left
    // images on the proxy. Top it up once so the checkbox and the
    // injected set agree.
    if (stored.contains('goofish.com') &&
        !stored.contains('alicdn.com')) {
      domains = {...stored, 'alicdn.com', 'taobao.com', 'tbcdn.cn'}
          .join('\n');
      migrated = true;
    }
    setState(() {
      _routes = prefs.getString(IosTunnelSettings.excludedRoutesKey) ?? '';
      _domains = domains;
      _dnsMode = const {'fake-ip','redir-host','off'}.contains(dnsMode) ? dnsMode! : 'fake-ip';
      _mtu = const {1280,1400,1500}.contains(mtu) ? mtu! : 1400;
      _killSwitch = prefs.getBool(IosTunnelSettings.killSwitchKey) ?? false;
      _enabled = prefs.getBool(IosTunnelSettings.accessEnabledKey) ?? true;
      _touched = touched || migrated;
      _loaded = true;
    });
    if (migrated) unawaited(_persist());
    unawaited(_loadMode());
  }

  Future<void> _loadMode() async {
    final backend = iosCoreBackend;
    if (backend == null) return;
    try {
      final snapshot = await backend.modeSnapshot();
      if (!mounted) return;
      setState(() {
        _coreMode = snapshot.mode;
        _tunnelRunning = snapshot.running;
        _modeKnown = true;
      });
    } catch (_) {}
  }

  String get _modeLabel => switch (_coreMode) {
        'global' => '全局',
        'direct' => '直连',
        _ => '规则',
      };

  static const _countryNames = {
    'CN': '中国', 'HK': '香港', 'TW': '台湾', 'JP': '日本',
    'SG': '新加坡', 'US': '美国', 'KR': '韩国', 'GB': '英国',
    'DE': '德国', 'FR': '法国', 'NL': '荷兰', 'AU': '澳大利亚',
    'CA': '加拿大', 'IN': '印度', 'TH': '泰国', 'VN': '越南',
    'MY': '马来西亚', 'PH': '菲律宾', 'ID': '印度尼西亚',
    'RU': '俄罗斯', 'TR': '土耳其', 'AE': '阿联酋',
  };

  /// One-tap check: verdict first, evidence after. Direct mode, a
  /// stopped tunnel, or a China exit are always "not protected"; a
  /// failed probe is reported as unconfirmed, never as a pass.
  Future<void> _quickCheck() async {
    if (_checking) return;
    final backend = iosCoreBackend;
    if (backend == null) return;
    setState(() { _checking = true; _checkResult = '检测中…'; });
    try {
      final r = await backend.quickCheck()
          .timeout(const Duration(seconds: 10));
      if (!mounted) return;
      final modeLabel = switch (r.mode) {
        'global' => '全局',
        'direct' => '直连',
        _ => '规则',
      };
      final cc = r.countryCode;
      final exitLabel = r.exitIp == null
          ? '出口未测出'
          : '出口${cc == null ? '' : _countryNames[cc] ?? cc}';
      final dnsLabel = r.dnsFakeIp == true
          ? 'DNS 核心应答（fake-ip）'
          : _dnsMode == 'off'
              ? 'DNS 未接管，可能泄漏'
              : r.dnsError != null
                  ? 'DNS 未测出'
                  : 'DNS 模式 $_dnsMode';
      final String verdict;
      if (!r.running) {
        verdict = '未保护：隧道未开启，运营商可见访问网站';
      } else if (r.mode == 'direct') {
        verdict = '未保护：直连模式，网站流量直连、运营商可见（DNS 仍经核心解析，不走运营商）';
      } else if (cc == 'CN') {
        verdict = '未保护：出口为中国，流量未走节点';
      } else if (r.exitIp == null) {
        verdict = '无法确认：出口探测失败，未测出不算通过';
      } else if (_dnsMode == 'off') {
        verdict = '部分保护：$modeLabel模式，$exitLabel，但 DNS 未接管';
      } else {
        verdict = '已保护：$modeLabel模式，$exitLabel，$dnsLabel';
      }
      setState(() {
        _coreMode = r.mode;
        _tunnelRunning = r.running;
        _modeKnown = true;
        _verdict = verdict.split('：').first;
        _checkResult = '$verdict\n'
            '排除域名 ${_domainSet.length} 条'
            '${r.mode == 'rule' ? '（规则模式生效）' : '（当前模式不生效）'}'
            '，全流量锁定${_killSwitch ? '开' : '关'}\n'
            '当前连接：直连 ${r.directConns} 条，走节点 ${r.proxyConns} 条'
            '${r.connSample == null ? '' : '，如 ${r.connSample}'}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _verdict = '无法确认';
        _checkResult = '无法确认：检测超时或失败（$e）';
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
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
    // Settings are only read at tunnel start, so toggling exclusion
    // while running used to leave the old injection in the live
    // tunnel (closing exclusion changed nothing until a manual
    // restart). Debounce, then restart the tunnel with the new
    // settings so changes take effect immediately.
    if (_tunnelRunning) {
      _reapplyTimer?.cancel();
      _reapplyTimer = Timer(const Duration(milliseconds: 800), () {
        unawaited(iosCoreBackend?.reapplyTunnelSettings() ?? Future.value());
      });
    }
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
    ('快手', ['kuaishou.com','kwai.com','yximgs.com'], 0xFFFF4906),
    ('腾讯视频', ['v.qq.com','video.qq.com','gtimg.com'], 0xFFFF7A00),
    ('爱奇艺', ['iqiyi.com','iqiyipic.com'], 0xFF00BE06),
    ('优酷', ['youku.com','ykimg.com'], 0xFF00A8E8),
    ('QQ音乐', ['y.qq.com','music.qq.com','qqmusic.qq.com'], 0xFF31C27C),
    ('喜马拉雅', ['ximalaya.com','xmcdn.com'], 0xFFF86442),
    ('知乎', ['zhihu.com','zhimg.com'], 0xFF0066FF),
    ('今日头条', ['toutiao.com','toutiaoimg.com','bytecdn.cn'], 0xFFD81E06),
    ('饿了么', ['ele.me','elemecdn.com'], 0xFF0097FF),
    ('滴滴', ['didiglobal.com','xiaojukeji.com','didistatic.com'], 0xFFFF7D41),
    ('12306', ['12306.cn'], 0xFF2E7CD6),
    ('携程', ['ctrip.com','tripcdn.com'], 0xFF2577E3),
    ('飞猪', ['fliggy.com','alicdn.com'], 0xFFFFC900),
    ('闲鱼', ['goofish.com','xianyu.com','alicdn.com','taobao.com','tbcdn.cn'], 0xFFFFE60F),
    ('得物', ['dewu.com','poizon.com'], 0xFF00C2B8),
    ('唯品会', ['vip.com','vipstatic.com'], 0xFFE4007F),
    ('苏宁易购', ['suning.com','suning.cn'], 0xFFFF6600),
    ('小米商城', ['mi.com','xiaomi.com','mifile.cn'], 0xFFFF6900),
    ('华为/鸿蒙', ['huawei.com','hicloud.com','dbankcloud.com'], 0xFFCF0A2C),
    ('工商银行', ['icbc.com.cn','icbc-ltd.com'], 0xFFC7000B),
    ('建设银行', ['ccb.com','ccbcdn.com'], 0xFF005BAC),
    ('农业银行', ['abchina.com','abchina.com.cn'], 0xFF009174),
    ('中国银行', ['boc.cn','bankofchina.com'], 0xFFA71E32),
    ('招商银行', ['cmbchina.com','cmbimg.com'], 0xFFC7000B),
    ('交通银行', ['bankcomm.com'], 0xFF003DA5),
    ('邮储银行', ['psbc.com'], 0xFF007A3D),
    ('云闪付', ['unionpay.com','95516.com'], 0xFFE60012),
    ('学习强国', ['xuexi.cn'], 0xFFC80000),
    ('作业帮', ['zybang.com','zuoyebang.com'], 0xFF00B578),
    ('猿辅导', ['yuanfudao.com','yuantiku.com'], 0xFF00A0E9),
    ('有道', ['youdao.com','ydstatic.com'], 0xFFEE2C2C),
    ('WPS', ['wps.cn','wps.com','ksosoft.com'], 0xFFD32F2F),
    ('钉钉', ['dingtalk.com','dingtalkcloud.com'], 0xFF0089FF),
    ('飞书', ['feishu.cn','larksuite.com'], 0xFF3370FF),
    ('企业微信', ['work.weixin.qq.com','wecom.work'], 0xFF2E7CF6),
    ('百度网盘', ['pan.baidu.com','baidupcs.com'], 0xFF06A7FF),
    ('夸克', ['quark.cn','quark.com'], 0xFF6C5CE7),
    ('UC浏览器', ['uc.cn','ucweb.com'], 0xFFFF6A00),
    ('芒果TV', ['mgtv.com','hitv.com'], 0xFFFF5F00),
    ('虎牙', ['huya.com','huyaimg.com'], 0xFFFF9600),
    ('斗鱼', ['douyu.com','douyucdn.cn'], 0xFFFF5D23),
    ('Keep', ['gotokeep.com','keepcdn.com'], 0xFF24C789),
    ('哈啰', ['hello-inc.com','hellobike.com'], 0xFF00B4FF),
    ('菜鸟', ['cainiao.com','cainiaopost.com'], 0xFF0066FF),
    ('顺丰', ['sf-express.com','sfcdn.com'], 0xFF000000),
    ('中国移动', ['10086.cn','chinamobile.com'], 0xFF0085D0),
    ('中国联通', ['10010.com','chinaunicom.cn'], 0xFFE60012),
    ('中国电信', ['189.cn','chinatelecom.com.cn'], 0xFF004B8D),
  ];

  String _setKey = '\u0000';
  Set<String> get _domainSet {
    if (_setKey != _domains) {
      _setKey = _domains;
      _setCache = _domains.split('\n').map((e) => e.trim().toLowerCase())
          .where((e) => e.isNotEmpty).toSet();
    }
    return _setCache;
  }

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
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        name.substring(0, 1),
        style: TextStyle(
          color: foreground,
          fontSize: 17,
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
                      ? '勾选强制直连。iOS 无 MDM 不能真按应用排除，按域名 DIRECT 实现，个别流量可能仍走代理。改动自动重启隧道生效。'
                      : '排除已关闭：勾选保留，隧道已按无排除配置重启。',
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
        body: ListView.builder(
          padding: EdgeInsets.only(
            top: context.contentTopPadding,
            bottom: context.bottomInset,
          ),
          // No itemExtentBuilder: returning null for an index means
          // "past the end" to SliverVariedExtentList, which blanked
          // the whole page in build 49. Builder laziness plus the
          // cached domain set carry the performance fix.
          itemCount: (visible.isEmpty ? 1 : visible.length) + 8,
          itemBuilder: (context, index) {
            if (index == 0) {
              return
            ListItem.toggle(
              title: const Text('启用排除'),
              subtitle: const Text('关闭时勾选保留，不注入排除域名'),
              value: _enabled,
              onChanged: (v) {
                setState(() { _enabled = v; _touched = true; });
                unawaited(_persist());
              },
              );
            }
            if (index <= visible.length) {
              if (visible.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 24, 16, 24),
                  child: Text('没有匹配的应用'),
                );
              }
              final (name, domains, color) = visible[index - 1];
              return IgnorePointer(
                ignoring: !_enabled,
                child: ListItem.checkbox(
                  leading: _avatar(name, color),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(domains.first, maxLines: 1, overflow: TextOverflow.ellipsis),
                  value: domains.every(_domainSet.contains),
                  onChanged: (v) => _toggleApp(domains, v),
                ),
              );
            }
            switch (index - (visible.isEmpty ? 1 : visible.length)) {
              case 1:
                return ListItem.toggle(
              title: const Text('全流量锁定（防泄漏）'),
              subtitle: const Text('填了排除路由时锁定让步'),
              value: _killSwitch,
              onChanged: (v) { setState(() => _killSwitch = v); unawaited(_persist()); },
                );
              case 2:
                return ListItem<String>.options(
              title: const Text('DNS 模式'),
              options: const ['fake-ip', 'redir-host', 'off'],
              value: _dnsMode,
              textBuilder: (v) => v,
              onChanged: (v) { setState(() => _dnsMode = v); unawaited(_persist()); },
                );
              case 3:
                return ListItem<int>.options(
              title: const Text('MTU'),
              options: const [1280, 1400, 1500],
              value: _mtu,
              textBuilder: (v) => '$v',
              onChanged: (v) { setState(() => _mtu = v); unawaited(_persist()); },
                );
              case 4:
                return ListItem.input(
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
                );
              case 5:
                return ListItem.input(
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
                );
            // Install identity: every CI build stamps IOS_BUILD (the
            // workflow run number, also CFBundleVersion). Sideload
            // caches keyed on the old fixed version/filename once
            // left a stale binary on device while the IPA already
            // carried new code; this row proves which build runs.
              case 6:
                return const ListItem(
              title: Text('iOS 构建号'),
              subtitle: Text(
                '#${String.fromEnvironment('IOS_BUILD', defaultValue: 'dev')}',
              ),
                );
              case 7:
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.opacity15,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _verdict ??
                                    (_modeKnown
                                        ? (_tunnelRunning
                                            ? '隧道运行中'
                                            : '未保护')
                                        : '读取状态中'),
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                            ),
                            Text(
                              '生效状态',
                              style: TextStyle(
                                fontSize: 13,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        for (final (label, value) in [
                          (
                            '模式',
                            _modeKnown
                                ? '$_modeLabel'
                                    '${_tunnelRunning ? '（核心回读）' : '（未连接，下次开启生效）'}'
                                : '读取中',
                          ),
                          (
                            '排除域名',
                            '${_domainSet.length} 条'
                                '（${_enabled ? '已启用' : '已关闭，不注入'}）',
                          ),
                          ('DNS 模式', _dnsMode),
                          ('全流量锁定', _killSwitch ? '开' : '关'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 88,
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color:
                                          colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    value,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Text(
                          '排除、DNS、锁定在下次开启隧道时注入',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (_checkResult != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _checkResult!,
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TonalButton(
                          size: TonalButtonSize.bar,
                          label: _checking ? '检测中…' : '快速检测',
                          onPressed: () {
                            if (!_checking) unawaited(_quickCheck());
                          },
                        ),
                      ],
                    ),
                  ),
                );
              default:
                return const SizedBox.shrink();
            }
          },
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
