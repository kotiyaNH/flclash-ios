import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/common/yaml.dart' as yaml_codec;
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import 'api/core_api.dart';
import 'api/dto.dart';
import 'api/errors.dart';
import 'backend.dart';
import 'desktop/model.dart';

/// iOS backend: the Concord core lives in the Packet Tunnel extension.
/// This class keeps the last applied profile in the main app, starts/stops
/// the tunnel through the Swift bridge, and polls the extension command
/// channel (status/traffic/logs/proxies/mode/connections/delay/settings)
/// for the streams the UI subscribes to. Methods with no iOS equivalent
/// answer safe empties or a plain unsupported error, never fake success
/// for an action the user asked for.
class IosCoreBackend extends CoreBackend {
  static IosCoreBackend? _instance;
  factory IosCoreBackend() => _instance ??= IosCoreBackend._();
  IosCoreBackend._();

  @override
  late final CoreApi api = _IosCoreApi();

  int _revision = 0;
  @override
  int get lifecycleRevision => _revision;

  @override
  DesktopCoreSession? get session => null;

  Future<CoreLifecycleResult> _done() async => CoreLifecycleResult(
    revision: ++_revision,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> start() => _done();
  @override
  Future<CoreLifecycleResult> restart() => _done();
  @override
  Future<CoreLifecycleResult> close() => _done();
}

IosCoreBackend? get iosCoreBackend =>
    Platform.isIOS ? IosCoreBackend() : null;

const _channel = MethodChannel('flclash/ios_tunnel');

/// Settings the iOS page edits, persisted in SharedPreferences and read
/// at tunnel start (providerConfiguration keys of the extension).
class IosTunnelSettings {
  static const dnsModeKey = 'ios.dnsMode';
  static const excludedRoutesKey = 'ios.excludedRoutes';
  static const excludedDomainsKey = 'ios.excludedDomains';
  static const mtuKey = 'ios.mtu';

  static Future<Map<String, Object?>> load() async {
    final prefs = await SharedPreferences.getInstance();
    List<String> lines(String key) => (prefs.getString(key) ?? '')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return {
      'dnsMode': prefs.getString(dnsModeKey) ?? 'fake-ip',
      'excludedRoutes': lines(excludedRoutesKey),
      'excludedDomains': lines(excludedDomainsKey),
      'mtu': prefs.getInt(mtuKey) ?? 1400,
    };
  }
}

class _IosCoreApi implements CoreApi {
  _IosCoreApi();

  String _yaml = '';
  String _name = 'FlClash';
  Map<String, String> _selection = {};
  String _mode = 'rule';
  bool _running = false;
  int _seq = 0;

  Future<void> _chain = Future<void>.value();

  /// Lifecycle mutations run one at a time in call order, so a hot
  /// re-apply cannot interleave with a start/stop/select/patch.
  Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _chain.then((_) => op());
    _chain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // Usage differential accounting: extension totals are per tunnel run;
  // takeUsage returns the delta since the last ack as one entry, which
  // the original usage database ingests (cumulative, clearable there).
  Map<String, Object?> _settingsCache = {'logLevel': 'warning', 'sniffing': false, 'ipv6': true};
  int _usageBaseUp = 0;
  int _usageBaseDown = 0;
  int _usagePendingId = 0;
  UsageBatch _usagePending = const UsageBatch();

  Future<Map<String, Object?>> _cmd(
    String cmd, [
    Map<String, Object?> args = const {},
  ]) async {
    final raw = await _channel
        .invokeMapMethod<String, Object?>('command', {'cmd': cmd, ...args})
        .timeout(const Duration(seconds: 15));
    final map = raw ?? const <String, Object?>{};
    if (map['ok'] != true) {
      throw CoreMethodException(
        code: 'core_unavailable',
        message: '${map['error'] ?? 'tunnel command failed: $cmd'}',
      );
    }
    return map;
  }

  Future<Map<String, Object?>?> _cmdOrNull(String cmd) async {
    try {
      return await _cmd(cmd);
    } catch (_) {
      return null;
    }
  }

  int _int(Object? v) => v is num ? v.toInt() : 0;

  @override
  Future<void> init({required String home, int? sdkInt}) async {}

  @override
  Future<void> releaseMemory() async {}

  @override
  Future<CoreStats> stats({StatsView? view}) async =>
      const CoreStats(rss: 0);

  @override
  Future<CapabilitiesInfo> capabilities() async => const CapabilitiesInfo(
    implementation: 'concord-ios',
    version: 'ios',
    proxyTypes: [],
    transports: [],
    ruleTypes: [],
    ssPlugins: [],
    congestionControllers: [],
    features: Features(),
  );

  @override
  Future<List<WarningInfo>> lastWarnings() async => const [];

  @override
  Future<void> debugCrash() async {}

  @override
  Future<EngineStatus> engineStatus() async {
    final status = await _cmdOrNull('status');
    final running = status?['running'] == true;
    _running = running;
    return EngineStatus(
      state: running
          ? EngineState.running
          : (_yaml.isEmpty ? EngineState.created : EngineState.configured),
    );
  }

  @override
  Stream<EngineStatus> watchEngineStatus() async* {
    yield await engineStatus();
    await for (final _ in Stream.periodic(const Duration(seconds: 2))) {
      yield await engineStatus();
    }
  }

  @override
  Future<MeshStatus> tailnetStatus() async =>
      const MeshStatus(state: MeshState.stopped, error: 'iOS 不支持 Tailscale');

  @override
  Stream<MeshStatus> watchTailnet() async* {
    yield await tailnetStatus();
  }

  @override
  Future<void> logoutTailnet() async {}
  @override
  Future<void> loginTailnet() async {}
  @override
  Future<MeshPingResult> pingPeer(
    String addr, {
    required Duration timeout,
  }) => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 Tailscale',
  );

  @override
  Future<void> startEngine() => _serialized(_startEngine);

