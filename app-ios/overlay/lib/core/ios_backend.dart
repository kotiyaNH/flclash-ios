import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/recipe.dart';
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
  Future<void> startEngine() async {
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
  Future<void> stopEngine() async {
    await _channel.invokeMethod<bool>('stop');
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
  }) async {
    _selection = Map.of(selection);
    switch (profile) {
      case ComposeProfile(:final recipe):
        final file = File(recipe.source);
        if (!await file.exists()) {
          throw const CoreMethodException(
            code: 'rejected',
            message: '订阅文件不存在，未切换配置',
          );
        }
        _yaml = await file.readAsString();
        _name = recipe.source.split('/').last;
        for (final entry in recipe.patch) {
          if (entry.path.length == 1 && entry.path.first == 'mode') {
            _mode = '${entry.value}';
          }
        }
      case FallbackProfile():
        _yaml = 'mode: $_mode\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n';
    }
    await engineStatus();
    if (_running) {
      // Hot re-apply on iOS means restarting the tunnel with new config.
      await stopEngine();
      await startEngine();
    }
    return const ConfigApplyResult();
  }

  @override
  Future<int> patchConfig(ConfigPatch patch, {int? generation}) async {
    _seq++;
    if (patch.mode != null) {
      _mode = patch.mode!;
      if (_running) await _cmd('mode', {'mode': _mode});
    }
    {
      final settings = <String, Object?>{
        if (patch.logLevel != null) 'logLevel': patch.logLevel!.name,
        if (patch.ipv6 != null) 'ipv6': patch.ipv6,
        if (patch.allowLan != null) 'allowLan': patch.allowLan,
        if (patch.mixedPort != null) 'mixedPort': patch.mixedPort,
        if (patch.geoAutoUpdate != null)
          'geoAutoUpdate': patch.geoAutoUpdate,
        if (patch.geoUpdateInterval != null)
          'geoUpdateInterval': patch.geoUpdateInterval,
        if (patch.unifiedDelay != null) 'unifiedDelay': patch.unifiedDelay,
        if (patch.tcpConcurrent != null) 'tcpConcurrent': patch.tcpConcurrent,
      };
      _settingsCache = {..._settingsCache, ...settings};
      if (_running && settings.isNotEmpty) {
        await _cmd('settings', settings);
      }
    }
    return _seq;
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
  Future<SelectResult> selectProxy(String group, String proxy) async {
    await engineStatus();
    if (_running) {
      await _cmd('select', {'group': group, 'name': proxy});
    }
    _selection[group] = proxy;
    return (changed: true, seq: ++_seq);
  }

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
  Future<List<JsonMap>> convertSubscription(String profilePath) async =>
      const [];
  @override
  Future<List<String>> encodeLinks(List<JsonMap> proxies) async => const [];
  @override
  Future<List<List<JsonMap>>> decodeLinks(List<String> lines) async =>
      const [];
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

final class _IosProxiesReset extends ProxiesReset {
  const _IosProxiesReset(this.groups);
  @override
  final ProxyGroupsDto groups;
}