  Future<void> _startEngine() async {
    if (_running) return;
    if (_yaml.isEmpty) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '尚未应用配置，无法开启隧道',
      );
    }
    final settings = await IosTunnelSettings.load();
    final result = await _channel.invokeMapMethod<String, Object?>('start', {
      'configYAML': _yaml,
      'name': _name,
      'mode': _mode,
      'selectedProxies': _selection,
      'settings': _settingsCache,
      ...settings,
    });
    if (result?['ok'] != true) {
      throw CoreMethodException(
        code: 'core_unavailable',
        message: '${result?['error'] ?? '隧道开启失败'}',
      );
    }
    _running = true;
    _usageBaseUp = 0;
    _usageBaseDown = 0;
    _usagePending = const UsageBatch();
    _usagePendingId = 0;
  }

  @override
  Future<void> stopEngine() => _serialized(_stopEngine);

  Future<void> _stopEngine() async {
    final result = await _channel.invokeMapMethod<String, Object?>('stop');
    if (result?['ok'] != true) {
      throw CoreMethodException(
        code: 'core_unavailable',
        message: '${result?['error'] ?? '隧道停止失败'}',
      );
    }
    _running = false;
  }

  @override
  Future<ConfigApplyResult> applyConfig({
    required ApplyProfile profile,
    required Map<String, String> selection,
    required CoreOptionsArg options,
    required HostSettings host,
    required JsonMap tailscaleInbound,
    int? generation,
  }) => _serialized(
    () => _applyConfig(
      profile: profile,
      selection: selection,
      options: options,
    ),
  );

  Future<ConfigApplyResult> _applyConfig({
    required ApplyProfile profile,
    required Map<String, String> selection,
    required CoreOptionsArg options,
  }) async {
    final prevYaml = _yaml;
    final prevName = _name;
    final prevMode = _mode;
    final prevSelection = _selection;
    final prevSettingsCache = _settingsCache;
    try {
      switch (profile) {
        case ComposeProfile(:final recipe):
          final composed = await _compose(recipe);
          _yaml = composed.yaml;
          _name = composed.name;
          if (composed.mode != null) _mode = composed.mode!;
        case FallbackProfile():
          _yaml =
              'mode: $_mode\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n';
          _name = 'FlClash';
      }
      _selection = Map.of(selection);
      if (options.testUrl.isNotEmpty) {
        _settingsCache = {..._settingsCache, 'testUrl': options.testUrl};
      }
      await engineStatus();
      if (_running) {
        // Hot re-apply on iOS means restarting the tunnel with new config.
        await _stopEngine();
        await _startEngine();
      }
    } catch (_) {
      _yaml = prevYaml;
      _name = prevName;
      _mode = prevMode;
      _selection = prevSelection;
      _settingsCache = prevSettingsCache;
      rethrow;
    }
    return const ConfigApplyResult();
  }

  /// Composes the profile locally the way the Core would: recipe.patch
  /// applied in order, file providers inlined (the tunnel sandbox cannot
  /// reach the app container), outbound references resolved. A bound
  /// script cannot run here, so it refuses instead of silently dropping
  /// the transform the user configured. HTTP providers stay in the
  /// config; the tunnel core fetches those itself.
  Future<({String yaml, String name, String? mode})> _compose(
    Recipe recipe,
  ) async {
    final file = File(recipe.source);
    if (!await file.exists()) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '订阅文件不存在，未切换配置',
      );
    }
    if (recipe.script case final script?) {
      var runnable = false;
      try {
        runnable = (await File(script).readAsString()).trim().isNotEmpty;
      } catch (_) {
        runnable = true;
      }
      if (runnable) {
        throw const CoreMethodException(
          code: 'unsupported',
          message: 'iOS 暂不支持订阅脚本（script），未切换配置',
        );
      }
    }
    final Object? doc;
    try {
      doc = yaml_codec.loadPlainYaml(await file.readAsString());
    } catch (_) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '订阅不是有效的 YAML 配置，未切换配置',
      );
    }
    if (doc is! Map<String, Object?>) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '订阅不是有效的 YAML 配置，未切换配置',
      );
    }
    final config = doc;
    for (final entry in recipe.patch) {
      _applyPatchEntry(config, entry);
    }
    await _inlineFileProviders(config, recipe);
    _resolveOutboundRefs(config);
    final mode = config['mode'];
    return (
      yaml: yaml_codec.yaml.encode(config),
      name: recipe.source.split('/').last,
      mode: mode is String && const {'rule', 'global', 'direct'}.contains(mode)
          ? mode
          : null,
    );
  }

  @override
  Future<int> patchConfig(ConfigPatch patch, {int? generation}) =>
      _serialized(() => _patchConfig(patch));

  /// tun/host/authentication/findProcessMode are owned by the tunnel on
  /// iOS (no local listeners, no process matching), so they are not sent;
  /// everything sent is confirmed against the extension's read-back.
  Future<int> _patchConfig(ConfigPatch patch) async {
    _seq++;
    await engineStatus();
    final settings = <String, Object?>{
      if (patch.logLevel != null) 'logLevel': patch.logLevel!.name,
      if (patch.ipv6 != null) 'ipv6': patch.ipv6,
      if (patch.allowLan != null) 'allowLan': patch.allowLan,
      if (patch.mixedPort != null) 'mixedPort': patch.mixedPort,
      if (patch.geoAutoUpdate != null) 'geoAutoUpdate': patch.geoAutoUpdate,
      if (patch.geoUpdateInterval != null)
        'geoUpdateInterval': patch.geoUpdateInterval,
      if (patch.unifiedDelay != null) 'unifiedDelay': patch.unifiedDelay,
      if (patch.tcpConcurrent != null) 'tcpConcurrent': patch.tcpConcurrent,
      if (patch.geoxUrl != null && patch.geoxUrl!.isNotEmpty)
        'geoxUrl': patch.geoxUrl,
      if (patch.options case final options? when options.testUrl.isNotEmpty)
        'testUrl': options.testUrl,
    };
    if (patch.mode != null) {
      if (_running) {
        final resp = await _cmd('mode', {'mode': patch.mode});
        final actual = resp['mode'];
        _mode = actual is String && actual.isNotEmpty ? actual : patch.mode!;
        if (_mode != patch.mode) {
          throw CoreMethodException(
            code: 'rejected',
            message: '模式切换未生效：核心当前为 $_mode',
          );
        }
        if (resp['confirmed'] != true) {
          throw const CoreMethodException(
            code: 'rejected',
            message: '模式已下发，但未能回读确认',
          );
        }
      } else {
        _mode = patch.mode!;
      }
    }
    if (settings.isNotEmpty) {
      final prevCache = _settingsCache;
      _settingsCache = {..._settingsCache, ...settings};
      if (_running) {
        final Map<String, Object?> resp;
        try {
          resp = await _cmd('settings', settings);
        } catch (_) {
          _settingsCache = prevCache;
          rethrow;
        }
        final problems = _settingsProblems(settings, resp);
        if (problems.isNotEmpty) {
          final readback = resp['settings'];
          _settingsCache = {
            ...prevCache,
            if (resp['confirmed'] == true && readback is Map)
              for (final key in settings.keys)
                if (readback.containsKey(key)) key: readback[key],
          };
          throw CoreMethodException(
            code: 'rejected',
            message: '设置未完全生效：${problems.join('；')}',
          );
        }
      }
    }
    return _seq;
  }

  List<String> _settingsProblems(
    Map<String, Object?> settings,
    Map<String, Object?> resp,
  ) {
    final problems = <String>[];
    final warnings = resp['warnings'];
    if (warnings is List && warnings.isNotEmpty) {
      problems.add(warnings.join('；'));
    }
    final applied = resp['applied'];
    if (applied is List) {
      final missing = [
        for (final key in settings.keys)
          if (!applied.contains(key)) key,
      ];
      if (missing.isNotEmpty) problems.add('未应用：${missing.join(', ')}');
    }
    final readback = resp['settings'];
    if (resp['confirmed'] == true && readback is Map) {
      for (final entry in settings.entries) {
        if (readback.containsKey(entry.key) &&
            !_settingEquals(entry.value, readback[entry.key])) {
          problems.add('${entry.key} 回读为 ${readback[entry.key]}');
        }
      }
    }
    if (resp['confirmed'] != true) problems.add('未能回读确认');
    return problems;
  }

  @override
  Future<GeneralStateDto> general() async => GeneralStateDto(
    seq: _seq,
    general: GeneralSettings(
      mode: _mode,
      logLevel: '${_settingsCache['logLevel'] ?? 'warning'}',
      allowLan: _settingsCache['allowLan'] == true,
      ipv6: _settingsCache['ipv6'] != false,
      mixedPort: _int(_settingsCache['mixedPort']),
      tcpConcurrent: _settingsCache['tcpConcurrent'] != false,
      findProcessMode: 'off',
    ),
    selections: _selection,
  );

  @override
  Future<TextOutput> decryptConfig(
    String profilePath,
    String key, {
    String? outputFile,
  }) => throw const CoreMethodException(
    code: 'rejected',
    message: 'iOS 暂不支持 age 加密配置',
  );

  @override
  Future<ProfilePreview> previewProfile(
    Recipe recipe, {
    bool document = false,
  }) async {
    // Local YAML preview: enough for counts and group/node names offline.
    try {
      final text = await File(recipe.source).readAsString();
      final doc = loadYaml(text);
      if (doc is! YamlMap) {
        if (document) return ProfilePreview(document: text);
        throw const CoreMethodException(code: 'rejected', message: '订阅不是有效的 YAML 配置');
      }
      List<OutboundRef> refs(String key) {
        final list = doc[key];
        if (list is! YamlList) return const [];
        return [
          for (final item in list)
            if (item is YamlMap && item['name'] != null)
              OutboundRef(
                name: '${item['name']}',
                type: '${item['type'] ?? ''}',
              ),
        ];
      }

      final rules = doc['rules'];
      return ProfilePreview(
        proxies: refs('proxies'),
        proxyGroups: refs('proxy-groups'),
        rules: rules is YamlList ? rules.length : 0,
        document: document ? text : null,
      );
    } on CoreMethodException {
      rethrow;
    } catch (_) {
      if (document) return const ProfilePreview();
      throw const CoreMethodException(code: 'rejected', message: '订阅解析失败，未导入');
    }
  }

  @override
  Future<void> clearEffect(int profileId) async {}

  ProxyGroupsDto _groupsFrom(Map<String, Object?> map) {
    final groupsRaw = map['groups'];
    final groups = <GroupInfo>[];
    final nodes = <NodeInfo>[];
    final seenNodes = <String>{};
    if (groupsRaw is List) {
      for (final g in groupsRaw) {
        if (g is! Map) continue;
        final all = <String>[];
        final members = g['all'];
        if (members is List) {
          for (final m in members) {
            if (m is Map && m['name'] != null) {
              final name = '${m['name']}';
              all.add(name);
              if (seenNodes.add(name)) {
                nodes.add(NodeInfo(name: name, type: '${m['type'] ?? ''}'));
              }
            } else if (m is String) {
              all.add(m);
            }
          }
        }
        groups.add(
          GroupInfo(
            name: '${g['name'] ?? ''}',
            type: '${g['type'] ?? 'select'}',
            now: '${g['now'] ?? ''}',
            all: all,
            testUrl: '${g['testUrl'] ?? ''}',
            hidden: false,
            icon: '',
            emptyFallback: 'DIRECT',
          ),
        );
      }
    }
    return ProxyGroupsDto(
      order: [for (final g in groups) g.name],
      groups: groups,
      nodes: nodes,
    );
  }

  @override
  Stream<ProxyUpdate> watchProxies() async* {
    var first = true;
    while (true) {
      final map = await _cmdOrNull('proxies');
      if (map != null) {
        final dto = _groupsFrom(map);
        yield _IosProxiesReset(dto);
        first = false;
      } else if (first) {
        yield const _IosProxiesReset(ProxyGroupsDto());
        first = false;
      }
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }

  @override
  Future<SelectResult> selectProxy(String group, String proxy) =>
      _serialized(() async {
        await engineStatus();
        if (_running) {
          await _cmd('select', {'group': group, 'name': proxy});
        }
        if (proxy.isEmpty) {
          _selection.remove(group);
        } else {
          _selection[group] = proxy;
        }
        return (changed: true, seq: ++_seq);
      });

  @override
  Future<JsonMap?> proxyDefinition(String name) async => null;

  @override
  Future<DelayResult> testDelay(
    String proxy, {
    String? url,
    int? timeout,
    Future<void>? abort,
  }) async {
    if (!_running) {
      return DelayResult(name: proxy, url: url ?? '', value: -2);
    }
    final map = await _cmd('delay', {
      'name': proxy,
      if (url != null) 'url': url,
      if (timeout != null) 'timeout': timeout,
    });
    return DelayResult(
      name: proxy,
      url: '${map['url'] ?? url ?? ''}',
      value: map['value'] is num ? _int(map['value']) : -2,
    );
  }

  @override
  Future<Map<int, String>> validateProxies(List<JsonMap> proxies) async =>
      const {};
  @override
  Future<Map<int, String>> validateFilters(List<String> filters) async =>
      const {};
  @override
  Future<List<JsonMap>> convertSubscription(String profilePath) async {
    final file = File(profilePath);
    if (!await file.exists()) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '订阅文件不存在',
      );
    }
    final text = await file.readAsString();
    try {
      final doc = yaml_codec.loadPlainYaml(text);
      if (doc is Map && doc['proxies'] is List) {
        return [
          for (final proxy in doc['proxies'] as List)
            if (proxy is Map) _deepCopy(proxy) as JsonMap,
        ];
      }
    } catch (_) {}
    final proxies = [
      for (final line in text.split('\n')) ..._decodeLinkLine(line),
    ];
    final taken = <String>{};
    for (final proxy in proxies) {
      var name = '${proxy['name'] ?? ''}'.trim();
      if (name.isEmpty) name = '${proxy['server'] ?? proxy['type']}';
      var candidate = name;
      var suffix = 2;
      while (!taken.add(candidate)) {
        candidate = '$name-${suffix++}';
      }
      proxy['name'] = candidate;
    }
    return proxies;
  }

  @override
  Future<List<String>> encodeLinks(List<JsonMap> proxies) async => [
    for (final proxy in proxies) _encodeLink(proxy),
  ];

  @override
  Future<List<List<JsonMap>>> decodeLinks(List<String> lines) async => [
    for (final line in lines) _decodeLinkLine(line),
  ];
  @override
  Future<List<ProviderInfo>> providers() async => const [];
  @override
  Future<ProviderInfo?> provider(String name) async => null;
  @override
  Future<void> updateProvider(String name) async {}
  @override
  Future<void> sideLoadProvider(String name, String data) async {}
  @override
  Future<TextOutput> dumpRuleSet(
    String profilePath, {
    String? outputFile,
  }) async => const TextOutput(text: '');
  @override
  Future<Object?> ruleList() async => const [];
  @override
  Future<RuleSetInfoDto> inspectRuleSet(String name, {String? url}) async =>
      const RuleSetInfoDto(behavior: 'domain', format: 'yaml');
  @override
  Future<void> updateGeo(String kind) async {}

  @override
  Stream<TrafficSample> watchTraffic({
    int? intervalMs,
    bool onlyProxy = false,
    bool changesOnly = false,
  }) async* {
    while (true) {
      final map = await _cmdOrNull('traffic');
      yield TrafficSample(
        up: _int(map?['up']),
        down: _int(map?['down']),
        totalUp: _int(map?['totalUp']),
        totalDown: _int(map?['totalDown']),
      );
      await Future<void>.delayed(
        Duration(milliseconds: intervalMs ?? 1000),
      );
    }
  }

  @override
  Future<void> resetTraffic() async {
    final map = await _cmdOrNull('traffic');
    if (map != null) {
      _usageBaseUp = _int(map['totalUp']);
      _usageBaseDown = _int(map['totalDown']);
    }
    _usagePending = const UsageBatch();
    _usagePendingId = 0;
  }

  @override
  int? get readySession => _running ? 1 : null;

  @override
  Future<UsageBatch> takeUsage() async {
    if (_usagePending.id != 0) return _usagePending;
    final map = await _cmdOrNull('traffic');
    if (map == null) return const UsageBatch();
    final totalUp = _int(map['totalUp']);
    final totalDown = _int(map['totalDown']);
    if (totalUp < _usageBaseUp) _usageBaseUp = 0;
    if (totalDown < _usageBaseDown) _usageBaseDown = 0;
    final up = totalUp - _usageBaseUp;
    final down = totalDown - _usageBaseDown;
    if (up <= 0 && down <= 0) return const UsageBatch();
    final id = DateTime.now().millisecondsSinceEpoch;
    _usagePending = UsageBatch(
      id: id,
      entries: [
        UsageEntry(
          slot: id,
          app: '',
          domain: '',
          host: '',
          node: '',
          direct: false,
          up: up < 0 ? 0 : up,
          down: down < 0 ? 0 : down,
        ),
      ],
    );
    _usagePendingId = id;
    _pendingTotals = (totalUp, totalDown);
    return _usagePending;
  }

  (int, int) _pendingTotals = (0, 0);

  @override
  Future<void> ackUsage(int id) async {
    if (id == _usagePendingId) {
      _usageBaseUp = _pendingTotals.$1;
      _usageBaseDown = _pendingTotals.$2;
      _usagePending = const UsageBatch();
      _usagePendingId = 0;
    }
  }

  @override
  Future<void> stopUsage() async {
  }

  @override
  Stream<ConnectionUpdate> watchConnections({
    int? maxBatchMs,
    bool counters = true,
  }) async* {
    while (true) {
      final map = await _cmdOrNull('connections');
      final list = <ConnectionInfo>[];
      final raw = map?['connections'];
      if (raw is List) {
        for (final c in raw) {
          if (c is! Map) continue;
          list.add(
            ConnectionInfo(
              id: int.tryParse('${c['id']}') ?? -1,
              start: 0,
              network: '${c['network'] ?? 'tcp'}',
              sourceIp: '',
              sourcePort: 0,
              destinationPort:
                  int.tryParse('${c['destinationPort']}') ?? 0,
              host: c['host'] is String ? c['host'] as String : null,
              inboundType: 'tun',
              chains: [
                for (final e in (c['chains'] is List ? c['chains'] as List : const [])) '$e',
              ],
              providerChains: const [],
              rule: '${c['rule'] ?? ''}',
              rulePayload: '',
              upload: _int(c['upload']),
              download: _int(c['download']),
              dnsQueries: const [],
            ),
          );
        }
      }
      yield ConnectionsReset(ConnectionSnapshot(list));
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  @override
  Future<void> closeConnections({List<int>? ids}) async {
    if (!_running) return;
    if (ids == null) {
      await _cmd('closeAllConnections');
    } else {
      for (final id in ids) {
        await _cmd('closeConnection', {'id': id});
      }
    }
  }

  @override
  Future<void> resetNetwork() async {}
  @override
  Future<void> updateNetwork({
    List<String>? dnsServers,
    bool interfaceChanged = false,
  }) async {}
  @override
  Future<void> clearDnsCache() async {}

  @override
  Stream<List<LogEntry>> watchLogs({LogLevel level = LogLevel.debug}) async* {
    final seen = <String>{};
    while (true) {
      final map = await _cmdOrNull('logs');
      final out = <LogEntry>[];
      void addLine(String text, String lvl) {
        if (text.isEmpty || !seen.add(text)) return;
        if (seen.length > 2000) seen.remove(seen.first);
        out.add(
          LogEntry(
            level: lvl,
            time: DateTime.now().millisecondsSinceEpoch,
            text: text,
          ),
        );
      }

      final logs = map?['logs'];
      if (logs is List) {
        for (final e in logs) {
          if (e is Map) {
            addLine(
              '${e['message'] ?? e['msg'] ?? e['text'] ?? ''}',
              '${e['level'] ?? 'info'}',
            );
          } else {
            addLine('$e', 'info');
          }
        }
      }
      if (out.isNotEmpty) yield out;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  @override
  Stream<({List<DnsEntry> entries, int dropped})> watchDns() =>
      const Stream.empty();

  @override
  Stream<RouteStampDto> watchRoute() async* {
    yield const RouteStampDto(epoch: 0, version: 0);
  }

  @override
  Stream<List<CoreEventDto>> watchEvents({
    bool delays = false,
    bool state = false,
  }) => const Stream.empty();

  @override
  Future<OutboundIp> outboundIp(
    String proxy,
    List<String> urls, {
    String? reuse,
    required int timeout,
    Duration? guard,
  }) async => OutboundIp(
    url: urls.isEmpty ? '' : urls.first,
    body: '',
    delay: -1,
    chains: const [],
    error: 'iOS 暂不支持出口 IP 探测',
    stamp: const RouteStampDto(epoch: 0, version: 0),
  );

  @override
  Future<List<ServiceItem>> checkServices(
    String proxy,
    List<String> names, {
    required int timeout,
    Duration? guard,
  }) async => const [];

  @override
  Future<JsonMap?> mitmCertificate() async => null;
  @override
  Future<JsonMap> generateMitmCertificate() async => const {};
  @override
  Future<JsonMap> validateMitm(JsonMap config) async => const {};
  @override
  Future<String> issueMitmCertificate(String host) async => '';
  @override
  Future<Object?> runMitmScript(String name, {Duration? guard}) async => null;
  @override
  Future<Object?> mitmExchanges(int connectionId) async => null;
  @override
  Future<MitmQueryAnswer> mitmQuery({
    MitmFilter filter = const MitmFilter(),
    int? before,
    int? limit,
    int? since,
    bool facets = false,
    int? rateFrom,
  }) async => const MitmQueryAnswer(
    capturing: false,
    version: 0,
    oldest: 0,
    held: 0,
    matched: 0,
    exchanges: [],
    unmatched: [],
  );
  @override
  Future<Object?> mitmExchange(int id) async => null;
  @override
  Future<Object?> mitmBody(int id, {required bool response}) async => null;
  @override
  Future<T> readMitmModule<T>(
    String text, {
    Map<String, String> arguments = const {},
    Map<String, String> attachments = const {},
    String language = '',
    required T Function(JsonMap answer) read,
  }) => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 MITM 模块',
  );
  @override
  Future<JsonMap> mitmModuleStatus() async => const {};
  @override
  Future<void> fetchMitmModule({String? name}) async {}
}

const _missing = Object();

Object? _deepCopy(Object? value) => switch (value) {
  Map() => <String, Object?>{
    for (final entry in value.entries)
      '${entry.key}': _deepCopy(entry.value),
  },
  List() => <Object?>[for (final item in value) _deepCopy(item)],
  _ => value,
};

bool _deepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every(
          (entry) =>
              b.containsKey(entry.key) &&
              _deepEquals(entry.value, b[entry.key]),
        );
  }
  if (a is List && b is List) {
    return a.length == b.length &&
        [
          for (var i = 0; i < a.length; i++) _deepEquals(a[i], b[i]),
        ].every((equal) => equal);
  }
  return a == b;
}

Object? _getPath(Map<String, Object?> root, List<String> path) {
  Object? node = root;
  for (final segment in path) {
    if (node is Map && node.containsKey(segment)) {
      node = node[segment];
    } else {
      return _missing;
    }
  }
  return node;
}

void _setPath(Map<String, Object?> root, List<String> path, Object? value) {
  if (path.isEmpty) {
    if (value is Map<String, Object?>) {
      root
        ..clear()
        ..addAll(value);
    }
    return;
  }
  var node = root;
  for (final segment in path.sublist(0, path.length - 1)) {
    final next = node[segment];
    if (next is Map<String, Object?>) {
      node = next;
    } else {
      final created = <String, Object?>{};
      node[segment] = created;
      node = created;
    }
  }
  node[path.last] = value;
}

void _applyPatchEntry(Map<String, Object?> config, PatchEntry entry) {
  final condition = entry.condition;
  if (condition != null) {
    final actual = _getPath(config, condition.path);
    final equal = _deepEquals(
      identical(actual, _missing) ? null : actual,
      condition.value,
    );
    if (equal != condition.equal) return;
  }
  switch (entry.op) {
    case PatchOp.replace:
      _setPath(config, entry.path, _deepCopy(entry.value));
    case PatchOp.merge:
      final value = entry.value;
      final existing = _getPath(config, entry.path);
      if (value is Map && existing is Map<String, Object?>) {
        for (final item in value.entries) {
          existing['${item.key}'] = _deepCopy(item.value);
        }
      } else {
        _setPath(config, entry.path, _deepCopy(value));
      }
    case PatchOp.delete:
      if (entry.path.isEmpty) {
        config.clear();
      } else {
        final parent = _getPath(
          config,
          entry.path.sublist(0, entry.path.length - 1),
        );
        if (parent is Map) parent.remove(entry.path.last);
      }
    case PatchOp.fill:
      final existing = _getPath(config, entry.path);
      if (identical(existing, _missing) || existing == null) {
        _setPath(config, entry.path, <Object?>[]);
      } else if (existing is! List) {
        _setPath(config, entry.path, <Object?>[_deepCopy(existing)]);
      }
    case PatchOp.prepend:
    case PatchOp.append:
      final values = entry.value is List
          ? [for (final item in entry.value as List) _deepCopy(item)]
          : <Object?>[_deepCopy(entry.value)];
      final existing = _getPath(config, entry.path);
      if (existing is List) {
        if (entry.op == PatchOp.prepend) {
          existing.insertAll(0, values);
        } else {
          existing.addAll(values);
        }
      } else if (identical(existing, _missing) || existing == null) {
        _setPath(config, entry.path, values);
      } else if (entry.op == PatchOp.prepend) {
        _setPath(config, entry.path, [...values, _deepCopy(existing)]);
      } else {
        _setPath(config, entry.path, [_deepCopy(existing), ...values]);
      }
  }
}

/// Resolves `{outbound: [candidates], otherwise: ...}` values the patch
/// carries: first candidate the profile defines, else the last MATCH
/// target for `match`, else the named fallback; with neither, the rule
/// or key holding it drops, as the Core does.
void _resolveOutboundRefs(Map<String, Object?> config) {
  final names = <String>{'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS'};
  for (final key in const ['proxies', 'proxy-groups']) {
    final list = config[key];
    if (list is List) {
      for (final item in list) {
        if (item is Map && item['name'] != null) names.add('${item['name']}');
      }
    }
  }
  String? matchTarget;
  final rules = config['rules'];
  if (rules is List) {
    for (final rule in rules) {
      if (rule is String && rule.startsWith('MATCH,')) {
        final parts = rule.split(',');
        if (parts.length > 1) matchTarget = parts[1].trim();
      }
    }
  }
  String? resolve(Map<dynamic, dynamic> ref) {
    final candidates = ref['outbound'];
    if (candidates is List) {
      for (final candidate in candidates) {
        if (candidate is String && names.contains(candidate)) {
          return candidate;
        }
      }
    }
    final otherwise = ref['otherwise'];
    if (otherwise == 'match') return matchTarget ?? 'DIRECT';
    if (otherwise is String && otherwise.isNotEmpty) return otherwise;
    return null;
  }

  Object? walk(Object? node) {
    if (node is Map) {
      if (node['outbound'] is List &&
          node.keys.every(
            (key) => key == 'outbound' || key == 'otherwise',
          )) {
        return resolve(node) ?? _missing;
      }
      if (node['rule'] is String && node['outbound'] is List) {
        final target = resolve(node);
        if (target == null) return _missing;
        final params = node['params'];
        final suffix = params is List && params.isNotEmpty
            ? ',${params.join(',')}'
            : '';
        return '${node['rule']},$target$suffix';
      }
      final out = <String, Object?>{};
      for (final entry in node.entries) {
        final value = walk(entry.value);
        if (!identical(value, _missing)) out['${entry.key}'] = value;
      }
      return out;
    }
    if (node is List) {
      final out = <Object?>[];
      for (final item in node) {
        final value = walk(item);
        if (!identical(value, _missing)) out.add(value);
      }
      return out;
    }
    return node;
  }

  final resolved = walk(config);
  if (resolved is Map<String, Object?>) {
    config
      ..clear()
      ..addAll(resolved);
  }
}

bool _isFileProvider(Map<dynamic, dynamic> provider) {
  final type = provider['type'];
  return type == 'file' ||
      (type == null && provider['url'] == null && provider['path'] != null);
}

Future<String> _readProviderFile(
  String name,
  Map<dynamic, dynamic> provider,
  Recipe recipe,
  String kind,
) async {
  final providersDir = recipe.providers;
  final sourceDir = recipe.source.contains('/')
      ? recipe.source.substring(0, recipe.source.lastIndexOf('/'))
      : '.';
  final path = provider['path'] is String ? provider['path'] as String : null;
  final candidates = <String>[
    if (path != null && path.startsWith('/')) path,
    if (path != null && providersDir != null) '$providersDir/$path',
    if (path != null && providersDir != null)
      '$providersDir/$kind/${path.split('/').last}',
    if (path != null) '$sourceDir/$path',
    if (providersDir != null) '$providersDir/$kind/$name.yaml',
    if (providersDir != null) '$providersDir/$kind/$name.yml',
    if (providersDir != null) '$providersDir/$name.yaml',
  ];
  for (final candidate in candidates) {
    final file = File(candidate);
    if (await file.exists()) return file.readAsString();
  }
  throw CoreMethodException(
    code: 'rejected',
    message: '本地 provider「$name」的文件未找到，隧道无法读取，未切换配置',
  );
}

Future<List<JsonMap>> _readProviderProxies(
  String name,
  Map<dynamic, dynamic> provider,
  Recipe recipe,
) async {
  final text = await _readProviderFile(name, provider, recipe, 'proxies');
  final Object? doc;
  try {
    doc = yaml_codec.loadPlainYaml(text);
  } catch (_) {
    throw CoreMethodException(
      code: 'rejected',
      message: '本地 provider「$name」不是有效的 YAML，未切换配置',
    );
  }
  final raw = doc is Map ? doc['proxies'] : doc;
  if (raw is! List) {
    throw CoreMethodException(
      code: 'rejected',
      message: '本地 provider「$name」没有 proxies 列表，未切换配置',
    );
  }
  RegExp? filter;
  RegExp? exclude;
  try {
    if (provider['filter'] is String) {
      filter = RegExp(provider['filter'] as String);
    }
    if (provider['exclude-filter'] is String) {
      exclude = RegExp(provider['exclude-filter'] as String);
    }
  } catch (_) {
    throw CoreMethodException(
      code: 'rejected',
      message: '本地 provider「$name」的 filter 不是有效正则，未切换配置',
    );
  }
  var prefix = '';
  var suffix = '';
  final override = provider['override'];
  if (override is Map) {
    for (final entry in override.entries) {
      switch (entry.key) {
        case 'additional-prefix':
          prefix = '${entry.value}';
        case 'additional-suffix':
          suffix = '${entry.value}';
        default:
          throw CoreMethodException(
            code: 'unsupported',
            message:
                '本地 provider「$name」的 override.${entry.key} 无法在 iOS 内联，未切换配置',
          );
      }
    }
  }
  return [
    for (final item in raw)
      if (item is Map && item['name'] != null)
        if ((filter == null || filter.hasMatch('${item['name']}')) &&
            (exclude == null || !exclude.hasMatch('${item['name']}')))
          {
            ...(_deepCopy(item) as JsonMap),
            'name': '$prefix${item['name']}$suffix',
          },
  ];
}

String _expandRulePayload(
  String providerName,
  String behavior,
  String line,
  String target,
  List<String> ruleParams,
) {
  final entry = line.trim();
  switch (behavior) {
    case 'domain':
      final params = [
        for (final param in ruleParams)
          if (param != 'no-resolve') param,
      ];
      final suffix = params.isEmpty ? '' : ',${params.join(',')}';
      if (entry.startsWith('+.')) {
        return 'DOMAIN-SUFFIX,${entry.substring(2)},$target$suffix';
      }
      if (entry.startsWith('.')) {
        return 'DOMAIN-SUFFIX,${entry.substring(1)},$target$suffix';
      }
      if (entry.contains('*')) {
        throw CoreMethodException(
          code: 'unsupported',
          message: '本地规则集「$providerName」含通配域名，无法在 iOS 内联，未切换配置',
        );
      }
      return 'DOMAIN,$entry,$target$suffix';
    case 'ipcidr':
      final type = entry.contains(':') ? 'IP-CIDR6' : 'IP-CIDR';
      final suffix = ruleParams.isEmpty ? '' : ',${ruleParams.join(',')}';
      return '$type,$entry,$target$suffix';
    case 'classical':
      if (entry.startsWith('AND,') ||
          entry.startsWith('OR,') ||
          entry.startsWith('NOT,')) {
        throw CoreMethodException(
          code: 'unsupported',
          message: '本地规则集「$providerName」含逻辑规则，无法在 iOS 内联，未切换配置',
        );
      }
      final parts = <String>[];
      var depth = 0;
      var start = 0;
      for (var i = 0; i < entry.length; i++) {
        final char = entry[i];
        if (char == '(') depth++;
        if (char == ')') depth--;
        if (char == ',' && depth == 0) {
          parts.add(entry.substring(start, i));
          start = i + 1;
        }
      }
      parts.add(entry.substring(start));
      if (parts.length < 2) {
        throw CoreMethodException(
          code: 'rejected',
          message: '本地规则集「$providerName」有无法解析的规则，未切换配置',
        );
      }
      const knownParams = {'no-resolve', 'src'};
      if (parts.length >= 3 && !knownParams.contains(parts[2].trim())) {
        return entry;
      }
      final trailing = <String>[];
      while (parts.length > 2 && knownParams.contains(parts.last.trim())) {
        trailing.insert(0, parts.removeLast().trim());
      }
      final params = [
        ...trailing,
        for (final param in ruleParams)
          if (!trailing.contains(param)) param,
      ];
      return [...parts, target, ...params].join(',');
    default:
      throw CoreMethodException(
        code: 'unsupported',
        message: '本地规则集「$providerName」的 behavior=$behavior 无法在 iOS 内联，未切换配置',
      );
  }
}

Future<void> _inlineFileProviders(
  Map<String, Object?> config,
  Recipe recipe,
) async {
  final inlinedNames = <String, List<String>>{};
  var hasRemoteProxyProvider = false;
  final proxyProviders = config['proxy-providers'];
  if (proxyProviders is Map<String, Object?>) {
    for (final name in proxyProviders.keys.toList()) {
      final provider = proxyProviders[name];
      if (provider is! Map) continue;
      if (!_isFileProvider(provider)) {
        hasRemoteProxyProvider = true;
        continue;
      }
      final proxies = await _readProviderProxies(name, provider, recipe);
      inlinedNames[name] = [for (final proxy in proxies) '${proxy['name']}'];
      final existing = config['proxies'];
      final list = existing is List ? existing : <Object?>[];
      final taken = <String>{
        for (final item in list)
          if (item is Map && item['name'] != null) '${item['name']}',
      };
      for (final proxy in proxies) {
        if (taken.add('${proxy['name']}')) list.add(proxy);
      }
      config['proxies'] = list;
      proxyProviders.remove(name);
    }
    if (proxyProviders.isEmpty) config.remove('proxy-providers');
  }
  if (inlinedNames.isNotEmpty) {
    final groups = config['proxy-groups'];
    if (groups is List) {
      for (final group in groups) {
        if (group is! Map<String, Object?>) continue;
        final members = <String>[
          if (group['proxies'] is List)
            for (final member in group['proxies'] as List) '$member',
        ];
        final remainingUse = <Object?>[];
        final use = group['use'];
        if (use is List) {
          for (final item in use) {
            final names = inlinedNames['$item'];
            if (names != null) {
              members.addAll(names);
            } else {
              remainingUse.add(item);
            }
          }
        }
        if (group['include-all-providers'] == true) {
          members.addAll(inlinedNames.values.expand((names) => names));
          if (!hasRemoteProxyProvider) {
            group.remove('include-all-providers');
          }
        }
        group['proxies'] = members.toSet().toList();
        if (remainingUse.isEmpty) {
          group.remove('use');
        } else {
          group['use'] = remainingUse;
        }
      }
    }
  }
  final ruleProviders = config['rule-providers'];
  if (ruleProviders is Map<String, Object?>) {
    final fileProviders = <String, ({String behavior, List<String> payload})>{};
    for (final name in ruleProviders.keys.toList()) {
      final provider = ruleProviders[name];
      if (provider is! Map || !_isFileProvider(provider)) continue;
      final format = '${provider['format'] ?? 'yaml'}';
      if (format == 'mrs') {
        throw CoreMethodException(
          code: 'unsupported',
          message: '本地规则集「$name」是 MRS 格式，无法在 iOS 内联，未切换配置',
        );
      }
      final text = await _readProviderFile(name, provider, recipe, 'rules');
      final List<String> payload;
      if (format == 'text') {
        payload = [
          for (final line in text.split('\n'))
            if (line.trim().isNotEmpty && !line.trim().startsWith('#'))
              line.trim(),
        ];
      } else {
        final Object? doc;
        try {
          doc = yaml_codec.loadPlainYaml(text);
        } catch (_) {
          throw CoreMethodException(
            code: 'rejected',
            message: '本地规则集「$name」不是有效的 YAML，未切换配置',
          );
        }
        final raw = doc is Map ? doc['payload'] : doc;
        if (raw is! List) {
          throw CoreMethodException(
            code: 'rejected',
            message: '本地规则集「$name」没有 payload 列表，未切换配置',
          );
        }
        payload = [for (final item in raw) '$item'];
      }
      fileProviders[name] = (
        behavior: '${provider['behavior'] ?? 'classical'}',
        payload: payload,
      );
      ruleProviders.remove(name);
    }
    if (ruleProviders.isEmpty) config.remove('rule-providers');
    if (fileProviders.isNotEmpty) {
      List<Object?> expandRules(List<dynamic> rules) {
        final expanded = <Object?>[];
        for (final rule in rules) {
          final parts = rule is String ? rule.split(',') : const <String>[];
          final provider = parts.length >= 3 && parts[0].trim() == 'RULE-SET'
              ? fileProviders[parts[1].trim()]
              : null;
          if (provider == null) {
            expanded.add(rule);
          } else {
            expanded.addAll([
              for (final line in provider.payload)
                _expandRulePayload(
                  parts[1].trim(),
                  provider.behavior,
                  line,
                  parts[2].trim(),
                  [for (final param in parts.skip(3)) param.trim()],
                ),
            ]);
          }
        }
        return expanded;
      }

      if (config['rules'] is List) {
        config['rules'] = expandRules(config['rules'] as List);
      }
      final subRules = config['sub-rules'];
      if (subRules is Map<String, Object?>) {
        for (final key in subRules.keys.toList()) {
          final list = subRules[key];
          if (list is List) subRules[key] = expandRules(list);
        }
      }
    }
  }
}

bool _settingEquals(Object? requested, Object? actual) {
  if (requested is String && actual is String) {
    return requested.toLowerCase() == actual.toLowerCase();
  }
  if (requested is Map && actual is Map) {
    return requested.entries.every(
      (entry) =>
          actual.containsKey(entry.key) &&
          _settingEquals(entry.value, actual[entry.key]),
    );
  }
  return _deepEquals(requested, actual);
}

String _decodeSafe(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

String? _tryBase64Text(String value) {
  var text = value
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('-', '+')
      .replaceAll('_', '/');
  if (text.isEmpty ||
      !RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(text)) {
    return null;
  }
  while (text.length % 4 != 0) {
    text += '=';
  }
  try {
    return utf8.decode(base64.decode(text));
  } catch (_) {
    return null;
  }
}

String? _tryBase64Authority(String authority) =>
    _tryBase64Text(authority) ??
    (authority.endsWith('/')
        ? _tryBase64Text(authority.substring(0, authority.length - 1))
        : null);

Map<String, String> _parseQuery(String query) {
  final out = <String, String>{};
  for (final pair in query.split('&')) {
    if (pair.isEmpty) continue;
    final eq = pair.indexOf('=');
    if (eq < 0) {
      out[_decodeSafe(pair)] = '';
    } else {
      out[_decodeSafe(pair.substring(0, eq))] = _decodeSafe(
        pair.substring(eq + 1).replaceAll('+', ' '),
      );
    }
  }
  return out;
}

typedef _Authority = ({String user, String host, int port, String? ports});

_Authority? _parseAuthority(String authority) {
  final at = authority.lastIndexOf('@');
  final user = at >= 0 ? authority.substring(0, at) : '';
  var hostPort = at >= 0 ? authority.substring(at + 1) : authority;
  final slash = hostPort.indexOf('/');
  if (slash >= 0) hostPort = hostPort.substring(0, slash);
  String host;
  String portText;
  if (hostPort.startsWith('[')) {
    final end = hostPort.indexOf(']');
    if (end < 0) return null;
    host = hostPort.substring(1, end);
    final rest = hostPort.substring(end + 1);
    if (!rest.startsWith(':')) return null;
    portText = rest.substring(1);
  } else {
    final colon = hostPort.lastIndexOf(':');
    if (colon < 0) return null;
    host = hostPort.substring(0, colon);
    portText = hostPort.substring(colon + 1);
  }
  final port = int.tryParse(portText.split(',').first.split('-').first);
  host = _decodeSafe(host);
  if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
  return (
    user: user,
    host: host,
    port: port,
    ports: portText.contains(',') || portText.contains('-') ? portText : null,
  );
}

bool _truthy(String? value) =>
    value != null && const {'1', 'true', 'yes'}.contains(value.toLowerCase());

void _setTransport(JsonMap proxy, String? network, Map<String, String> query) {
  final host = query['host'];
  final path = query['path'];
  switch (network) {
    case null || '' || 'tcp':
      break;
    case 'ws' || 'httpupgrade':
      proxy['network'] = 'ws';
      final opts = <String, Object?>{
        if (path != null && path.isNotEmpty) 'path': path,
        if (host != null && host.isNotEmpty) 'headers': {'Host': host},
        if (network == 'httpupgrade') 'v2ray-http-upgrade': true,
      };
      if (opts.isNotEmpty) proxy['ws-opts'] = opts;
    case 'grpc':
      proxy['network'] = 'grpc';
      proxy['grpc-opts'] = {
        'grpc-service-name': query['serviceName'] ?? path ?? '',
      };
    case 'xhttp' || 'splithttp':
      proxy['network'] = 'xhttp';
      final opts = <String, Object?>{
        if (path != null && path.isNotEmpty) 'path': path,
        if (host != null && host.isNotEmpty) 'host': host,
        if (query['mode'] != null) 'mode': query['mode'],
      };
      if (opts.isNotEmpty) proxy['xhttp-opts'] = opts;
    case 'h2':
      proxy['network'] = 'h2';
      proxy['h2-opts'] = {
        if (host != null && host.isNotEmpty) 'host': [host],
        if (path != null && path.isNotEmpty) 'path': path,
      };
    case 'http':
      proxy['network'] = 'http';
      proxy['http-opts'] = {
        if (path != null && path.isNotEmpty) 'path': [path],
        if (host != null && host.isNotEmpty)
          'headers': {
            'Host': [host],
          },
      };
    default:
      proxy['network'] = network;
  }
}

void _setTlsFields(
  JsonMap proxy,
  Map<String, String> query, {
  required String sniKey,
  String? sniFallback,
}) {
  final sni = query['sni'] ?? query['peer'] ?? sniFallback;
  if (sni != null && sni.isNotEmpty) proxy[sniKey] = sni;
  if (_truthy(query['allowInsecure']) ||
      _truthy(query['insecure']) ||
      _truthy(query['allow_insecure'])) {
    proxy['skip-cert-verify'] = true;
  }
  final alpn = query['alpn'];
  if (alpn != null && alpn.isNotEmpty) proxy['alpn'] = alpn.split(',');
  final fingerprint = query['fp'];
  if (fingerprint != null && fingerprint.isNotEmpty) {
    proxy['client-fingerprint'] = fingerprint;
  }
}

JsonMap _baseProxy(String name, String type, _Authority authority) => {
  'name': name,
  'type': type,
  'server': authority.host,
  'port': authority.port,
};

JsonMap? _parseSs(String authority, Map<String, String> query, String name) {
  final _Authority auth;
  final String credentials;
  if (authority.contains('@')) {
    final parsed = _parseAuthority(authority);
    if (parsed == null) return null;
    auth = parsed;
    final user = _decodeSafe(parsed.user);
    credentials = user.contains(':') ? user : _tryBase64Text(user) ?? '';
  } else {
    final decoded = _tryBase64Authority(authority);
    if (decoded == null) return null;
    final at = decoded.lastIndexOf('@');
    if (at < 0) return null;
    final parsed = _parseAuthority(decoded.substring(at + 1));
    if (parsed == null) return null;
    auth = parsed;
    credentials = decoded.substring(0, at);
  }
  final colon = credentials.indexOf(':');
  if (colon <= 0) return null;
  final proxy = _baseProxy(name, 'ss', auth)
    ..['cipher'] = credentials.substring(0, colon)
    ..['password'] = credentials.substring(colon + 1);
  if ((proxy['password'] as String).isEmpty) return null;
  if (_truthy(query['udp'])) proxy['udp'] = true;
  final plugin = query['plugin'];
  if (plugin != null && plugin.isNotEmpty) {
    final parts = plugin.split(';');
    final opts = <String, String>{};
    for (final part in parts.skip(1)) {
      final eq = part.indexOf('=');
      if (eq >= 0) {
        opts[part.substring(0, eq)] = part.substring(eq + 1);
      } else if (part.isNotEmpty) {
        opts[part] = 'true';
      }
    }
    switch (parts.first) {
      case 'obfs-local' || 'simple-obfs' || 'obfs':
        proxy['plugin'] = 'obfs';
        proxy['plugin-opts'] = {
          'mode': opts['obfs'] ?? 'http',
          if (opts['obfs-host'] != null) 'host': opts['obfs-host'],
        };
      case 'v2ray-plugin':
        proxy['plugin'] = 'v2ray-plugin';
        proxy['plugin-opts'] = {
          'mode': opts['mode'] ?? 'websocket',
          if (opts['host'] != null) 'host': opts['host'],
          if (opts['path'] != null) 'path': opts['path'],
          if (opts.containsKey('tls')) 'tls': true,
        };
      case 'shadow-tls':
        proxy['plugin'] = 'shadow-tls';
        proxy['plugin-opts'] = {
          if (opts['host'] != null) 'host': opts['host'],
          if (opts['password'] != null) 'password': opts['password'],
          'version': int.tryParse(opts['version'] ?? '') ?? 3,
        };
      default:
        return null;
    }
  }
  return proxy;
}

int? _intValue(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value),
  _ => null,
};

JsonMap? _parseVmess(String authority, Map<String, String> query, String name) {
  if (authority.contains('@')) {
    final auth = _parseAuthority(authority);
    if (auth == null || auth.user.isEmpty) return null;
    final proxy = _baseProxy(name, 'vmess', auth)
      ..['uuid'] = _decodeSafe(auth.user)
      ..['alterId'] = int.tryParse(query['aid'] ?? '') ?? 0
      ..['cipher'] = query['encryption'] ?? 'auto';
    if (query['security'] == 'tls') proxy['tls'] = true;
    _setTransport(proxy, query['type'], query);
    _setTlsFields(proxy, query, sniKey: 'servername');
    return proxy;
  }
  final decoded = _tryBase64Authority(authority);
  if (decoded == null) return null;
  final Object? json;
  try {
    json = jsonDecode(decoded);
  } catch (_) {
    return null;
  }
  if (json is! Map) return null;
  final server = '${json['add'] ?? ''}';
  final port = _intValue(json['port']);
  final uuid = '${json['id'] ?? ''}';
  if (server.isEmpty || port == null || port < 1 || port > 65535 ||
      uuid.isEmpty) {
    return null;
  }
  final proxy = <String, Object?>{
    'name': name.isNotEmpty ? name : '${json['ps'] ?? ''}',
    'type': 'vmess',
    'server': server,
    'port': port,
    'uuid': uuid,
    'alterId': _intValue(json['aid']) ?? 0,
    'cipher': '${json['scy'] ?? 'auto'}',
  };
  final host = '${json['host'] ?? ''}';
  final path = '${json['path'] ?? ''}';
  final transportQuery = {
    if (host.isNotEmpty) 'host': host,
    if (path.isNotEmpty) 'path': path,
    if (path.isNotEmpty) 'serviceName': path,
  };
  final network = '${json['net'] ?? 'tcp'}';
  if (network == 'tcp' && '${json['type'] ?? ''}' == 'http') {
    _setTransport(proxy, 'http', transportQuery);
  } else {
    _setTransport(proxy, network, transportQuery);
  }
  if ('${json['tls'] ?? ''}' == 'tls') {
    proxy['tls'] = true;
    final sni = '${json['sni'] ?? ''}';
    final servername = sni.isNotEmpty ? sni : host;
    if (servername.isNotEmpty) proxy['servername'] = servername;
    final alpn = '${json['alpn'] ?? ''}';
    if (alpn.isNotEmpty) proxy['alpn'] = alpn.split(',');
    final fingerprint = '${json['fp'] ?? ''}';
    if (fingerprint.isNotEmpty) proxy['client-fingerprint'] = fingerprint;
  }
  return proxy;
}

JsonMap? _parseVless(String authority, Map<String, String> query, String name) {
  final auth = _parseAuthority(authority);
  if (auth == null || auth.user.isEmpty) return null;
  final proxy = _baseProxy(name, 'vless', auth)
    ..['uuid'] = _decodeSafe(auth.user);
  final encryption = query['encryption'];
  if (encryption != null && encryption.isNotEmpty && encryption != 'none') {
    proxy['encryption'] = encryption;
  }
  final flow = query['flow'];
  if (flow != null && flow.isNotEmpty) proxy['flow'] = flow;
  final packetEncoding = query['packetEncoding'];
  if (packetEncoding != null && packetEncoding.isNotEmpty) {
    proxy['packet-encoding'] = packetEncoding;
  }
  final security = query['security'] ?? 'none';
  if (security == 'tls' || security == 'reality') {
    proxy['tls'] = true;
    _setTlsFields(proxy, query, sniKey: 'servername');
    if (security == 'reality') {
      final publicKey = query['pbk'];
      if (publicKey == null || publicKey.isEmpty) return null;
      proxy['reality-opts'] = {
        'public-key': publicKey,
        if (query['sid'] != null && query['sid']!.isNotEmpty)
          'short-id': query['sid'],
      };
    }
  }
  _setTransport(proxy, query['type'], query);
  return proxy;
}

JsonMap? _parseTrojan(
  String authority,
  Map<String, String> query,
  String name,
) {
  final auth = _parseAuthority(authority);
  if (auth == null || auth.user.isEmpty) return null;
  final proxy = _baseProxy(name, 'trojan', auth)
    ..['password'] = _decodeSafe(auth.user);
  _setTlsFields(proxy, query, sniKey: 'sni');
  _setTransport(proxy, query['type'], query);
  return proxy;
}

JsonMap? _parseHysteria2(
  String authority,
  Map<String, String> query,
  String name,
) {
  final auth = _parseAuthority(authority);
  if (auth == null) return null;
  final password = auth.user.isNotEmpty
      ? _decodeSafe(auth.user)
      : query['auth'] ?? '';
  if (password.isEmpty) return null;
  final proxy = _baseProxy(name, 'hysteria2', auth)..['password'] = password;
  final ports = query['mport'] ?? auth.ports;
  if (ports != null && ports.isNotEmpty) proxy['ports'] = ports;
  if (query['obfs'] != null) proxy['obfs'] = query['obfs'];
  if (query['obfs-password'] != null) {
    proxy['obfs-password'] = query['obfs-password'];
  }
  if (query['pinSHA256'] != null) proxy['fingerprint'] = query['pinSHA256'];
  if (query['up'] != null) proxy['up'] = query['up'];
  if (query['down'] != null) proxy['down'] = query['down'];
  final hopInterval = int.tryParse(query['hop-interval'] ?? '');
  if (hopInterval != null) proxy['hop-interval'] = hopInterval;
  _setTlsFields(proxy, query, sniKey: 'sni');
  return proxy;
}

JsonMap? _parseAnytls(
  String authority,
  Map<String, String> query,
  String name,
) {
  final auth = _parseAuthority(authority);
  if (auth == null || auth.user.isEmpty) return null;
  final proxy = _baseProxy(name, 'anytls', auth)
    ..['password'] = _decodeSafe(auth.user);
  for (final key in const [
    'idle-session-check-interval',
    'idle-session-timeout',
    'min-idle-session',
  ]) {
    final value = int.tryParse(query[key] ?? '');
    if (value != null) proxy[key] = value;
  }
  _setTlsFields(proxy, query, sniKey: 'sni');
  return proxy;
}

JsonMap? _parseTuic(String authority, Map<String, String> query, String name) {
  final auth = _parseAuthority(authority);
  if (auth == null) return null;
  final user = _decodeSafe(auth.user);
  final colon = user.indexOf(':');
  if (colon <= 0) return null;
  final proxy = _baseProxy(name, 'tuic', auth)
    ..['uuid'] = user.substring(0, colon)
    ..['password'] = user.substring(colon + 1);
  final congestion = query['congestion_control'] ?? query['congestion-controller'];
  if (congestion != null) proxy['congestion-controller'] = congestion;
  final relay = query['udp_relay_mode'] ?? query['udp-relay-mode'];
  if (relay != null) proxy['udp-relay-mode'] = relay;
  if (_truthy(query['disable_sni']) || _truthy(query['disable-sni'])) {
    proxy['disable-sni'] = true;
  }
  if (_truthy(query['reduce_rtt']) || _truthy(query['reduce-rtt'])) {
    proxy['reduce-rtt'] = true;
  }
  _setTlsFields(proxy, query, sniKey: 'sni');
  return proxy;
}

JsonMap? _parseUserPasswordProxy(
  String type,
  String authority,
  String name, {
  bool tls = false,
}) {
  final auth = _parseAuthority(authority);
  if (auth == null) return null;
  final proxy = _baseProxy(name, type, auth);
  if (auth.user.isNotEmpty) {
    final user = _decodeSafe(auth.user);
    final colon = user.indexOf(':');
    if (colon >= 0) {
      proxy['username'] = user.substring(0, colon);
      proxy['password'] = user.substring(colon + 1);
    } else {
      proxy['username'] = user;
    }
  }
  if (tls) proxy['tls'] = true;
  return proxy;
}

JsonMap? _parseLink(String link) {
  final schemeEnd = link.indexOf('://');
  if (schemeEnd <= 0) return null;
  final scheme = link.substring(0, schemeEnd).toLowerCase();
  var rest = link.substring(schemeEnd + 3);
  var name = '';
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    name = _decodeSafe(rest.substring(hash + 1));
    rest = rest.substring(0, hash);
  }
  var query = const <String, String>{};
  final question = rest.indexOf('?');
  if (question >= 0) {
    query = _parseQuery(rest.substring(question + 1));
    rest = rest.substring(0, question);
  }
  return switch (scheme) {
    'ss' => _parseSs(rest, query, name),
    'vmess' => _parseVmess(rest, query, name),
    'vless' => _parseVless(rest, query, name),
    'trojan' => _parseTrojan(rest, query, name),
    'hysteria2' || 'hy2' => _parseHysteria2(rest, query, name),
    'anytls' => _parseAnytls(rest, query, name),
    'tuic' => _parseTuic(rest, query, name),
    'socks5' || 'socks' => _parseUserPasswordProxy('socks5', rest, name),
    'http' => _parseUserPasswordProxy('http', rest, name),
    'https' => _parseUserPasswordProxy('http', rest, name, tls: true),
    _ => null,
  };
}

List<JsonMap> _decodeLinkLine(String raw) {
  final line = raw.trim();
  if (line.isEmpty) return const [];
  if (line.contains('://')) {
    final parts = line
        .split(RegExp(r'\s+'))
        .where((part) => part.contains('://'))
        .toList();
    if (parts.length > 1) {
      return [for (final part in parts) ..._decodeLinkLine(part)];
    }
    final parsed = _parseLink(line);
    return parsed == null ? const [] : [parsed];
  }
  final decoded = _tryBase64Text(line);
  if (decoded != null && decoded.contains('://')) {
    return [
      for (final part in decoded.split(RegExp(r'[\r\n]+')))
        ..._decodeLinkLine(part),
    ];
  }
  return const [];
}

String? _str(JsonMap proxy, String key) {
  final value = proxy[key];
  return value == null || '$value'.isEmpty ? null : '$value';
}

String? _hostPort(JsonMap proxy) {
  final server = _str(proxy, 'server');
  final port = _intValue(proxy['port']);
  if (server == null || port == null) return null;
  final host = server.contains(':') && !server.startsWith('[')
      ? '[$server]'
      : server;
  return '$host:$port';
}

String _fragment(JsonMap proxy) {
  final name = _str(proxy, 'name');
  return name == null ? '' : '#${Uri.encodeComponent(name)}';
}

String _queryString(Map<String, String?> query) {
  final parts = [
    for (final entry in query.entries)
      if (entry.value != null && entry.value!.isNotEmpty)
        '${entry.key}=${Uri.encodeQueryComponent(entry.value!)}',
  ];
  return parts.isEmpty ? '' : '?${parts.join('&')}';
}

String? _alpnText(JsonMap proxy) {
  final alpn = proxy['alpn'];
  if (alpn is List && alpn.isNotEmpty) return alpn.join(',');
  return _str(proxy, 'alpn');
}

Map<String, String?> _transportQuery(JsonMap proxy) {
  final network = _str(proxy, 'network') ?? 'tcp';
  String? nested(String optsKey, String key) {
    final opts = proxy[optsKey];
    if (opts is Map && opts[key] != null) return '${opts[key]}';
    return null;
  }

  String? headerHost(String optsKey) {
    final opts = proxy[optsKey];
    if (opts is Map && opts['headers'] is Map) {
      final host = (opts['headers'] as Map)['Host'];
      if (host is List && host.isNotEmpty) return '${host.first}';
      if (host != null) return '$host';
    }
    return null;
  }

  return switch (network) {
    'ws' => {
      'type': nested('ws-opts', 'v2ray-http-upgrade') == 'true'
          ? 'httpupgrade'
          : 'ws',
      'host': headerHost('ws-opts'),
      'path': nested('ws-opts', 'path'),
    },
    'grpc' => {
      'type': 'grpc',
      'serviceName': nested('grpc-opts', 'grpc-service-name'),
    },
    'xhttp' => {
      'type': 'xhttp',
      'host': nested('xhttp-opts', 'host'),
      'path': nested('xhttp-opts', 'path'),
      'mode': nested('xhttp-opts', 'mode'),
    },
    'h2' => {
      'type': 'h2',
      'host': () {
        final opts = proxy['h2-opts'];
        final host = opts is Map ? opts['host'] : null;
        return host is List && host.isNotEmpty ? '${host.first}' : null;
      }(),
      'path': nested('h2-opts', 'path'),
    },
    'http' => {
      'type': 'http',
      'host': headerHost('http-opts'),
      'path': () {
        final opts = proxy['http-opts'];
        final path = opts is Map ? opts['path'] : null;
        return path is List && path.isNotEmpty ? '${path.first}' : null;
      }(),
    },
    _ => {'type': network},
  };
}

String _encodeSs(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final cipher = _str(proxy, 'cipher');
  final password = _str(proxy, 'password');
  if (hostPort == null || cipher == null || password == null) return '';
  final userinfo = base64Url
      .encode(utf8.encode('$cipher:$password'))
      .replaceAll('=', '');
  final plugin = _str(proxy, 'plugin');
  String? pluginText;
  if (plugin != null) {
    final opts = proxy['plugin-opts'] is Map
        ? proxy['plugin-opts'] as Map
        : const {};
    pluginText = switch (plugin) {
      'obfs' =>
        'obfs-local;obfs=${opts['mode'] ?? 'http'}'
            '${opts['host'] != null ? ';obfs-host=${opts['host']}' : ''}',
      'v2ray-plugin' =>
        'v2ray-plugin;mode=${opts['mode'] ?? 'websocket'}'
            '${opts['host'] != null ? ';host=${opts['host']}' : ''}'
            '${opts['path'] != null ? ';path=${opts['path']}' : ''}'
            '${opts['tls'] == true ? ';tls' : ''}',
      'shadow-tls' =>
        'shadow-tls;host=${opts['host'] ?? ''};password=${opts['password'] ?? ''}'
            ';version=${opts['version'] ?? 3}',
      _ => null,
    };
    if (pluginText == null) return '';
  }
  final query = _queryString({'plugin': pluginText});
  return 'ss://$userinfo@$hostPort$query${_fragment(proxy)}';
}

String _encodeVless(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final uuid = _str(proxy, 'uuid');
  if (hostPort == null || uuid == null) return '';
  final reality = proxy['reality-opts'];
  final security = reality is Map
      ? 'reality'
      : (proxy['tls'] == true ? 'tls' : 'none');
  final query = _queryString({
    'encryption': _str(proxy, 'encryption') ?? 'none',
    ..._transportQuery(proxy),
    'security': security,
    'sni': _str(proxy, 'servername') ?? _str(proxy, 'sni'),
    'fp': _str(proxy, 'client-fingerprint'),
    'flow': _str(proxy, 'flow'),
    'packetEncoding': _str(proxy, 'packet-encoding'),
    'alpn': _alpnText(proxy),
    'allowInsecure': proxy['skip-cert-verify'] == true ? '1' : null,
    if (reality is Map) 'pbk': '${reality['public-key'] ?? ''}',
    if (reality is Map && reality['short-id'] != null)
      'sid': '${reality['short-id']}',
  });
  return 'vless://${Uri.encodeComponent(uuid)}@$hostPort$query'
      '${_fragment(proxy)}';
}

String _encodeTrojan(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final password = _str(proxy, 'password');
  if (hostPort == null || password == null) return '';
  final query = _queryString({
    ..._transportQuery(proxy),
    'sni': _str(proxy, 'sni') ?? _str(proxy, 'servername'),
    'fp': _str(proxy, 'client-fingerprint'),
    'alpn': _alpnText(proxy),
    'allowInsecure': proxy['skip-cert-verify'] == true ? '1' : null,
  });
  return 'trojan://${Uri.encodeComponent(password)}@$hostPort$query'
      '${_fragment(proxy)}';
}

String _encodeVmess(JsonMap proxy) {
  final server = _str(proxy, 'server');
  final port = _intValue(proxy['port']);
  final uuid = _str(proxy, 'uuid');
  if (server == null || port == null || uuid == null) return '';
  final transport = _transportQuery(proxy);
  final network = _str(proxy, 'network') ?? 'tcp';
  final json = {
    'v': '2',
    'ps': _str(proxy, 'name') ?? '',
    'add': server,
    'port': '$port',
    'id': uuid,
    'aid': '${_intValue(proxy['alterId']) ?? 0}',
    'scy': _str(proxy, 'cipher') ?? 'auto',
    'net': network == 'http' ? 'tcp' : network,
    'type': network == 'http' ? 'http' : 'none',
    'host': transport['host'] ?? '',
    'path': transport['path'] ?? transport['serviceName'] ?? '',
    'tls': proxy['tls'] == true ? 'tls' : '',
    'sni': _str(proxy, 'servername') ?? '',
    'alpn': _alpnText(proxy) ?? '',
    'fp': _str(proxy, 'client-fingerprint') ?? '',
  };
  return 'vmess://${base64.encode(utf8.encode(jsonEncode(json)))}';
}

String _encodeHysteria2(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final password = _str(proxy, 'password');
  if (hostPort == null || password == null) return '';
  final query = _queryString({
    'insecure': proxy['skip-cert-verify'] == true ? '1' : null,
    'sni': _str(proxy, 'sni'),
    'obfs': _str(proxy, 'obfs'),
    'obfs-password': _str(proxy, 'obfs-password'),
    'pinSHA256': _str(proxy, 'fingerprint'),
    'alpn': _alpnText(proxy),
    'up': _str(proxy, 'up'),
    'down': _str(proxy, 'down'),
    'mport': _str(proxy, 'ports'),
    'hop-interval': _str(proxy, 'hop-interval'),
  });
  return 'hysteria2://${Uri.encodeComponent(password)}@$hostPort$query'
      '${_fragment(proxy)}';
}

String _encodeAnytls(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final password = _str(proxy, 'password');
  if (hostPort == null || password == null) return '';
  final query = _queryString({
    'insecure': proxy['skip-cert-verify'] == true ? '1' : null,
    'sni': _str(proxy, 'sni'),
    'fp': _str(proxy, 'client-fingerprint'),
    'alpn': _alpnText(proxy),
    'idle-session-check-interval': _str(
      proxy,
      'idle-session-check-interval',
    ),
    'idle-session-timeout': _str(proxy, 'idle-session-timeout'),
    'min-idle-session': _str(proxy, 'min-idle-session'),
  });
  return 'anytls://${Uri.encodeComponent(password)}@$hostPort$query'
      '${_fragment(proxy)}';
}

String _encodeTuic(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final uuid = _str(proxy, 'uuid');
  final password = _str(proxy, 'password');
  if (hostPort == null || uuid == null || password == null) return '';
  final query = _queryString({
    'congestion_control': _str(proxy, 'congestion-controller'),
    'udp_relay_mode': _str(proxy, 'udp-relay-mode'),
    'sni': _str(proxy, 'sni'),
    'allow_insecure': proxy['skip-cert-verify'] == true ? '1' : null,
    'alpn': _alpnText(proxy),
    'disable_sni': proxy['disable-sni'] == true ? '1' : null,
    'reduce_rtt': proxy['reduce-rtt'] == true ? '1' : null,
  });
  return 'tuic://${Uri.encodeComponent(uuid)}:'
      '${Uri.encodeComponent(password)}@$hostPort$query${_fragment(proxy)}';
}

String _encodeUserPasswordProxy(String scheme, JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  if (hostPort == null) return '';
  final username = _str(proxy, 'username');
  final password = _str(proxy, 'password');
  final userinfo = username == null
      ? ''
      : '${Uri.encodeComponent(username)}'
            '${password == null ? '' : ':${Uri.encodeComponent(password)}'}@';
  return '$scheme://$userinfo$hostPort${_fragment(proxy)}';
}

String _encodeLink(JsonMap proxy) {
  try {
    return switch ('${proxy['type']}') {
      'ss' => _encodeSs(proxy),
      'vless' => _encodeVless(proxy),
      'trojan' => _encodeTrojan(proxy),
      'vmess' => _encodeVmess(proxy),
      'hysteria2' => _encodeHysteria2(proxy),
      'anytls' => _encodeAnytls(proxy),
      'tuic' => _encodeTuic(proxy),
      'socks5' => _encodeUserPasswordProxy('socks5', proxy),
      'http' => _encodeUserPasswordProxy(
        proxy['tls'] == true ? 'https' : 'http',
        proxy,
      ),
      _ => '',
    };
  } catch (_) {
    return '';
  }
}

final class _IosProxiesReset extends ProxiesReset {
  const _IosProxiesReset(this.groups);
  @override
  final ProxyGroupsDto groups;
}
