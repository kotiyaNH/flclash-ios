import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/common/yaml.dart' as yaml_codec;
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final CoreApi api = _IosCoreApi();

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

  /// Closing the backend stops the tunnel: leaving a Packet Tunnel
  /// running after the core is closed would keep routing traffic
  /// through a config nothing owns anymore.
  @override
  Future<CoreLifecycleResult> close() async {
    await (api as _IosCoreApi).shutdown();
    return _done();
  }

  /// Mode as last confirmed by the extension status read-back while
  /// running; while stopped it is the mode the next start applies.
  /// Restart the tunnel so start-time settings (exclusion, DNS,
  /// MTU, kill switch) re-read from preferences take effect now
  /// instead of at the next manual start. No-op when stopped.
  Future<void> reapplyTunnelSettings() async {
    final core = api as _IosCoreApi;
    await core.engineStatus();
    if (!core._running) return;
    await core.stopEngine();
    await core.startEngine();
  }

  Future<({String mode, bool running})> modeSnapshot() async {
    final core = api as _IosCoreApi;
    await core.engineStatus();
    return (mode: core._mode, running: core._running);
  }

  /// One-tap protection check: mode read-back, exit IP/country via the
  /// same outbound probe the dashboard uses, and a DNS lookup whose
  /// answer landing in the fake-ip range (198.18.0.0/15) proves the
  /// core answered DNS locally instead of the physical resolver.
  /// Read-only: changes no setting and switches no mode. Each probe
  /// is time-boxed so the whole check answers within ~10 seconds;
  /// a failed probe reports its error instead of passing silently.
  Future<({
    String mode,
    bool running,
    String? exitIp,
    String? countryCode,
    String? exitError,
    bool? dnsFakeIp,
    String? dnsError,
    int directConns,
    int proxyConns,
    String? connSample,
  })> quickCheck() async {
    final core = api as _IosCoreApi;
    await core.engineStatus();
    final mode = core._mode;
    final running = core._running;

    Future<({String? ip, String? cc, String? error})> probeExit() async {
      try {
        // Direct app-process probe on a fresh connection: it rides
        // the tunnel and obeys the current mode, unlike the
        // dashboard's routed probe whose cached answer survives a
        // mode switch (direct mode kept showing the node exit).
        final result = await core
            ._directOutboundIp(const [], 4000)
            .timeout(const Duration(seconds: 9));
        if (result.error != null && result.error!.isNotEmpty) {
          return (ip: null, cc: null, error: result.error);
        }
        final decoded = jsonDecode(result.body);
        if (decoded is Map) {
          final ip = decoded['ip'];
          final cc = decoded['country_code'] ?? decoded['country'];
          if (ip is String && ip.isNotEmpty) {
            return (
              ip: ip,
              cc: cc is String && cc.isNotEmpty ? cc.toUpperCase() : null,
              error: null,
            );
          }
        }
        return (ip: null, cc: null, error: '出口探测返回无法解析');
      } catch (e) {
        return (ip: null, cc: null, error: '$e');
      }
    }

    Future<({bool? fakeIp, String? error})> probeDns() async {
      try {
        final addresses = await InternetAddress.lookup('example.com')
            .timeout(const Duration(seconds: 4));
        if (addresses.isEmpty) {
          return (fakeIp: null, error: 'DNS 解析无结果');
        }
        final fake = addresses.any((a) {
          final parts = a.address.split('.');
          if (parts.length != 4) return false;
          final first = int.tryParse(parts[0]) ?? -1;
          final second = int.tryParse(parts[1]) ?? -1;
          return first == 198 && (second == 18 || second == 19);
        });
        return (fakeIp: fake, error: null);
      } catch (e) {
        return (fakeIp: null, error: '$e');
      }
    }

    // Self-proof from live connections: how many current
    // connections actually exit DIRECT (exclusion matched) vs
    // via a node, with one sample line. No guessing.
    Future<({int direct, int proxy, String? sample})> probeConns() async {
      try {
        final map = await core._cmdOrNull('connections');
        final raw = map?['connections'];
        var direct = 0, proxy = 0;
        String? sample;
        if (raw is List) {
          for (final c in raw) {
            if (c is! Map) continue;
            final chains = c['chains'];
            final chainText = chains is List
                ? chains.map((e) => '$e').join('>')
                : '';
            final host = '${c['host'] ?? ''}';
            if (chainText.contains('DIRECT')) {
              direct++;
              sample ??= '$host 直连（${c['rule'] ?? ''}）';
            } else if (chainText.isNotEmpty) {
              proxy++;
            }
          }
        }
        return (direct: direct, proxy: proxy, sample: sample);
      } catch (_) {
        return (direct: 0, proxy: 0, sample: null);
      }
    }

    final exitFuture = probeExit();
    final dnsFuture = probeDns();
    final connsFuture = probeConns();
    final exit = await exitFuture;
    final dns = await dnsFuture;
    final conns = await connsFuture;
    return (
      mode: mode,
      running: running,
      exitIp: exit.ip,
      countryCode: exit.cc,
      exitError: exit.error,
      dnsFakeIp: dns.fakeIp,
      dnsError: dns.error,
      directConns: conns.direct,
      proxyConns: conns.proxy,
      connSample: conns.sample,
    );
  }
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
  static const killSwitchKey = 'ios.killSwitch.v2';
  static const accessEnabledKey = 'ios.accessEnabled';
  static const accessTouchedKey = 'ios.accessTouched';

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
      // Exclusion page master switch: off keeps the checked apps
      // stored but sends no excluded domains to the tunnel.
      'excludedDomains': (prefs.getBool(accessEnabledKey) ?? true)
          ? lines(excludedDomainsKey)
          : const <String>[],
      'mtu': prefs.getInt(mtuKey) ?? 1400,
      // Kill switch (NE includeAllNetworks), default off (iOS 27 AppDelegate
      // suppresses it for a start that also carries excludedRoutes,
      // which the system would otherwise ignore under the lock.
      'includeAllNetworks': prefs.getBool(killSwitchKey) ?? false,
    };
  }
}

class _IosCoreApi implements CoreApi {
  _IosCoreApi() {
    // Self-snapshot usage every minute while running: upstream's
    // collect timer depends on core-status plumbing that does not
    // reliably fire on iOS, which left the statistics page at 0
    // while the dashboard totals moved. Queued batches are ingested
    // by the next upstream collect (page open at the latest), with
    // each delta stamped at its own minute for day/week/month sums.
    Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_running) return;
      unawaited(_usageSerialized(() async {
        await _loadUsage();
        if (!_usageStopped) await _snapshotUsage();
      }));
    });
  }

  String _yaml = '';
  // Log ring dedup counts survive resubscription so cleared logs
  // do not replay from the extension ring buffer.
  Map<String, int> _logSeenCounts = {};
  // MRS rule-providers prefetched by the app, name -> base64 bytes,
  // shipped to the extension at start (core TLS roots are broken,
  // it cannot pull them itself).
  Map<String, String> _providerFiles = const {};
  String _name = 'FlClash';
  Map<String, String> _selection = {};
  String _mode = 'rule';
  bool _modePatched = false;
  bool _running = false;
  // Last status snapshot facts testDelay/probes gate on without a
  // per-probe status round trip: configLevel 0 means the extension
  // fell back to an empty config (profile never took effect), and
  // lastError carries why. Refreshed by every engineStatus() poll.
  int? _configLevel;
  String? _statusError;
  // Last start failure, kept for the logs page: once the tunnel is
  // disconnected the extension command channel is unreachable
  // (AppDelegate gates command on connected/connecting and the
  // provider process may already be gone), so without this the
  // logs page shows nothing exactly when start fails. Lines are
  // the failure text plus any startup tail AppDelegate managed to
  // fetch from the extension before it went away.
  List<String> _lastStartFailureLines = const [];
  int _lastStartFailureAt = 0;
  int _seq = 0;
  String _home = '';

  // Local diagnostic ring buffer so start/stop/delay/probe errors
  // always surface in the Logs page even when the tunnel is down.
  final List<LogEntry> _diagLogs = [];
  int _diagLogReadCursor = 0;
  int _nativeLogSeq = 0;
  int _shownFailureAt = 0;
  static const _diagLogLimit = 200;
  final Map<String, int> _lastDiagAt = {};

  void _logDiag(
    String level,
    String text, {
    String? throttleKey,
    Duration throttle = const Duration(seconds: 5),
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (throttleKey != null) {
      final prev = _lastDiagAt[throttleKey];
      if (prev != null && now - prev < throttle.inMilliseconds) return;
      _lastDiagAt[throttleKey] = now;
    }
    _diagLogs.add(LogEntry(level: level, time: now, text: '[iOS] $text'));
    if (_diagLogs.length > _diagLogLimit) {
      final drop = _diagLogs.length - _diagLogLimit;
      _diagLogs.removeRange(0, drop);
      _diagLogReadCursor = (_diagLogReadCursor - drop).clamp(0, _diagLogs.length);
    }
  }

  // Last composed config and everything derived from it locally:
  // offline proxy list, proxy definitions, provider listing and the
  // rule table all read this cache instead of the tunnel, so they
  // keep working (and stay truthful) while the tunnel is off.
  Map<String, Object?>? _configCache;
  List<JsonMap> _providerDefs = const [];
  Recipe? _recipeCache;
  CoreOptionsArg? _optionsCache;
  final Map<String, String> _providerOverrides = {};
  final Map<String, int> _providerUpdatedAt = {};
  bool _cacheRestored = false;

  final Map<String, DelayResult> _delayCache = {};
  final StreamController<List<CoreEventDto>> _events =
      StreamController<List<CoreEventDto>>.broadcast();

  void _emitEvent(CoreEventDto event) {
    if (!_events.isClosed) _events.add([event]);
  }

  void _seedDelay(DelayResult result) {
    final key = '${result.url}\u0000${result.name}';
    if (_delayCache[key]?.value == result.value) return;
    _delayCache[key] = result;
    _emitEvent(DelayEvent(result));
  }

  Future<void> _chain = Future<void>.value();

  /// Lifecycle mutations run one at a time in call order, so a hot
  /// re-apply cannot interleave with a start/stop/select/patch.
  Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _chain.then((_) => op());
    _chain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // Derived from the composed profile at apply time (ipv6, log-level,
  // sniffer.enable), never hard-coded over it: a fixed ipv6:true /
  // logLevel here used to override every subscription. ipv6 defaults
  // to false when the profile does not say; logLevel/sniffing stay
  // absent so the tunnel keeps its own default. Keys the user set
  // through patchConfig are remembered and derivation leaves them
  // alone.
  Map<String, Object?> _settingsCache = {'ipv6': false};
  final Set<String> _patchedSettingKeys = {};

  // Usage differential accounting. Extension totals are per tunnel run;
  // a take snapshots the delta since the last acked totals into a batch
  // queue. The head batch is returned again until acked (the upstream
  // database dedups by batch id, so a re-take after ingest-but-no-ack
  // cannot double-count), and later snapshots queue behind it instead
  // of being merged into a batch that may already be ingested. Queue,
  // bases and the id counter persist in SharedPreferences, so an app
  // kill between ingest and ack replays the same batch id.
  int _usageBaseUp = 0;
  int _usageBaseDown = 0;
  int _usageBaseDirectUp = 0;
  int _usageBaseDirectDown = 0;
  int _usageBaseProxyUp = 0;
  int _usageBaseProxyDown = 0;
  bool _usageSplitKnown = false;
  bool _usageStopped = false;
  int _usageLastId = 0;
  final List<
    ({
      UsageBatch batch,
      int totalUp,
      int totalDown,
      int directUp,
      int directDown,
      int proxyUp,
      int proxyDown,
    })
  >
  _usageQueue = [];
  bool _usageLoaded = false;
  Future<void> _usageChain = Future<void>.value();

  Future<T> _usageSerialized<T>(Future<T> Function() op) {
    final result = _usageChain.then((_) => op());
    _usageChain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Map<String, Object?>> _cmd(
    String cmd, [
    Map<String, Object?> args = const {},
    Duration timeout = const Duration(seconds: 15),
  ]) async {
    final raw = await _channel
        .invokeMapMethod<String, Object?>('command', {'cmd': cmd, ...args})
        .timeout(timeout);
    final map = raw ?? const <String, Object?>{};
    if (map['ok'] != true) {
      throw CoreMethodException(
        code: 'core_unavailable',
        message: '${map['error'] ?? 'tunnel command failed: $cmd'}',
      );
    }
    return map;
  }

  Future<Map<String, Object?>?> _cmdOrNull(
    String cmd, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await _cmd(cmd, args);
    } catch (_) {
      return null;
    }
  }

  int _int(Object? v) => v is num ? v.toInt() : 0;

  @override
  Future<void> init({required String home, int? sdkInt}) async {
    _home = home;
    await _restoreCache();
  }

  @override
  Future<void> releaseMemory() async {}

  @override
  Future<CoreStats> stats({StatsView? view}) async =>
      const CoreStats(rss: 0);

  /// Static truth table, mirroring the local validator's whitelists
  /// (_proxyTypes/_transports/_ruleTypes/_ssPlugins below) so the UI
  /// never offers a type apply would then refuse, nor hides one it
  /// accepts. Empty lists here used to read as "supports nothing".
  @override
  Future<CapabilitiesInfo> capabilities() async => CapabilitiesInfo(
    implementation: 'concord-ios',
    version: 'ios',
    proxyTypes: _proxyTypes.toList(),
    transports: _transports.toList(),
    ruleTypes: _ruleTypes.toList(),
    ssPlugins: _ssPlugins.toList(),
    congestionControllers: const ['bbr', 'cubic', 'new_reno'],
    features: const Features(),
  );

  @override
  Future<List<WarningInfo>> lastWarnings() async => const [];

  @override
  Future<void> debugCrash() async {}

  @override
  Future<EngineStatus> engineStatus() async {
    // NE connection state is ground truth: extension status can
    // lag/report coreStarted after NE dropped, inverting the UI
    // toggle (off shown on, tap-to-close actually starts).
    Map<String, Object?>? ne;
    try {
      ne = await _channel.invokeMapMethod<String, Object?>('neStatus');
    } catch (_) {}
    final neState = ne?['status'] as String?;
    final status = await _cmdOrNull('status');
    final running = (neState == 'disconnected' || neState == 'invalid' ||
            neState == 'disconnecting')
        ? false
        : status?['running'] == true;
    _running = running;
    final statusMode = status?['mode'];
    if (running &&
        statusMode is String &&
        const {'rule', 'global', 'direct'}.contains(statusMode)) {
      _mode = statusMode;
    }
    _configLevel = status?['configLevel'] is num
        ? _int(status?['configLevel'])
        : null;
    final lastError = status?['lastError'];
    _statusError = lastError is String && lastError.isNotEmpty
        ? lastError
        : null;
    // configLevel 0 = fallback empty config: the tunnel is up but
    // the profile never took effect. Reporting plain running hid
    // that behind dead delay/probe/traffic readings; report failed
    // with the extension's error as a fault instead.
    if (running && _configLevel == 0) {
      return EngineStatus(
        state: EngineState.failed,
        kind: 'config_fallback',
        faults: [
          ServiceFault(
            service: FaultService.tun,
            reason: FaultReason.other,
            message: _statusError ?? '配置未生效，隧道以空配置保活',
          ),
        ],
      );
    }
    return EngineStatus(
      state: running
          ? EngineState.running
          : (_yaml.isEmpty ? EngineState.created : EngineState.configured),
    );
  }

  /// Gate for delay/probe calls, from the cached status snapshot
  /// (no per-probe engineStatus round trip: a 32-node sweep used to
  /// fire 32 status polls at the extension before testing).
  /// tunnel_off/config_not_effective are not core_unavailable: the
  /// upstream delay sweep treats core_unavailable as a silent cancel
  /// (debug log only), so a VPN-off test used to end with no prompt
  /// and stale red readings. The overlay patch in apply_overlay.py
  /// turns these two codes into one visible banner per sweep.
  void _requireEffectiveConfig(String action) {
    if (!_running) {
      final msg = 'VPN 未开启，请先开启 VPN 再$action';
      _logDiag('warning', msg, throttleKey: 'offline:$action');
      throw CoreMethodException(
        code: 'tunnel_off',
        message: msg,
      );
    }
    if (_configLevel == 0) {
      final msg =
          '配置未生效，无法$action，请关闭后重新开启 VPN'
          '${_statusError == null ? '' : '：$_statusError'}';
      _logDiag('error', msg, throttleKey: 'fallback:$action');
      throw CoreMethodException(
        code: 'config_not_effective',
        message: msg,
      );
    }
  }

  Future<void>? _probeStatusRefresh;
  DateTime? _probeStatusRefreshedAt;

  /// Refresh the cached running flag before a delay probe, coalesced
  /// across a sweep: _running goes stale when the VPN is turned off
  /// outside the app (system Settings, another VPN), and the gate
  /// above would then let probes through to fail as red node
  /// readings. While off this always re-checks (the status command
  /// fails fast in the app process, never reaching the extension),
  /// so turning the VPN on and testing right away is not blocked by
  /// a cached off; while on, one refresh covers a 2s sweep window.
  Future<void> _refreshStatusForProbe() async {
    final refreshedAt = _probeStatusRefreshedAt;
    if (_running &&
        refreshedAt != null &&
        DateTime.now().difference(refreshedAt) <
            const Duration(seconds: 2)) {
      return;
    }
    var refresh = _probeStatusRefresh;
    if (refresh == null) {
      refresh = engineStatus().then<void>((_) {});
      _probeStatusRefresh = refresh;
      unawaited(
        refresh.then<void>(
          (_) {
            if (identical(_probeStatusRefresh, refresh)) {
              _probeStatusRefresh = null;
            }
          },
          onError: (_) {
            if (identical(_probeStatusRefresh, refresh)) {
              _probeStatusRefresh = null;
            }
          },
        ),
      );
    }
    await refresh;
    _probeStatusRefreshedAt = DateTime.now();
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
  Future<void> logoutTailnet() => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 Tailscale',
  );
  @override
  Future<void> loginTailnet() => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 Tailscale',
  );
  @override
  Future<MeshPingResult> pingPeer(
    String addr, {
    required Duration timeout,
  }) => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 Tailscale',
  );

  void _recordStartFailure(String error, List<String> startupTail) {
    _lastStartFailureAt = DateTime.now().millisecondsSinceEpoch;
    _lastStartFailureLines = [
      for (final line in startupTail)
        if (line.trim().isNotEmpty) line,
      '隧道开启失败：$error',
    ];
  }

  @override
  Future<void> startEngine() => _serialized(_startEngine);

  Future<void> _startEngine() async {
    await engineStatus();
    if (_running) return;
    if (_yaml.isEmpty) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '尚未应用配置，无法开启隧道',
      );
    }
    final settings = await IosTunnelSettings.load();
    // A hung extension must not hang the lifecycle queue forever,
    // but the budget must cover a real cold start: the extension
    // seeds geo files, starts the core, applies the profile
    // (HTTP providers may fetch) and only then calls the NE
    // completion handler. The old 30s here raced AppDelegate's
    // own 30s deadline, which then stopped a still-connecting
    // tunnel — a slow-but-healthy start could never succeed and
    // left no reachable logs behind. AppDelegate now waits up
    // to 110s; keep headroom above it.
    final Map<String, Object?>? result;
    try {
      result = await _channel
          .invokeMapMethod<String, Object?>('start', {
            'configYAML': _yaml,
            'name': _name,
            'mode': _mode,
            'selectedProxies': _selection,
            'settings': _settingsCache,
            'providerFiles': _providerFiles,
            ...settings,
          })
          .timeout(const Duration(seconds: 120));
    } on TimeoutException {
      await engineStatus();
      _recordStartFailure('隧道开启超时（120 秒内未连接）', const []);
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: '隧道开启超时',
      );
    }
    if (result?['ok'] != true) {
      final error = '${result?['error'] ?? '隧道开启失败'}';
      final tail = result?['startupLogs'];
      _recordStartFailure(error, [
        if (tail is List)
          for (final line in tail) '$line',
      ]);
      throw CoreMethodException(
        code: 'core_unavailable',
        message: error,
      );
    }
    _lastStartFailureLines = const [];
    _running = true;
    // New run, new totals. Queued unacked batches from the old run stay
    // queued (their deltas were already snapshotted); only the bases
    // for future deltas reset.
    await _usageSerialized(() async {
      await _loadUsage();
      _usageBaseUp = 0;
      _usageBaseDown = 0;
      _usageBaseDirectUp = 0;
      _usageBaseDirectDown = 0;
      _usageBaseProxyUp = 0;
      _usageBaseProxyDown = 0;
      _usageSplitKnown = false;
      _usageStopped = false;
      await _saveUsage();
    });
  }

  @override
  Future<void> stopEngine() => _serialized(_stopEngine);

  /// Backend close: stop the tunnel if it is actually running
  /// (re-read first, the cached flag may be stale after a restart).
  Future<void> shutdown() => _serialized(() async {
    await engineStatus();
    if (_running) await _stopEngine();
  });

  Future<void> _stopEngine() async {
    await engineStatus();
    // Snapshot the run's remaining delta before the totals vanish with
    // the extension; it queues behind any unacked batch.
    if (_running) {
      await _usageSerialized(() async {
        await _loadUsage();
        if (!_usageStopped) await _snapshotUsage();
      });
    }
    final Map<String, Object?>? result;
    try {
      result = await _channel
          .invokeMapMethod<String, Object?>('stop')
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      await engineStatus();
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: '隧道停止超时',
      );
    }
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
    final prevConfigCache = _configCache;
    final prevProviderDefs = _providerDefs;
    final prevProviderFiles = _providerFiles;
    final prevRecipeCache = _recipeCache;
    final prevOptionsCache = _optionsCache;
    final prevDigest = prevYaml.isEmpty ? null : _digestOf(prevYaml);
    var wasRunning = false;
    try {
      switch (profile) {
        case ComposeProfile(:final recipe):
          final composed = await _compose(
            recipe,
            overrides: _providerOverrides,
          );
          _yaml = composed.yaml;
          _name = composed.name;
          if (composed.mode != null && !_modePatched) _mode = composed.mode!;
          _configCache = composed.config;
          _providerDefs = composed.providers;
          _providerFiles = composed.providerFiles;
          _recipeCache = recipe;
          _deriveSettings(composed.config);
        case FallbackProfile():
          _yaml =
              'mode: $_mode\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n';
          _name = 'FlClash';
          _configCache = {
            'mode': _mode,
            'proxies': <Object?>[],
            'proxy-groups': <Object?>[],
            'rules': ['MATCH,DIRECT'],
          };
          _providerDefs = const [];
          _providerFiles = const {};
          _recipeCache = null;
          _deriveSettings(_configCache!);
      }
      _selection = Map.of(selection);
      _optionsCache = options;
      if (options.testUrl.isNotEmpty) {
        _settingsCache = {..._settingsCache, 'testUrl': options.testUrl};
      }
      await engineStatus();
      wasRunning = _running;
      if (_running) {
        // Same composed config (SHA-256), same mode/selection/
        // settings: the tunnel already runs exactly this, restarting
        // would only drop every connection for nothing.
        final unchanged =
            prevDigest != null &&
            prevDigest == _digestOf(_yaml) &&
            prevMode == _mode &&
            _deepEquals(prevSelection, _selection) &&
            _deepEquals(prevSettingsCache, _settingsCache);
        if (!unchanged) {
          // Hot re-apply on iOS means restarting the tunnel.
          await _stopEngine();
          await _startEngine();
        }
      }
    } catch (_) {
      _yaml = prevYaml;
      _name = prevName;
      _mode = prevMode;
      _selection = prevSelection;
      _settingsCache = prevSettingsCache;
      _configCache = prevConfigCache;
      _providerDefs = prevProviderDefs;
      _providerFiles = prevProviderFiles;
      _recipeCache = prevRecipeCache;
      _optionsCache = prevOptionsCache;
      // The new config failed after the old tunnel was stopped:
      // bring the old tunnel back instead of leaving the user with
      // no tunnel and a config that claims the old profile.
      if (wasRunning && prevYaml.isNotEmpty) {
        try {
          await engineStatus();
          if (!_running) await _startEngine();
        } catch (_) {
          // Restore failed too; the original error is the one to
          // report, and engineStatus stays truthful about the rest.
        }
      }
      rethrow;
    }
    await _persistCache();
    return ConfigApplyResult(digest: _digestOf(_yaml));
  }

  /// Derives tunnel settings from the composed profile: ipv6 (false
  /// when the profile does not say), log-level and sniffer.enable
  /// (absent key when the profile does not say, so the tunnel keeps
  /// its default). A key the user explicitly patched wins over the
  /// profile and is not overwritten by derivation.
  void _deriveSettings(Map<String, Object?> config) {
    final next = {..._settingsCache};
    if (!_patchedSettingKeys.contains('ipv6')) {
      next['ipv6'] = config['ipv6'] == true;
    }
    if (!_patchedSettingKeys.contains('logLevel')) {
      final level = config['log-level'];
      if (level is String && level.isNotEmpty) {
        next['logLevel'] = level.toLowerCase();
      } else {
        next.remove('logLevel');
      }
    }
    if (!_patchedSettingKeys.contains('sniffing')) {
      final sniffer = config['sniffer'];
      if (sniffer is Map && sniffer['enable'] is bool) {
        next['sniffing'] = sniffer['enable'];
      } else {
        next.remove('sniffing');
      }
    }
    _settingsCache = next;
  }

  /// Composes the profile locally the way the Core would: recipe.patch
  /// applied in order, file providers inlined (the tunnel sandbox cannot
  /// reach the app container), outbound references resolved. A bound
  /// script cannot run here, so it refuses instead of silently dropping
  /// the transform the user configured. HTTP providers are
  /// prefetched by the app and inlined (see _prefetchHttpProviders);
  /// only ones the app cannot fetch stay for the tunnel core.
  Future<
    ({
      String yaml,
      String name,
      String? mode,
      Map<String, Object?> config,
      List<JsonMap> providers,
      Map<String, String> providerFiles,
    })
  >
  _compose(
    Recipe recipe, {
    Map<String, String> overrides = const {},
  }) async {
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
    // Snapshot providers before inlining removes the file ones: the
    // provider list must still name them after apply.
    final providers = _providerSnapshot(config, recipe);
    final prefetched = await _prefetchHttpProviders(providers, overrides);
    final effective = prefetched.overrides;
    // MRS sets cannot inline as text; point them at files the
    // extension writes from providerFiles before config.apply.
    final ruleProviders = config['rule-providers'];
    if (ruleProviders is Map<String, Object?>) {
      for (final entry in ruleProviders.entries) {
        final provider = entry.value;
        if (provider is Map<String, Object?> &&
            prefetched.files.containsKey(entry.key)) {
          final safe = entry.key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
          provider['type'] = 'file';
          provider['path'] = './rules/$safe.mrs';
          provider.remove('url');
          provider.remove('interval');
        }
      }
    }
    final providerFiles = Map<String, String>.of(prefetched.files);
    await _inlineFileProviders(
      config,
      recipe,
      overrides: effective,
      providerFiles: providerFiles,
      onWarning: (text) => _logDiag('warning', text),
    );
    _resolveOutboundRefs(config);
    _validateComposed(config);
    final mode = config['mode'];
    return (
      yaml: yaml_codec.yaml.encode(config),
      name: recipe.source.split('/').last,
      mode: mode is String && const {'rule', 'global', 'direct'}.contains(mode)
          ? mode
          : null,
      config: config,
      providers: providers,
      providerFiles: providerFiles,
    );
  }

  /// HTTP providers are fetched by the app (system TLS roots) and
  /// inlined, instead of letting the tunnel core fetch them during
  /// config.apply: on a fresh container the core's first fetch runs
  /// before the tunnel is up, direct, and its bundled roots reject
  /// the peer certificate ("initial rule provider ... invalid peer
  /// certificate"), leaving RULE-SET rules empty so traffic falls
  /// through to MATCH,DIRECT. Cache wins when present; a failed
  /// download keeps the HTTP provider for the core (no worse than
  /// before) and never blocks applying the config.
  Future<({Map<String, String> overrides, Map<String, String> files})>
  _prefetchHttpProviders(
    List<JsonMap> providers,
    Map<String, String> overrides,
  ) async {
    final effective = Map<String, String>.of(overrides);
    final files = <String, String>{};
    final pending = [
      for (final def in providers)
        if ('${def['vehicleType']}' == 'HTTP' &&
            !effective.containsKey('${def['name']}') &&
            '${def['url'] ?? ''}'.isNotEmpty)
          def,
    ];
    if (pending.isEmpty) return (overrides: effective, files: files);
    await Future.wait([
      for (final def in pending)
        _prefetchOneProvider(def, effective, files),
    ]);
    return (overrides: effective, files: files);
  }

  Future<void> _prefetchOneProvider(
    JsonMap def,
    Map<String, String> effective,
    Map<String, String> files,
  ) async {
    final name = '${def['name']}';
    try {
      // MRS is binary: download/cache the bytes and ship them to
      // the extension as a file instead of inlining text. Without
      // this the core pulls MRS itself and its broken TLS roots
      // fail every open (device log 2027-01-02).
      if ('${def['format'] ?? ''}' == 'mrs') {
        List<int>? bytes;
        final path = '${def['path'] ?? ''}';
        if (path.isNotEmpty && await File(path).exists()) {
          bytes = await File(path).readAsBytes();
          if (!_isMrsBytes(bytes)) bytes = null;
        }
        if (bytes == null) {
          bytes = await _downloadBytes('${def['url']}')
              .timeout(const Duration(seconds: 25));
          if (!_isMrsBytes(bytes)) {
            throw const CoreMethodException(
              code: 'rejected',
              message: 'MRS 规则集内容不合法',
            );
          }
          if (path.isNotEmpty) {
            final file = File(path);
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes, flush: true);
          }
          _providerUpdatedAt[name] =
              DateTime.now().millisecondsSinceEpoch;
        }
        if (bytes.length > 2 * 1024 * 1024) {
          _logDiag('warning', 'provider「$name」过大，保留核心拉取');
          return;
        }
        files[name] = base64Encode(bytes);
        return;
      }
      String? text;
      final path = '${def['path'] ?? ''}';
      if (path.isNotEmpty) {
        final cached = File(path);
        if (await cached.exists()) {
          final cachedText = await cached.readAsString();
          if (cachedText.trim().isNotEmpty) text = cachedText;
        }
      }
      if (text == null) {
        final headers = <String, String>{};
        final definition = def['definition'];
        if (definition is Map && definition['header'] is Map) {
          for (final entry in (definition['header'] as Map).entries) {
            final value = entry.value;
            headers['${entry.key}'] = value is List
                ? value.join(', ')
                : '$value';
          }
        }
        final bytes = await _downloadBytes(
          '${def['url']}',
          headers: headers,
        ).timeout(const Duration(seconds: 25));
        text = _decodeProviderBytes(name, bytes);
        _validateProviderContent(def, text);
        if (path.isNotEmpty) {
          final file = File(path);
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes, flush: true);
        }
        _providerUpdatedAt[name] = DateTime.now().millisecondsSinceEpoch;
      }
      // Inlining expands the payload into the config sent via
      // providerConfiguration; keep oversized sets on HTTP so the
      // config cannot blow the channel limit.
      if (text.length > 4 * 1024 * 1024) {
        _logDiag('warning', 'provider「$name」过大，保留核心拉取');
        return;
      }
      effective[name] = text;
    } catch (error) {
      _logDiag(
        'warning',
        'provider「$name」App 侧预下载失败，保留核心拉取：$error',
        throttleKey: 'prefetch-$name',
        throttle: const Duration(minutes: 5),
      );
    }
  }

  List<JsonMap> _providerSnapshot(
    Map<String, Object?> config,
    Recipe recipe,
  ) {
    final out = <JsonMap>[];
    void collect(String section, String kind) {
      final providers = config[section];
      if (providers is! Map) return;
      for (final entry in providers.entries) {
        final definition = entry.value;
        if (definition is! Map) continue;
        final name = '${entry.key}';
        final type = '${definition['type'] ?? ''}'.toLowerCase();
        final vehicle = switch (type) {
          'http' => 'HTTP',
          'file' => 'File',
          'inline' => 'Inline',
          _ when definition['url'] != null => 'HTTP',
          _ when definition['payload'] != null => 'Inline',
          _ => 'File',
        };
        out.add({
          'name': name,
          'kind': kind,
          'vehicleType': vehicle,
          'url': '${definition['url'] ?? ''}',
          'path': vehicle == 'Inline'
              ? ''
              : _providerPath(name, definition, recipe, kind, vehicle),
          'behavior': '${definition['behavior'] ?? ''}',
          'format': '${definition['format'] ?? ''}',
          'definition': _deepCopy(definition),
        });
      }
    }

    collect('proxy-providers', 'proxy');
    collect('rule-providers', 'rule');
    return out;
  }

  String _providerPath(
    String name,
    Map<dynamic, dynamic> definition,
    Recipe recipe,
    String kind,
    String vehicle,
  ) {
    if (vehicle == 'HTTP') return _providerCachePath(name, kind);
    final path = definition['path'];
    if (path is String && path.startsWith('/')) return path;
    final dir = recipe.providers;
    if (dir != null && path is String) return '$dir/$path';
    if (dir != null) return '$dir/$kind/$name.yaml';
    return path is String ? path : '';
  }

  String _providerCachePath(String name, String kind) {
    if (_home.isEmpty) return '';
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final dir = kind == 'rule' ? 'rules' : 'proxies';
    return '$_home/providers/$dir/$safe.yaml';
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
        // confirmed=false only means read-back failed; core.patch
        // already succeeded, throwing would revert the UI switch.
        // Existing connections keep their old route (a browser
        // connection opened in rule mode stayed on the node exit
        // after switching to direct), so close them and force
        // routed probes to re-measure under the new mode.
        try {
          await _cmd('closeAllConnections');
        } catch (_) {}
        _bumpRoute();
      } else {
        _mode = patch.mode!;
      }
      _modePatched = true;
    }
    if (settings.isNotEmpty) {
      _patchedSettingKeys.addAll(settings.keys);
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
      ipv6: _settingsCache['ipv6'] == true,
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
    // A real compose, same as apply: patch, file-provider inlining,
    // outbound resolution and validation. A profile the tunnel would
    // refuse is refused here, not previewed as healthy.
    final composed = await _compose(recipe, overrides: _providerOverrides);
    final config = composed.config;
    List<OutboundRef> refs(String key) {
      final list = config[key];
      if (list is! List) return const [];
      return [
        for (final item in list)
          if (item is Map && item['name'] != null)
            OutboundRef(name: '${item['name']}', type: '${item['type'] ?? ''}'),
      ];
    }

    final rules = config['rules'];
    final ruleTexts = rules is List
        ? [for (final rule in rules) if (rule is String) rule]
        : const <String>[];
    return ProfilePreview(
      proxies: refs('proxies'),
      proxyGroups: refs('proxy-groups'),
      rules: ruleTexts.length,
      matchRules: [
        for (final rule in ruleTexts)
          if (_ruleTypeOf(rule) == 'MATCH') rule,
      ],
      digest: _digestOf(composed.yaml),
      document: document ? composed.yaml : null,
    );
  }

  @override
  Future<void> clearEffect(int profileId) async {}

  ProxyGroupsDto _groupsFrom(Map<String, Object?> map) {
    final groupsRaw = map['groups'];
    final groups = <GroupInfo>[];
    final nodes = <NodeInfo>[];
    final seenNodes = <String>{};
    // A nested group is a member, not a node: listing it as a node
    // makes the UI offer it for delay tests and node actions.
    final groupNames = <String>{
      if (groupsRaw is List)
        for (final g in groupsRaw)
          if (g is Map && g['name'] != null) '${g['name']}',
    };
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
              final type = '${m['type'] ?? ''}';
              if (!groupNames.contains(name) &&
                  !_groupTypes.contains(type.toLowerCase()) &&
                  seenNodes.add(name)) {
                nodes.add(
                  NodeInfo(
                    name: name,
                    type: type,
                    provider: m['provider'] == null
                        ? null
                        : '${m['provider']}',
                  ),
                );
              }
              final delay = _memberDelay(m);
              if (delay != null) {
                _seedDelay(
                  DelayResult(
                    name: name,
                    url: '${g['testUrl'] ?? _settingsCache['testUrl'] ?? ''}',
                    value: delay,
                  ),
                );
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
            hidden: g['hidden'] == true,
            icon: '${g['icon'] ?? ''}',
            emptyFallback: '${g['emptyFallback'] ?? g['empty-fallback'] ?? 'DIRECT'}',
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

  int? _memberDelay(Map<dynamic, dynamic> member) {
    final direct = member['delay'];
    if (direct is num) return direct.toInt();
    final history = member['history'];
    if (history is List && history.isNotEmpty) {
      final last = history.last;
      if (last is Map && last['delay'] is num) {
        return (last['delay'] as num).toInt();
      }
      if (last is num) return last.toInt();
    }
    return null;
  }

  /// The proxy page while the tunnel is off: groups and nodes from
  /// the last composed config, selections from the app's own table.
  Future<ProxyGroupsDto> _offlineGroups() async {
    await _restoreCache();
    final config = _configCache;
    if (config == null) return const ProxyGroupsDto();
    final nodes = <NodeInfo>[];
    final nodeNames = <String>[];
    final proxies = config['proxies'];
    if (proxies is List) {
      for (final item in proxies) {
        if (item is Map && item['name'] != null) {
          final name = '${item['name']}';
          nodeNames.add(name);
          nodes.add(NodeInfo(name: name, type: '${item['type'] ?? ''}'));
        }
      }
    }
    // Nodes behind HTTP providers are known once their content has
    // been downloaded or side-loaded into the local cache.
    final providerNodes = <String, List<String>>{};
    for (final def in _providerDefs) {
      if (def['kind'] != 'proxy') continue;
      final names = await _cachedProviderProxyNames(def);
      providerNodes['${def['name']}'] = names;
      for (final name in names) {
        if (!nodeNames.contains(name)) {
          nodeNames.add(name);
          nodes.add(NodeInfo(name: name, type: '', provider: '${def['name']}'));
        }
      }
    }
    final groups = <GroupInfo>[];
    final rawGroups = config['proxy-groups'];
    if (rawGroups is List) {
      for (final raw in rawGroups) {
        if (raw is! Map || raw['name'] == null) continue;
        final name = '${raw['name']}';
        final members = <String>[
          if (raw['proxies'] is List)
            for (final member in raw['proxies'] as List) '$member',
        ];
        final use = raw['use'];
        if (use is List) {
          for (final item in use) {
            members.addAll(providerNodes['$item'] ?? const []);
          }
        }
        if (raw['include-all'] == true ||
            raw['include-all-proxies'] == true) {
          members.addAll(nodeNames);
        }
        if (raw['include-all-providers'] == true) {
          members.addAll(providerNodes.values.expand((names) => names));
        }
        var pool = members.toSet().toList();
        final filter = raw['filter'];
        final exclude = raw['exclude-filter'];
        if (filter is String && filter.isNotEmpty) {
          final candidates = pool.isEmpty ? nodeNames : pool;
          pool = [
            for (final member in candidates)
              if (_filterMatches(filter, member)) member,
          ];
        }
        if (exclude is String && exclude.isNotEmpty) {
          pool = [
            for (final member in pool)
              if (!_filterMatches(exclude, member)) member,
          ];
        }
        final selected = _selection[name];
        groups.add(
          GroupInfo(
            name: name,
            type: '${raw['type'] ?? 'select'}',
            now: selected != null && pool.contains(selected)
                ? selected
                : (pool.isEmpty ? '' : pool.first),
            all: pool,
            testUrl: '${raw['url'] ?? _settingsCache['testUrl'] ?? ''}',
            hidden: raw['hidden'] == true,
            icon: '${raw['icon'] ?? ''}',
            emptyFallback: '${raw['empty-fallback'] ?? 'DIRECT'}',
          ),
        );
      }
    }
    if (!groups.any((group) => group.name == 'GLOBAL')) {
      final all = [...nodeNames, for (final group in groups) group.name];
      final selected = _selection['GLOBAL'];
      groups.add(
        GroupInfo(
          name: 'GLOBAL',
          type: 'select',
          now: selected != null && all.contains(selected)
              ? selected
              : (all.isEmpty ? 'DIRECT' : all.first),
          all: all.isEmpty ? const ['DIRECT'] : all,
          testUrl: '${_settingsCache['testUrl'] ?? ''}',
          hidden: false,
          icon: '',
          emptyFallback: 'DIRECT',
        ),
      );
    }
    return ProxyGroupsDto(
      order: [for (final group in groups) group.name],
      groups: groups,
      nodes: nodes,
    );
  }

  String _groupSignature(GroupInfo group) =>
      '${group.type}\u0000${group.now}\u0000${group.all?.join(',')}'
      '\u0000${group.testUrl}\u0000${group.hidden}\u0000${group.icon}'
      '\u0000${group.emptyFallback}';

  String _nodeSignature(NodeInfo node) =>
      '${node.type}\u0000${node.provider}';

  /// Delta between two listings, null when nothing changed. A name
  /// that moved between group and node is removed and re-listed,
  /// matching ProxyBook's contract.
  ProxyDelta? _groupsDelta(ProxyGroupsDto prev, ProxyGroupsDto next) {
    final prevGroups = {for (final g in prev.groups) g.name: g};
    final prevNodes = {for (final n in prev.nodes) n.name: n};
    final nextGroupNames = {for (final g in next.groups) g.name};
    final nextNodeNames = {for (final n in next.nodes) n.name};
    final changedGroups = [
      for (final g in next.groups)
        if (prevGroups[g.name] == null ||
            _groupSignature(prevGroups[g.name]!) != _groupSignature(g))
          g,
    ];
    final changedNodes = [
      for (final n in next.nodes)
        if (prevNodes[n.name] == null ||
            _nodeSignature(prevNodes[n.name]!) != _nodeSignature(n))
          n,
    ];
    final removed = <String>[
      for (final name in prevGroups.keys)
        if (!nextGroupNames.contains(name)) name,
      for (final name in prevNodes.keys)
        if (!nextNodeNames.contains(name) &&
            !nextGroupNames.contains(name))
          name,
    ];
    final orderChanged = !_deepEquals(prev.order, next.order);
    if (changedGroups.isEmpty &&
        changedNodes.isEmpty &&
        removed.isEmpty &&
        !orderChanged) {
      return null;
    }
    return ProxyDelta(
      order: orderChanged ? next.order : null,
      groups: changedGroups,
      nodes: changedNodes,
      removed: removed,
    );
  }

  @override
  Stream<ProxyUpdate> watchProxies() async* {
    ProxyGroupsDto? last;
    while (true) {
      final map = await _cmdOrNull('proxies');
      var dto = map == null ? null : _groupsFrom(map);
      if (dto == null || dto.groups.isEmpty) {
        // Tunnel off (or answering with its empty fallback): the
        // composed config is the honest listing.
        final offline = await _offlineGroups();
        if (offline.groups.isNotEmpty) dto = offline;
      }
      dto ??= const ProxyGroupsDto();
      if (last == null) {
        yield _IosProxiesReset(dto);
      } else {
        // Polls mostly change one group's now: send the delta, not
        // a full reset that rebuilds the whole proxy page.
        final delta = _groupsDelta(last, dto);
        if (delta != null) yield ProxiesChanged(delta);
      }
      last = dto;
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }

  @override
  Future<SelectResult> selectProxy(String group, String proxy) =>
      _serialized(() async {
        await engineStatus();
        if (!_running && proxy.isNotEmpty) {
          // Offline selection is stored for the next start; refuse a
          // group/member the composed config does not define when
          // membership is fully known locally. Groups fed by HTTP
          // providers cannot be checked here and pass through.
          final offline = await _offlineGroups();
          GroupInfo? known;
          for (final item in offline.groups) {
            if (item.name == group) known = item;
          }
          final hasRemoteProviders = _providerDefs.any(
            (def) => def['kind'] == 'proxy' && def['vehicleType'] == 'HTTP',
          );
          if (known == null && offline.groups.isNotEmpty) {
            throw CoreMethodException(
              code: 'rejected',
              message: '代理组「$group」不存在，未切换',
            );
          }
          if (known != null &&
              !hasRemoteProviders &&
              !(known.all?.contains(proxy) ?? false)) {
            throw CoreMethodException(
              code: 'rejected',
              message: '代理组「$group」没有节点「$proxy」，未切换',
            );
          }
        }
        // Pass the extension's changed/seq through when it reports
        // them; offline (or an extension that does not), changed is
        // whether the stored selection actually moves. Always
        // claiming changed:true made no-op selects look effective.
        final previous = _selection[group];
        bool? reportedChanged;
        int? reportedSeq;
        if (_running) {
          final resp = await _cmd('select', {'group': group, 'name': proxy});
          if (resp['changed'] is bool) {
            reportedChanged = resp['changed'] as bool;
          }
          if (resp['seq'] is num) reportedSeq = _int(resp['seq']);
        }
        if (proxy.isEmpty) {
          _selection.remove(group);
        } else {
          _selection[group] = proxy;
        }
        final changed =
            reportedChanged ?? (previous != (proxy.isEmpty ? null : proxy));
        if (reportedSeq != null && reportedSeq > _seq) {
          _seq = reportedSeq;
        } else {
          _seq++;
        }
        return (changed: changed, seq: _seq);
      });

  @override
  Future<JsonMap?> proxyDefinition(String name) async {
    await _restoreCache();
    final proxies = _configCache?['proxies'];
    if (proxies is List) {
      for (final item in proxies) {
        if (item is Map && '${item['name']}' == name) {
          return _deepCopy(item) as JsonMap;
        }
      }
    }
    for (final def in _providerDefs) {
      if (def['kind'] != 'proxy') continue;
      for (final proxy in await _cachedProviderProxies(def)) {
        if ('${proxy['name']}' == name) return proxy;
      }
    }
    return null;
  }

  // Delay probes share one semaphore: upstream sweeps fire up to 32
  // testDelay calls at once, and 32 concurrent commands crush the
  // extension (50 MiB, single command channel). Four at a time
  // matches the extension's own group-test concurrency.
  final Map<String, String> _delayErrors = {};
  int _delayInFlight = 0;
  final List<Completer<void>> _delayWaiters = [];

  Future<void> _acquireDelaySlot() async {
    if (_delayInFlight < 4) {
      _delayInFlight++;
      return;
    }
    final waiter = Completer<void>();
    _delayWaiters.add(waiter);
    await waiter.future;
  }

  void _releaseDelaySlot() {
    if (_delayWaiters.isNotEmpty) {
      // Hand the slot straight to the next waiter; the in-flight
      // count stays where it is.
      _delayWaiters.removeAt(0).complete();
    } else {
      _delayInFlight--;
    }
  }

  @override
  Future<DelayResult> testDelay(
    String proxy, {
    String? url,
    int? timeout,
    Future<void>? abort,
  }) async {
    // A fabricated -2 reads as "node unreachable"; the truth may be
    // the tunnel is off or the config never took effect. Refresh
    // first: _running is stale if the VPN was turned off outside
    // the app, and the throw must say "turn the VPN on", not paint
    // every node red.
    await _refreshStatusForProbe();
    if (!_running || _configLevel == 0) {
      return _offlineDelay(proxy, url: url, timeout: timeout);
    }
    final testUrl = (url == null || url.isEmpty)
        ? 'https://www.gstatic.com/generate_204'
        : url;
    await _acquireDelaySlot();
    try {
      // No blind retry: a failed probe retried instantly doubles
      // extension load and usually fails the same way; the error
      // surfaces to the caller instead.
      final Map<String, Object?> map;
      try {
        map = await _cmd('delay', {
          'name': proxy,
          'url': testUrl,
          'timeout': timeout ?? 8000,
        }, const Duration(seconds: 35));
      } on CoreMethodException catch (e) {
        // Turned off mid-sweep: the app process refuses the command
        // before it reaches the extension. Same prompt as the gate,
        // not a per-node failure.
        if (e.message.contains('隧道未连接') ||
            e.message.contains('隧道未配置')) {
          _running = false;
          throw const CoreMethodException(
            code: 'tunnel_off',
            message: 'VPN 未开启，请先开启 VPN 再测速',
          );
        }
        rethrow;
      }
      final error = map['error'];
      if (error is String && error.contains('扩展已停止')) {
        _running = false;
        throw const CoreMethodException(
          code: 'tunnel_off',
          message: 'VPN 未开启，请先开启 VPN 再测速',
        );
      }
      if (error is String && error.isNotEmpty) {
        // Record why, per node: the -2 reading alone used to be
        // indistinguishable from a dead node. Not thrown when a
        // value came back — a core_unavailable throw cancels the
        // whole upstream sweep, and one bad node must not do that.
        _delayErrors[proxy] = error;
        _logDiag('warning', '测速失败（$proxy）：$error', throttleKey: 'delay:$proxy');
      } else {
        _delayErrors.remove(proxy);
      }
      if (map['value'] is! num) {
        throw CoreMethodException(
          code: 'delay_failed',
          message: error is String && error.isNotEmpty
              ? '测速失败（$proxy）：$error'
              : '测速失败（$proxy）：扩展未返回延迟值',
        );
      }
      final result = DelayResult(
        name: proxy,
        url: '${map['url'] ?? url ?? ''}',
        value: _int(map['value']),
      );
      _seedDelay(result);
      return result;
    } finally {
      _releaseDelaySlot();
    }
  }


  /// Offline delay: direct TCP connect to node server:port from
  /// applied YAML (groups -> first member). No VPN needed.
  Future<DelayResult> _offlineDelay(String proxy,
      {String? url, int? timeout}) async {
    final target = _nodeEndpoint(proxy);
    final testUrl = (url == null || url.isEmpty)
        ? 'https://www.gstatic.com/generate_204' : url;
    if (target == null) {
      final r = DelayResult(name: proxy, url: testUrl, value: -2);
      _delayErrors[proxy] = '离线测速：配置中找不到节点 $proxy 的服务器地址';
      _seedDelay(r); return r;
    }
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(target.$1, target.$2,
          timeout: Duration(milliseconds: timeout ?? 8000));
      sw.stop(); socket.destroy();
      final r = DelayResult(name: proxy, url: testUrl,
          value: sw.elapsedMilliseconds);
      _delayErrors.remove(proxy); _seedDelay(r); return r;
    } on TimeoutException {
      final r = DelayResult(name: proxy, url: testUrl, value: -1);
      _seedDelay(r); return r;
    } catch (e) {
      final r = DelayResult(name: proxy, url: testUrl, value: -2);
      _delayErrors[proxy] = '离线测速失败：$e';
      _seedDelay(r); return r;
    }
  }

  (String, int)? _nodeEndpoint(String name, [int depth = 0]) {
    if (depth > 8 || _yaml.isEmpty) return null;
    try {
      final doc = yaml_codec.loadPlainYaml(_yaml);
      if (doc is! Map) return null;
      for (final p in (doc['proxies'] as List? ?? const [])) {
        if (p is Map && '${p['name']}' == name) {
          final server = '${p['server'] ?? ''}';
          final port = p['port'] is num ? (p['port'] as num).toInt()
              : int.tryParse('${p['port']}');
          if (server.isNotEmpty && port != null) return (server, port);
        }
      }
      for (final g in (doc['proxy-groups'] as List? ?? const [])) {
        if (g is Map && '${g['name']}' == name) {
          for (final m in (g['proxies'] as List? ?? const [])) {
            final ep = _nodeEndpoint('$m', depth + 1);
            if (ep != null) return ep;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Map<int, String>> validateProxies(List<JsonMap> proxies) async {
    final issues = <int, String>{};
    final seen = <String>{};
    for (var i = 0; i < proxies.length; i++) {
      final issue = _proxyIssue(proxies[i]);
      if (issue != null) {
        issues[i] = issue;
        continue;
      }
      final name = '${proxies[i]['name']}';
      if (!seen.add(name)) issues[i] = '节点名称「$name」重复';
    }
    return issues;
  }

  @override
  Future<Map<int, String>> validateFilters(List<String> filters) async {
    final issues = <int, String>{};
    for (var i = 0; i < filters.length; i++) {
      final issue = _filterIssue(filters[i]);
      if (issue != null) issues[i] = issue;
    }
    return issues;
  }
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
        final proxies = [
          for (final proxy in doc['proxies'] as List)
            if (proxy is Map) _deepCopy(proxy) as JsonMap,
        ];
        if (proxies.isNotEmpty) return proxies;
      }
    } catch (_) {}
    var proxies = [
      for (final line in text.split('\n')) ..._decodeLinkLine(line),
    ];
    if (proxies.isEmpty) {
      // Whole-subscription base64, possibly line-wrapped: per-line
      // decoding cannot see it, decode the joined blob once.
      final decoded = _tryBase64Text(text);
      if (decoded != null && decoded.contains('://')) {
        proxies = [
          for (final line in decoded.split(RegExp(r'[\r\n]+')))
            ..._decodeLinkLine(line),
        ];
      }
    }
    if (proxies.isEmpty) {
      // Garbage in, error out: an empty success would import a
      // profile with no nodes and call it converted.
      throw const CoreMethodException(
        code: 'rejected',
        message: '订阅内容无法识别（不是 YAML、分享链接或 base64 订阅）',
      );
    }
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
  JsonMap? _providerDef(String name) {
    for (final def in _providerDefs) {
      if ('${def['name']}' == name) return def;
    }
    return null;
  }

  Future<ProviderInfo> _providerInfo(JsonMap def) async {
    final name = '${def['name']}';
    final path = '${def['path'] ?? ''}';
    int? updatedAt = _providerUpdatedAt[name];
    if (updatedAt == null && path.isNotEmpty) {
      try {
        final stat = await File(path).stat();
        if (stat.type != FileSystemEntityType.notFound) {
          updatedAt = stat.modified.millisecondsSinceEpoch;
        }
      } catch (_) {}
    }
    return ProviderInfo(
      name: name,
      type: def['kind'] == 'rule'
          ? ProviderKindDto.rule
          : ProviderKindDto.proxy,
      vehicleType: '${def['vehicleType'] ?? 'File'}',
      count: await _providerCount(def),
      path: path,
      updatedAt: updatedAt,
    );
  }

  @override
  Future<List<ProviderInfo>> providers() async {
    await _restoreCache();
    return [for (final def in _providerDefs) await _providerInfo(def)];
  }

  @override
  Future<ProviderInfo?> provider(String name) async {
    await _restoreCache();
    final def = _providerDef(name);
    return def == null ? null : _providerInfo(def);
  }

  /// Re-applies the cached recipe so a provider change reaches the
  /// tunnel (restart with the recomposed config) instead of only
  /// landing in a cache file the extension never reads.
  Future<void> _reapplyCached() async {
    final recipe = _recipeCache;
    if (recipe == null) {
      if (_running) {
        // No recipe in memory (restored cache): restarting the
        // tunnel at least makes HTTP providers refetch.
        await _stopEngine();
        await _startEngine();
      }
      return;
    }
    await _applyConfig(
      profile: ComposeProfile(recipe),
      selection: _selection,
      options: _optionsCache ?? const CoreOptionsArg(testUrl: ''),
    );
  }

  @override
  Future<void> updateProvider(String name) => _serialized(() async {
    await _restoreCache();
    final def = _providerDef(name);
    if (def == null) {
      throw CoreMethodException(
        code: 'rejected',
        message: 'provider「$name」不存在，未更新',
      );
    }
    final definition = def['definition'];
    final vehicle = '${def['vehicleType']}';
    if (vehicle == 'HTTP') {
      final url = '${def['url'] ?? ''}';
      if (url.isEmpty) {
        throw CoreMethodException(
          code: 'rejected',
          message: 'provider「$name」没有下载地址，未更新',
        );
      }
      final headers = <String, String>{};
      if (definition is Map && definition['header'] is Map) {
        for (final entry in (definition['header'] as Map).entries) {
          final value = entry.value;
          headers['${entry.key}'] = value is List
              ? value.join(', ')
              : '$value';
        }
      }
      final bytes = await _downloadBytes(url, headers: headers);
      final text = _decodeProviderBytes(name, bytes);
      _validateProviderContent(def, text);
      final path = '${def['path'] ?? ''}';
      if (path.isNotEmpty) {
        final file = File(path);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes, flush: true);
      }
    } else if (vehicle == 'File') {
      final path = '${def['path'] ?? ''}';
      final file = File(path);
      if (path.isEmpty || !await file.exists()) {
        throw CoreMethodException(
          code: 'rejected',
          message: 'provider「$name」的文件不存在，未更新',
        );
      }
      _validateProviderContent(def, await file.readAsString());
    } else {
      _validateProviderContent(def, _inlineProviderText(def));
    }
    _providerOverrides.remove(name);
    _providerUpdatedAt[name] = DateTime.now().millisecondsSinceEpoch;
    await _reapplyCached();
    await _persistCache();
  });

  @override
  Future<void> sideLoadProvider(String name, String data) =>
      _serialized(() async {
        await _restoreCache();
        final def = _providerDef(name);
        if (def == null) {
          throw CoreMethodException(
            code: 'rejected',
            message: 'provider「$name」不存在，未导入',
          );
        }
        _validateProviderContent(def, data);
        final previous = _providerOverrides[name];
        _providerOverrides[name] = data;
        _providerUpdatedAt[name] = DateTime.now().millisecondsSinceEpoch;
        try {
          final path = '${def['path'] ?? ''}';
          if (path.isNotEmpty) {
            final file = File(path);
            await file.parent.create(recursive: true);
            await file.writeAsString(data, flush: true);
          }
          if (_recipeCache == null && _running) {
            throw const CoreMethodException(
              code: 'unsupported',
              message: '内容已保存，重新应用配置后生效（当前无法热更新隧道）',
            );
          }
          await _reapplyCached();
        } catch (_) {
          if (previous == null) {
            _providerOverrides.remove(name);
          } else {
            _providerOverrides[name] = previous;
          }
          rethrow;
        }
        await _persistCache();
      });

  @override
  Future<TextOutput> dumpRuleSet(
    String profilePath, {
    String? outputFile,
  }) async {
    final file = File(profilePath);
    if (!await file.exists()) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '规则集文件不存在',
      );
    }
    final bytes = await file.readAsBytes();
    if (_isMrsBytes(bytes)) {
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 暂不支持查看 MRS 规则集',
      );
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '规则集不是文本内容，无法查看',
      );
    }
    final payload = _rulePayloadLines(text);
    final out = payload == null ? text : payload.join('\n');
    if (outputFile != null) {
      final target = File(outputFile);
      await target.parent.create(recursive: true);
      await target.writeAsString(out, flush: true);
      return TextOutput(file: outputFile, size: utf8.encode(out).length);
    }
    return TextOutput(text: out, size: utf8.encode(out).length);
  }

  @override
  Future<Object?> ruleList() async {
    await _restoreCache();
    final rules = _configCache?['rules'];
    return {
      'rules': [
        if (rules is List)
          for (final rule in rules)
            if (rule is String) _ruleTableEntry(rule),
      ],
    };
  }

  @override
  Future<RuleSetInfoDto> inspectRuleSet(String name, {String? url}) async {
    if (_home.isEmpty) {
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: '核心目录未初始化，无法读取规则集',
      );
    }
    if (name.contains('/') || name.contains('..')) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '规则集名称不合法',
      );
    }
    final path = '$_home/providers/rules/$name';
    final List<int> bytes;
    if (url != null && url.isNotEmpty) {
      bytes = await _downloadBytes(url);
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } else {
      final file = File(path);
      if (!await file.exists()) {
        throw const CoreMethodException(
          code: 'rejected',
          message: '规则集文件不存在，未导入',
        );
      }
      bytes = await file.readAsBytes();
    }
    if (_isMrsBytes(bytes)) {
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 暂不支持 MRS 规则集，未导入',
      );
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '规则集不是文本内容，未导入',
      );
    }
    final payload = _rulePayloadLines(text);
    final lines = payload ??
        [
          for (final line in text.split('\n'))
            if (line.trim().isNotEmpty && !line.trim().startsWith('#'))
              line.trim(),
        ];
    if (lines.isEmpty) {
      throw const CoreMethodException(
        code: 'rejected',
        message: '规则集内容为空，未导入',
      );
    }
    return RuleSetInfoDto(
      behavior: _detectRuleBehavior(lines),
      format: payload == null ? 'text' : 'yaml',
    );
  }

  @override
  Future<void> updateGeo(String kind) async {
    final key = kind.toLowerCase();
    const defaults = {
      'mmdb':
          'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb',
      'asn':
          'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/GeoLite2-ASN.mmdb',
      'geosite':
          'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat',
    };
    if (!defaults.containsKey(key)) {
      throw CoreMethodException(
        code: 'rejected',
        message: '未知的 Geo 资源「$kind」',
      );
    }
    final geoxUrl = _settingsCache['geoxUrl'];
    final url = geoxUrl is Map && geoxUrl[key] is String
        ? geoxUrl[key] as String
        : defaults[key]!;
    _emitEvent(
      ResourceUpdateEvent(
        kind: ResourceKind.geo,
        name: kind,
        phase: ResourcePhase.updating,
      ),
    );
    try {
      // Geo files live in the tunnel extension's sandbox; only the
      // extension can replace them. If it cannot, say so instead of
      // downloading into the app container and claiming success.
      await _cmd('updateGeo', {'kind': key, 'url': url}, const Duration(seconds: 200));
    } catch (error) {
      _emitEvent(
        ResourceUpdateEvent(
          kind: ResourceKind.geo,
          name: kind,
          phase: ResourcePhase.failed,
          error: '$error',
        ),
      );
      throw CoreMethodException(
        code: 'unsupported',
        message: 'iOS 隧道暂不支持手动更新 Geo 资源（$kind），未更新',
      );
    }
    _emitEvent(
      ResourceUpdateEvent(
        kind: ResourceKind.geo,
        name: kind,
        phase: ResourcePhase.updated,
      ),
    );
  }

  Future<(int, int)?> _interfaceTraffic() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'interfaceTraffic',
      );
      if (raw == null) return null;
      final up = _int(raw['totalUp']);
      final down = _int(raw['totalDown']);
      if (up == 0 && down == 0) return null;
      return (up, down);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<TrafficSample> watchTraffic({
    int? intervalMs,
    bool onlyProxy = false,
    bool changesOnly = false,
  }) async* {
    TrafficSample? last;
    int? prevProxyUp;
    int? prevProxyDown;
    var prevAt = DateTime.now();
    while (true) {
      final map = onlyProxy
          ? await _cmdOrNull('traffic', {'onlyProxy': true})
          : await _cmdOrNull('traffic');
      // No sample (extension silent, or hasSample:false while the
      // traffic.watch subscription has produced nothing): never
      // fabricate a zero reading. Keep polling and retain the last
      // real sample; before the first one, emit nothing rather
      // than a fake all-zero feed. Throwing here would kill the
      // upstream subscription on a transient gap.
      if (map == null || map['hasSample'] == false) {
        // Extension traffic.watch may never sample; fall back to
        // utun interface byte counters from the app process.
        final iface = await _interfaceTraffic();
        if (iface != null) {
          final now = DateTime.now();
          final seconds = now.difference(prevAt).inMilliseconds / 1000;
          int rate(int total, int? prev) => prev == null || seconds <= 0 || total < prev
              ? 0
              : ((total - prev) / seconds).round();
          final sample = TrafficSample(
            up: rate(iface.$1, prevProxyUp),
            down: rate(iface.$2, prevProxyDown),
            totalUp: iface.$1,
            totalDown: iface.$2,
          );
          prevProxyUp = iface.$1;
          prevProxyDown = iface.$2;
          prevAt = now;
          if (!changesOnly || last == null || sample.up != last.up || sample.down != last.down || sample.totalUp != last.totalUp || sample.totalDown != last.totalDown) {
            last = sample;
            yield sample;
          }
        }
        await Future<void>.delayed(
          Duration(
            milliseconds: (intervalMs ?? 1000).clamp(200, 60000).toInt(),
          ),
        );
        continue;
      }
      final TrafficSample sample;
      if (!onlyProxy || map['onlyProxy'] == true) {
        sample = TrafficSample(
          up: _int(map['up']),
          down: _int(map['down']),
          totalUp: _int(map['totalUp']),
          totalDown: _int(map['totalDown']),
        );
      } else if (map.containsKey('proxyUp') || map.containsKey('proxyDown')) {
        // Split totals in the reply: proxy-only totals, rate from
        // the delta between polls.
        final totalUp = _int(map['proxyUp']);
        final totalDown = _int(map['proxyDown']);
        final now = DateTime.now();
        final seconds = now.difference(prevAt).inMilliseconds / 1000;
        int rate(int total, int? prev) =>
            prev == null || seconds <= 0 || total < prev
            ? 0
            : ((total - prev) / seconds).round();
        sample = TrafficSample(
          up: rate(totalUp, prevProxyUp),
          down: rate(totalDown, prevProxyDown),
          totalUp: totalUp,
          totalDown: totalDown,
        );
        prevProxyUp = totalUp;
        prevProxyDown = totalDown;
        prevAt = now;
      } else if (_mode == 'direct') {
        sample = const TrafficSample(up: 0, down: 0, totalUp: 0, totalDown: 0);
      } else if (_mode == 'global') {
        sample = TrafficSample(
          up: _int(map['up']),
          down: _int(map['down']),
          totalUp: _int(map['totalUp']),
          totalDown: _int(map['totalDown']),
        );
      } else {
        // The extension neither honored onlyProxy nor reported a
        // direct/proxy split. Showing unfiltered totals under an
        // "only proxy" label would be a lie; fail the feed instead.
        throw const CoreMethodException(
          code: 'unsupported',
          message: 'iOS 隧道未提供代理流量分流，无法仅统计代理流量',
        );
      }
      if (!changesOnly ||
          last == null ||
          sample.up != last.up ||
          sample.down != last.down ||
          sample.totalUp != last.totalUp ||
          sample.totalDown != last.totalDown) {
        last = sample;
        yield sample;
      }
      await Future<void>.delayed(
        Duration(
          milliseconds: (intervalMs ?? 1000).clamp(200, 60000).toInt(),
        ),
      );
    }
  }

  static const _appliedCacheKey = 'ios.appliedConfig.v1';

  /// The composed config survives an app restart so the proxy page,
  /// provider list and a tunnel start work before the next apply.
  Future<void> _persistCache() async {
    try {
      final encoded = json.encode({
        'yaml': _yaml,
        'name': _name,
        'mode': _mode,
        'selection': _selection,
        'config': _configCache,
        'providers': _providerDefs,
        'overrides': _providerOverrides,
        'providerUpdatedAt': _providerUpdatedAt,
        'settings': _settingsCache,
        'patchedSettingKeys': _patchedSettingKeys.toList(),
      });
      if (encoded.length > 3 * 1024 * 1024) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_appliedCacheKey, encoded);
    } catch (_) {}
  }

  Future<void> _restoreCache() async {
    if (_cacheRestored) return;
    _cacheRestored = true;
    if (_configCache != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_appliedCacheKey);
      if (raw == null) return;
      final map = json.decode(raw);
      if (map is! Map) return;
      _yaml = '${map['yaml'] ?? ''}';
      _name = '${map['name'] ?? 'FlClash'}';
      _mode = '${map['mode'] ?? 'rule'}';
      if (map['selection'] is Map) {
        _selection = {
          for (final entry in (map['selection'] as Map).entries)
            '${entry.key}': '${entry.value}',
        };
      }
      if (map['config'] is Map) {
        _configCache = _deepCopy(map['config']) as Map<String, Object?>;
      }
      if (map['providers'] is List) {
        _providerDefs = [
          for (final item in map['providers'] as List)
            if (item is Map) _deepCopy(item) as JsonMap,
        ];
        // Container paths can move between installs; HTTP cache
        // paths are ours to recompute from the current home.
        if (_home.isNotEmpty) {
          for (final def in _providerDefs) {
            if (def['vehicleType'] == 'HTTP') {
              def['path'] =
                  _providerCachePath('${def['name']}', '${def['kind']}');
            }
          }
        }
      }
      if (map['overrides'] is Map) {
        for (final entry in (map['overrides'] as Map).entries) {
          _providerOverrides['${entry.key}'] = '${entry.value}';
        }
      }
      if (map['providerUpdatedAt'] is Map) {
        for (final entry in (map['providerUpdatedAt'] as Map).entries) {
          if (entry.value is num) {
            _providerUpdatedAt['${entry.key}'] =
                (entry.value as num).toInt();
          }
        }
      }
      if (map['settings'] is Map) {
        _settingsCache = {
          ..._settingsCache,
          ...(_deepCopy(map['settings']) as Map<String, Object?>),
        };
      }
      if (map['patchedSettingKeys'] is List) {
        _patchedSettingKeys.addAll(
          (map['patchedSettingKeys'] as List).map((e) => '$e'),
        );
      }
      if (_configCache != null) _deriveSettings(_configCache!);
    } catch (_) {}
  }

  String _inlineProviderText(JsonMap def) {
    final definition = def['definition'];
    if (definition is Map && definition['payload'] is List) {
      return yaml_codec.yaml.encode({'payload': definition['payload']});
    }
    if (definition is Map && definition['proxies'] is List) {
      return yaml_codec.yaml.encode({'proxies': definition['proxies']});
    }
    return '';
  }

  Future<String?> _providerContentText(JsonMap def) async {
    final override = _providerOverrides['${def['name']}'];
    if (override != null) return override;
    if ('${def['vehicleType']}' == 'Inline') return _inlineProviderText(def);
    final path = '${def['path'] ?? ''}';
    if (path.isEmpty) return null;
    try {
      final file = File(path);
      if (await file.exists()) return await file.readAsString();
    } catch (_) {}
    return null;
  }

  Future<List<JsonMap>> _cachedProviderProxies(JsonMap def) async {
    final text = await _providerContentText(def);
    if (text == null || text.isEmpty) return const [];
    try {
      final definition = def['definition'];
      return _providerProxiesFromText(
        '${def['name']}',
        definition is Map ? definition : const {},
        text,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> _cachedProviderProxyNames(JsonMap def) async => [
    for (final proxy in await _cachedProviderProxies(def))
      '${proxy['name']}',
  ];

  Future<int> _providerCount(JsonMap def) async {
    final text = await _providerContentText(def);
    if (text == null || text.isEmpty) return 0;
    try {
      if (def['kind'] == 'rule') {
        final payload = _rulePayloadLines(text);
        if (payload != null) return payload.length;
        return text
            .split('\n')
            .where(
              (line) =>
                  line.trim().isNotEmpty && !line.trim().startsWith('#'),
            )
            .length;
      }
      return (await _cachedProviderProxies(def)).length;
    } catch (_) {
      return 0;
    }
  }

  void _validateProviderContent(JsonMap def, String text) {
    final name = '${def['name']}';
    if (text.trim().isEmpty) {
      throw CoreMethodException(
        code: 'rejected',
        message: 'provider「$name」内容为空，未更新',
      );
    }
    if (def['kind'] == 'rule') {
      final format = '${def['format'] ?? ''}';
      if (format == 'mrs') {
        throw CoreMethodException(
          code: 'unsupported',
          message: 'iOS 暂不支持 MRS 规则集「$name」，未更新',
        );
      }
      final payload = _rulePayloadLines(text);
      if (format == 'yaml' && payload == null) {
        throw CoreMethodException(
          code: 'rejected',
          message: '规则集「$name」没有 payload 列表，未更新',
        );
      }
      final lines = payload ??
          [
            for (final line in text.split('\n'))
              if (line.trim().isNotEmpty && !line.trim().startsWith('#'))
                line.trim(),
          ];
      if (lines.isEmpty) {
        throw CoreMethodException(
          code: 'rejected',
          message: '规则集「$name」内容为空，未更新',
        );
      }
      return;
    }
    final definition = def['definition'];
    final proxies = _providerProxiesFromText(
      name,
      definition is Map ? definition : const {},
      text,
    );
    if (proxies.isEmpty) {
      throw CoreMethodException(
        code: 'rejected',
        message: 'provider「$name」没有可用节点，未更新',
      );
    }
    for (final proxy in proxies) {
      final issue = _proxyIssue(proxy);
      if (issue != null) {
        throw CoreMethodException(
          code: 'rejected',
          message: 'provider「$name」节点「${proxy['name']}」不合法：$issue，未更新',
        );
      }
    }
  }

  String _decodeProviderBytes(String name, List<int> bytes) {
    if (_isMrsBytes(bytes)) {
      throw CoreMethodException(
        code: 'unsupported',
        message: 'iOS 暂不支持 MRS 规则集「$name」，未更新',
      );
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      throw CoreMethodException(
        code: 'rejected',
        message: 'provider「$name」不是文本内容，未更新',
      );
    }
  }

  Future<List<int>> _downloadBytes(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw CoreMethodException(
        code: 'rejected',
        message: '下载地址不合法：$url',
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'FlClash');
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      if (response.statusCode != 200) {
        throw CoreMethodException(
          code: 'core_unavailable',
          message: '下载失败（HTTP ${response.statusCode}）：$url',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 64 * 1024 * 1024) {
          throw const CoreMethodException(
            code: 'rejected',
            message: '下载内容过大，未更新',
          );
        }
      }
      return bytes;
    } on CoreMethodException {
      rethrow;
    } catch (error) {
      throw CoreMethodException(
        code: 'core_unavailable',
        message: '下载失败：$error',
      );
    } finally {
      client.close(force: true);
    }
  }

  static const _usagePrefsKey = 'ios.usageAccounting.v1';

  Future<void> _loadUsage() async {
    if (_usageLoaded) return;
    _usageLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_usagePrefsKey);
      if (raw == null) return;
      final map = json.decode(raw);
      if (map is! Map) return;
      _usageBaseUp = _int(map['baseUp']);
      _usageBaseDown = _int(map['baseDown']);
      _usageBaseDirectUp = _int(map['baseDirectUp']);
      _usageBaseDirectDown = _int(map['baseDirectDown']);
      _usageBaseProxyUp = _int(map['baseProxyUp']);
      _usageBaseProxyDown = _int(map['baseProxyDown']);
      _usageSplitKnown = map['splitKnown'] == true;
      _usageStopped = map['stopped'] == true;
      _usageLastId = _int(map['lastId']);
      final queue = map['queue'];
      if (queue is List) {
        for (final item in queue) {
          if (item is! Map || item['batch'] is! Map) continue;
          final batch = UsageBatch.fromJson(
            (item['batch'] as Map).cast<String, Object?>(),
          );
          if (batch.id == 0 || batch.entries.isEmpty) continue;
          _usageQueue.add((
            batch: batch,
            totalUp: _int(item['totalUp']),
            totalDown: _int(item['totalDown']),
            directUp: item['directUp'] is num ? _int(item['directUp']) : -1,
            directDown:
                item['directDown'] is num ? _int(item['directDown']) : -1,
            proxyUp: item['proxyUp'] is num ? _int(item['proxyUp']) : -1,
            proxyDown: item['proxyDown'] is num ? _int(item['proxyDown']) : -1,
          ));
          if (batch.id > _usageLastId) _usageLastId = batch.id;
        }
      }
    } catch (_) {
      // Corrupt accounting state must not block the tunnel; bases stay
      // at zero and the counter-reset guard below bounds the error to
      // the current run's totals.
    }
  }

  Future<void> _saveUsage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _usagePrefsKey,
        json.encode({
          'baseUp': _usageBaseUp,
          'baseDown': _usageBaseDown,
          'baseDirectUp': _usageBaseDirectUp,
          'baseDirectDown': _usageBaseDirectDown,
          'baseProxyUp': _usageBaseProxyUp,
          'baseProxyDown': _usageBaseProxyDown,
          'splitKnown': _usageSplitKnown,
          'stopped': _usageStopped,
          'lastId': _usageLastId,
          'queue': [
            for (final item in _usageQueue)
              {
                'totalUp': item.totalUp,
                'totalDown': item.totalDown,
                'directUp': item.directUp,
                'directDown': item.directDown,
                'proxyUp': item.proxyUp,
                'proxyDown': item.proxyDown,
                'batch': {
                  'id': item.batch.id,
                  'entries': [
                    for (final e in item.batch.entries)
                      {
                        'slot': e.slot,
                        'app': e.app,
                        'domain': e.domain,
                        'host': e.host,
                        'node': e.node,
                        'direct': e.direct,
                        'up': e.up,
                        'down': e.down,
                      },
                  ],
                },
              },
          ],
        }),
      );
    } catch (_) {}
  }

  int _nextUsageId(int nowMs) {
    // Batch ids must never repeat: the usage database treats a batch
    // whose id equals its stored mark as already ingested and drops
    // it, so two takes in the same millisecond (or after a clock step
    // back) would silently lose the second delta.
    final id = nowMs > _usageLastId ? nowMs : _usageLastId + 1;
    _usageLastId = id;
    return id;
  }

  String get _usageNodeName {
    final global = _selection['GLOBAL'];
    if (global != null && global.isNotEmpty) return global;
    for (final value in _selection.values) {
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// Snapshots the delta since the acked bases into the queue.
  /// Returns false when the extension did not answer (bases untouched,
  /// so a later take still sees the whole delta).
  Future<bool> _snapshotUsage() async {
    final map = await _cmdOrNull('traffic');
    // hasSample:false totals are placeholder zeros, not a counter
    // reset: snapshotting them would zero the bases and recount.
    if (map == null || map['hasSample'] == false) return false;
    // Extension-forwarded per-dimension entries (core usage.take
    // shape) are authoritative when present.
    final rawEntries = map['entries'];
    if (rawEntries is List && rawEntries.isNotEmpty) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final entries = <UsageEntry>[];
      for (final raw in rawEntries) {
        if (raw is! Map) continue;
        final direct = raw['direct'] == true;
        final up = _int(raw['up']);
        final down = _int(raw['down']);
        if (up <= 0 && down <= 0) continue;
        entries.add(
          UsageEntry(
            slot: _int(raw['slot']) > 0 ? _int(raw['slot']) : nowMs,
            app: '${raw['app'] ?? ''}',
            domain: '${raw['domain'] ?? ''}',
            host: '${raw['host'] ?? ''}',
            node: direct ? 'DIRECT' : '${raw['node'] ?? ''}',
            direct: direct,
            up: up < 0 ? 0 : up,
            down: down < 0 ? 0 : down,
          ),
        );
      }
      if (entries.isNotEmpty) {
        _usageQueue.add((
          batch: UsageBatch(id: _nextUsageId(nowMs), entries: entries),
          totalUp: _int(map['totalUp']),
          totalDown: _int(map['totalDown']),
          directUp: -1,
          directDown: -1,
          proxyUp: -1,
          proxyDown: -1,
        ));
        await _saveUsage();
        return true;
      }
    }

    final totalUp = _int(map['totalUp']);
    final totalDown = _int(map['totalDown']);
    // A queued-but-unacked batch already covers totals up to its
    // snapshot; the next delta starts there, not at the acked base.
    var baseUp = _usageBaseUp;
    var baseDown = _usageBaseDown;
    if (_usageQueue.isNotEmpty) {
      baseUp = _usageQueue.last.totalUp;
      baseDown = _usageQueue.last.totalDown;
    }
    // Totals below the base mean a new tunnel run: count from zero.
    // Both directions reset together, since a run restart zeroes
    // both; resetting only the lagging one would mix runs.
    if (totalUp < baseUp || totalDown < baseDown) {
      baseUp = 0;
      baseDown = 0;
      _usageBaseUp = 0;
      _usageBaseDown = 0;
      _usageBaseDirectUp = 0;
      _usageBaseDirectDown = 0;
      _usageBaseProxyUp = 0;
      _usageBaseProxyDown = 0;
      _usageSplitKnown = false;
    }
    final up = totalUp - baseUp;
    final down = totalDown - baseDown;
    if (up <= 0 && down <= 0) return true;

    // Direct/node split, best source first: split totals in the
    // traffic reply, then an onlyProxy probe (the core traffic.watch
    // argument; direct is the remainder), then the mode (direct and
    // global modes are unambiguous). Rule mode with no split source
    // cannot be attributed from totals alone and stays proxy/unknown
    // rather than inventing a ratio.
    int? directUp;
    int? directDown;
    int? proxyUp;
    int? proxyDown;
    var snapDirectUp = -1;
    var snapDirectDown = -1;
    var snapProxyUp = -1;
    var snapProxyDown = -1;
    final prev = _usageQueue.isEmpty ? null : _usageQueue.last;
    // At a run's start (bases zeroed) split totals are also from zero.
    final splitFromZero = baseUp == 0 && baseDown == 0;
    final prevDirectUp =
        prev?.directUp ??
        (_usageSplitKnown ? _usageBaseDirectUp : (splitFromZero ? 0 : -1));
    final prevDirectDown =
        prev?.directDown ??
        (_usageSplitKnown ? _usageBaseDirectDown : (splitFromZero ? 0 : -1));
    final prevProxyUp =
        prev?.proxyUp ??
        (_usageSplitKnown ? _usageBaseProxyUp : (splitFromZero ? 0 : -1));
    final prevProxyDown =
        prev?.proxyDown ??
        (_usageSplitKnown ? _usageBaseProxyDown : (splitFromZero ? 0 : -1));
    if (map.containsKey('directUp') || map.containsKey('proxyUp')) {
      final dUp = _int(map['directUp']);
      final dDown = _int(map['directDown']);
      final pUp = map.containsKey('proxyUp')
          ? _int(map['proxyUp'])
          : totalUp - dUp;
      final pDown = map.containsKey('proxyDown')
          ? _int(map['proxyDown'])
          : totalDown - dDown;
      if (prevDirectUp >= 0 &&
          prevDirectDown >= 0 &&
          prevProxyUp >= 0 &&
          prevProxyDown >= 0 &&
          dUp >= prevDirectUp &&
          dDown >= prevDirectDown &&
          pUp >= prevProxyUp &&
          pDown >= prevProxyDown) {
        directUp = dUp - prevDirectUp;
        directDown = dDown - prevDirectDown;
        proxyUp = pUp - prevProxyUp;
        proxyDown = pDown - prevProxyDown;
      }
      snapDirectUp = dUp;
      snapDirectDown = dDown;
      snapProxyUp = pUp;
      snapProxyDown = pDown;
    }
    if (directUp == null && _mode == 'rule') {
      final probe = await _cmdOrNull('traffic', {'onlyProxy': true});
      if (probe != null) {
        final pUp = _int(probe['totalUp']);
        final pDown = _int(probe['totalDown']);
        // A probe that echoes the unfiltered totals (argument ignored
        // by the extension) is indistinguishable from all-proxy
        // traffic; either way direct=0 is the only safe reading, and
        // it matches the mode fallback below. A probe above the
        // totals is bogus and ignored.
        if (pUp <= totalUp && pDown <= totalDown && prevProxyUp >= 0) {
          proxyUp = pUp - prevProxyUp;
          proxyDown = pDown - prevProxyDown;
          if (proxyUp < 0 || proxyDown < 0) {
            proxyUp = null;
            proxyDown = null;
          } else {
            directUp = up - proxyUp;
            directDown = down - proxyDown;
          }
        }
        if (pUp <= totalUp && pDown <= totalDown) {
          snapProxyUp = pUp;
          snapProxyDown = pDown;
          snapDirectUp = totalUp - pUp;
          snapDirectDown = totalDown - pDown;
        }
      }
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final entries = <UsageEntry>[];
    void addEntry(bool direct, String node, int eUp, int eDown) {
      if (eUp <= 0 && eDown <= 0) return;
      entries.add(
        UsageEntry(
          slot: nowMs,
          app: '',
          domain: '',
          host: '',
          node: node,
          direct: direct,
          up: eUp < 0 ? 0 : eUp,
          down: eDown < 0 ? 0 : eDown,
        ),
      );
    }

    if (directUp != null && proxyUp != null) {
      // Reconcile split rounding/reset drift onto the proxy entry so
      // the batch total always equals the totals delta exactly.
      var pUp = proxyUp;
      var pDown = proxyDown!;
      var dUp = directUp;
      var dDown = directDown!;
      pUp += up - (dUp + pUp);
      pDown += down - (dDown + pDown);
      if (pUp < 0) {
        dUp += pUp;
        pUp = 0;
      }
      if (pDown < 0) {
        dDown += pDown;
        pDown = 0;
      }
      addEntry(true, 'DIRECT', dUp, dDown);
      addEntry(false, _usageNodeName, pUp, pDown);
    } else if (_mode == 'direct') {
      addEntry(true, 'DIRECT', up, down);
    } else {
      addEntry(false, _mode == 'global' ? _usageNodeName : '', up, down);
    }
    if (entries.isEmpty) return true;
    _usageQueue.add((
      batch: UsageBatch(id: _nextUsageId(nowMs), entries: entries),
      totalUp: totalUp,
      totalDown: totalDown,
      directUp: snapDirectUp,
      directDown: snapDirectDown,
      proxyUp: snapProxyUp,
      proxyDown: snapProxyDown,
    ));
    await _saveUsage();
    return true;
  }

  @override
  Future<void> resetTraffic() => _usageSerialized(() async {
    await _loadUsage();
    // Display-total reset (also fired after every stop upstream): it
    // must not drop an unacked batch or the un-snapshotted delta.
    // Snapshot first, then rebase; queued batches stay for ack.
    if (!_usageStopped) await _snapshotUsage();
    final map = await _cmdOrNull('traffic');
    if (map != null && map['hasSample'] != false && _usageQueue.isEmpty) {
      _usageBaseUp = _int(map['totalUp']);
      _usageBaseDown = _int(map['totalDown']);
      _usageSplitKnown = false;
    }
    await _saveUsage();
  });

  @override
  int? get readySession => _running ? 1 : null;

  @override
  Future<UsageBatch> takeUsage() => _usageSerialized(() async {
    await _loadUsage();
    if (_usageQueue.isNotEmpty) return _usageQueue.first.batch;
    if (_usageStopped) {
      // First take after stopUsage starts recording again (upstream
      // contract): rebase to now so the stopped period is not counted.
      final map = await _cmdOrNull('traffic');
      if (map != null && map['hasSample'] != false) {
        _usageBaseUp = _int(map['totalUp']);
        _usageBaseDown = _int(map['totalDown']);
        _usageBaseDirectUp = 0;
        _usageBaseDirectDown = 0;
        _usageBaseProxyUp = 0;
        _usageBaseProxyDown = 0;
        _usageSplitKnown = false;
      }
      _usageStopped = false;
      await _saveUsage();
      return const UsageBatch();
    }
    await _snapshotUsage();
    return _usageQueue.isEmpty
        ? const UsageBatch()
        : _usageQueue.first.batch;
  });

  @override
  Future<void> ackUsage(int id) => _usageSerialized(() async {
    await _loadUsage();
    // Only the head batch can be acked, and only by its exact id:
    // ack(0), a stale id, or a duplicate ack are no-ops, never a
    // base reset that would recount the delta.
    if (id == 0 || _usageQueue.isEmpty) return;
    final head = _usageQueue.first;
    if (head.batch.id != id) return;
    _usageQueue.removeAt(0);
    _usageBaseUp = head.totalUp;
    _usageBaseDown = head.totalDown;
    if (head.directUp >= 0 &&
        head.directDown >= 0 &&
        head.proxyUp >= 0 &&
        head.proxyDown >= 0) {
      _usageBaseDirectUp = head.directUp;
      _usageBaseDirectDown = head.directDown;
      _usageBaseProxyUp = head.proxyUp;
      _usageBaseProxyDown = head.proxyDown;
      _usageSplitKnown = true;
    } else {
      _usageSplitKnown = false;
    }
    await _saveUsage();
  });

  @override
  Future<void> stopUsage() => _usageSerialized(() async {
    await _loadUsage();
    _usageStopped = true;
    await _saveUsage();
  });

  // Extension replies are untyped JSON: every field is coerced, never
  // cast, so a missing/renamed/oddly-typed field degrades to the DTO
  // default instead of crashing the connections stream. Both the DTO
  // camelCase names and the clash-style metadata nesting are read.
  static int _connInt(Object? v) => switch (v) {
    num() => v.toInt(),
    String() => int.tryParse(v.trim()) ?? 0,
    _ => 0,
  };

  static int? _connIntOrNull(Object? v) => switch (v) {
    num() => v.toInt(),
    String() => int.tryParse(v.trim()),
    _ => null,
  };

  static String? _connStr(Object? v) {
    if (v == null) return null;
    final text = '$v'.trim();
    return text.isEmpty ? null : text;
  }

  static bool _connBool(Object? v) =>
      v == true || v == 1 || (v is String && v.toLowerCase() == 'true');

  static List<String> _connStrings(Object? v) => switch (v) {
    List() => [for (final e in v) if ('$e'.isNotEmpty) '$e'],
    String() when v.isNotEmpty => [v],
    _ => const [],
  };

  static int _connPort(Object? v) {
    final port = _connInt(v);
    return port < 0 ? 0 : (port > 65535 ? 65535 : port);
  }

  static int _connTimeMs(Object? v) {
    if (v is num) {
      final n = v.toInt();
      // Seconds vs milliseconds: connection starts are recent either
      // way, and 1e11 ms is year 5138 while 1e11 s is far future.
      return n > 0 && n < 100000000000 ? n * 1000 : n;
    }
    if (v is String) {
      final parsed = int.tryParse(v.trim());
      if (parsed != null) return _connTimeMs(parsed);
      return DateTime.tryParse(v)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }

  ConnectionInfo _connectionFrom(Map<dynamic, dynamic> c, int index) {
    final meta = c['metadata'] is Map
        ? c['metadata'] as Map<dynamic, dynamic>
        : const <dynamic, dynamic>{};
    Object? pick(List<String> keys) {
      for (final key in keys) {
        if (c[key] != null) return c[key];
        if (meta[key] != null) return meta[key];
      }
      return null;
    }

    final failureRaw = c['failure'];
    final timingRaw = c['timing'];
    final rawId = _connIntOrNull(c['id']);
    return ConnectionInfo(
      // Missing ids get a unique negative placeholder per snapshot so
      // list keying/diffing cannot merge distinct connections; a close
      // for such an id fails in the extension instead of closing the
      // wrong connection.
      id: rawId ?? -(index + 1),
      start: _connTimeMs(pick(['start', 'startTime', 'createdAt'])),
      network: (_connStr(pick(['network', 'type'])) ?? 'tcp').toLowerCase(),
      sourceIp: _connStr(pick(['sourceIp', 'sourceIP', 'source-ip'])) ?? '',
      sourcePort: _connPort(pick(['sourcePort', 'source-port'])),
      destinationIp: _connStr(
        pick(['destinationIp', 'destinationIP', 'destination-ip']),
      ),
      destinationPort: _connPort(
        pick(['destinationPort', 'destination-port']),
      ),
      host: _connStr(pick(['host'])),
      sniffHost: _connStr(pick(['sniffHost', 'sniff-host'])),
      inboundType:
          _connStr(pick(['inboundType', 'inbound-type', 'inbound'])) ?? 'tun',
      inboundIp: _connStr(pick(['inboundIp', 'inboundIP', 'inbound-ip'])),
      inboundPort: _connIntOrNull(pick(['inboundPort', 'inbound-port'])),
      inboundName: _connStr(pick(['inboundName', 'inbound-name'])),
      inboundUser: _connStr(pick(['inboundUser', 'inbound-user'])),
      dnsMode: _connStr(pick(['dnsMode', 'dns-mode'])),
      uid: _connIntOrNull(pick(['uid'])),
      process: _connStr(pick(['process'])),
      processPath: _connStr(pick(['processPath', 'process-path'])),
      remoteDestination: _connStr(
        pick(['remoteDestination', 'remote-destination']),
      ),
      sourceGeoIp: pick(['sourceGeoIp', 'sourceGeoIP']) == null
          ? null
          : _connStrings(pick(['sourceGeoIp', 'sourceGeoIP'])),
      destinationGeoIp: pick(['destinationGeoIp', 'destinationGeoIP']) == null
          ? null
          : _connStrings(pick(['destinationGeoIp', 'destinationGeoIP'])),
      sourceAsn: _connStr(pick(['sourceAsn', 'sourceASN'])),
      destinationAsn: _connStr(pick(['destinationAsn', 'destinationASN'])),
      specialRules: _connStr(pick(['specialRules', 'special-rules'])),
      specialProxy: _connStr(pick(['specialProxy', 'special-proxy'])),
      mitm: _connBool(c['mitm']),
      mitmRefused: _connBool(c['mitmRefused'] ?? c['mitm-refused']),
      chains: _connStrings(c['chains']),
      providerChains: _connStrings(
        c['providerChains'] ?? c['provider-chains'],
      ),
      rule: _connStr(c['rule']) ?? '',
      rulePayload: _connStr(c['rulePayload'] ?? c['rule-payload']) ?? '',
      ruleIndex: _connIntOrNull(c['ruleIndex'] ?? c['rule-index']),
      upload: _connInt(c['upload']) < 0 ? 0 : _connInt(c['upload']),
      download: _connInt(c['download']) < 0 ? 0 : _connInt(c['download']),
      failure: failureRaw is Map && _connStr(failureRaw['kind']) != null
          ? ConnectionFailureDto(
              kind: _connStr(failureRaw['kind'])!,
              message: _connStr(failureRaw['message']) ?? '',
            )
          : null,
      timing: timingRaw is Map && _connTimeMs(timingRaw['accepted']) > 0
          ? ConnectionTimingDto(
              accepted: _connTimeMs(timingRaw['accepted']),
              dnsStart: _connIntOrNull(timingRaw['dnsStart']),
              dnsEnd: _connIntOrNull(timingRaw['dnsEnd']),
              routed: _connIntOrNull(timingRaw['routed']),
              dialStart: _connIntOrNull(timingRaw['dialStart']),
              connected: _connIntOrNull(timingRaw['connected']),
              tls: _connIntOrNull(timingRaw['tls']),
              dialEnd: _connIntOrNull(timingRaw['dialEnd']),
              decrypted: _connIntOrNull(timingRaw['decrypted']),
            )
          : null,
      dnsQueries: [
        for (final id in (c['dnsQueries'] is List ? c['dnsQueries'] as List : const []))
          if (_connIntOrNull(id) != null) _connIntOrNull(id)!,
      ],
    );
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
        for (var i = 0; i < raw.length; i++) {
          final c = raw[i];
          if (c is Map) list.add(_connectionFrom(c, i));
        }
      }
      yield ConnectionsReset(ConnectionSnapshot(list));
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  @override
  Future<void> closeConnections({List<int>? ids}) async {
    // Re-read running state first: the cached flag goes stale when
    // the tunnel was started/stopped outside this backend.
    await engineStatus();
    if (!_running) return;
    if (ids == null) {
      await _cmd('closeAllConnections');
      return;
    }
    // One stale id must not abort the rest of the batch.
    var failed = 0;
    for (final id in ids) {
      try {
        await _cmd('closeConnection', {'id': id});
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0) {
      throw CoreMethodException(
        code: 'rejected',
        message: failed == ids.length
            ? '连接关闭失败（隧道未确认）'
            : '$failed 条连接关闭失败，其余已关闭',
      );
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
  Future<void> clearDnsCache() async { await _cmd('clearDnsCache'); }

  /// Canonical LogLevel names are debug/info/warning/error/silent.
  /// Known aliases fold to them; an unknown level is kept verbatim
  /// (lowercased) instead of being misreported as info — upstream
  /// mapping still collapses unknown to info for display, but the DTO
  /// layer must not invent a severity the core never claimed.
  static String _logLevelName(Object? raw) {
    if (raw is num) {
      // Numeric severities seen in the wild: 0=debug..3=error
      // (concord tiers order) — anything else stays unknown.
      return switch (raw.toInt()) {
        0 => 'debug',
        1 => 'info',
        2 => 'warning',
        3 => 'error',
        _ => 'unknown',
      };
    }
    final name = '${raw ?? ''}'.trim().toLowerCase();
    return switch (name) {
      '' => 'info',
      'warn' || 'warning' => 'warning',
      'err' || 'error' || 'fatal' || 'panic' || 'critical' => 'error',
      'trace' || 'debug' => 'debug',
      'information' || 'info' => 'info',
      'silent' || 'off' || 'none' => 'silent',
      _ => name,
    };
  }

  static int? _logSeverity(String level) => switch (level) {
    'debug' => 0,
    'info' => 1,
    'warning' => 2,
    'error' => 3,
    'silent' => 4,
    _ => null,
  };

  @override
  Stream<List<LogEntry>> watchLogs({LogLevel level = LogLevel.debug}) async* {
    // The extension returns a ring-buffer snapshot each poll. Dedup by
    // occurrence count per (level, text, time) against the previous
    // snapshot: identical repeated lines are real repeats and must
    // not be swallowed, and the same text at another level is a
    // different line.
    var previous = _logSeenCounts;
    var shownFailureAt = _shownFailureAt;
    var appSeq = _nativeLogSeq;
    final minSeverity = _logSeverity(level.name) ?? 0;
    while (true) {
      final map = await _cmdOrNull('logs', {'level': level.name});
      final out = <LogEntry>[];
      // Local Dart diagnostic logs (start/stop/offline/delay errors).
      if (_diagLogReadCursor < _diagLogs.length && minSeverity < 4) {
        final slice = _diagLogs.sublist(_diagLogReadCursor);
        _diagLogReadCursor = _diagLogs.length;
        for (final entry in slice) {
          final sev = _logSeverity(entry.level);
          if (sev == null || sev >= minSeverity) out.add(entry);
        }
      }
      // Native AppDelegate diagnostic logs (works even when disconnected).
      if (minSeverity < 4) {
        try {
          final native = await _channel
              .invokeMapMethod<String, Object?>('diagnosticLogs', {
                'sinceSeq': appSeq,
              })
              .timeout(const Duration(seconds: 5));
          final latest = native?['latestSeq'];
          if (latest is num && latest.toInt() > appSeq) {
            appSeq = latest.toInt();
          }
          final items = native?['logs'];
          if (items is List) {
            for (final item in items) {
              if (item is! Map) continue;
              final seq = item['seq'];
              if (seq is num && seq.toInt() > appSeq) appSeq = seq.toInt();
              final text = '${item['text'] ?? ''}';
              if (text.isEmpty) continue;
              final lvl = _logLevelName(item['level']);
              final sev = _logSeverity(lvl);
              if (sev != null && sev < minSeverity) continue;
              final t = _connTimeMs(item['time']);
              out.add(
                LogEntry(
                  level: lvl,
                  time: t > 0 ? t : DateTime.now().millisecondsSinceEpoch,
                  text: '[NATIVE] $text',
                ),
              );
            }
          }
        } catch (_) {}
      }
      // Start failure lines first, once per failure: when the
      // tunnel never connected the logs command above returns
      // null (disconnected gate), and this is the only output
      // the logs page would otherwise never get.
      if (_lastStartFailureAt != 0 &&
          _lastStartFailureAt != shownFailureAt &&
          minSeverity < 4) {
        shownFailureAt = _lastStartFailureAt;
        for (final line in _lastStartFailureLines) {
          out.add(
            LogEntry(
              level: 'error',
              time: _lastStartFailureAt,
              text: line,
            ),
          );
        }
      }
      _nativeLogSeq = appSeq;
      _shownFailureAt = shownFailureAt;
      final current = <String, int>{};
      // Structured startup entries are the fallback when the core
      // ring is empty (extension up but core log stream not yet
      // subscribed / already trimmed); when the ring has lines
      // they already include the host startup lines, so merging
      // both would double every startup line.
      final ring = map?['logs'];
      final logs = (ring is List && ring.isNotEmpty)
          ? ring
          : map?['startupEntries'];
      if (logs is List) {
        for (final e in logs) {
          String text;
          String lvl;
          int time;
          if (e is Map) {
            text = '${e['message'] ?? e['msg'] ?? e['text'] ?? e['payload'] ?? ''}';
            lvl = _logLevelName(e['level'] ?? e['lvl'] ?? e['severity']);
            time = _connTimeMs(e['time'] ?? e['timestamp'] ?? e['ts']);
          } else {
            text = '$e';
            lvl = 'info';
            time = 0;
            // Extension ring lines are "ISO8601 [level] text" (core)
            // or "ISO8601 text" (host). Strip the stamp (keeping it
            // as the entry time) so the same startup line dedups
            // against its structured startupEntries twin instead of
            // showing twice with a raw timestamp glued on.
            final stamp = RegExp(
              r'^(\d{4}-\d{2}-\d{2}T[\d:.]+(?:Z|[+-]\d{2}:?\d{2})?)\s+',
            ).firstMatch(text);
            if (stamp != null) {
              time =
                  DateTime.tryParse(
                    stamp.group(1)!,
                  )?.millisecondsSinceEpoch ??
                  0;
              text = text.substring(stamp.end);
            }
            final prefix = RegExp(
              r'^\[(debug|info|warn|warning|error|fatal|trace)\]\s*',
              caseSensitive: false,
            ).firstMatch(text);
            if (prefix != null) {
              lvl = _logLevelName(prefix.group(1));
              text = text.substring(prefix.end);
            }
          }
          if (text.isEmpty) continue;
          final key = '$lvl\u0000$time\u0000$text';
          final seen = (current[key] = (current[key] ?? 0) + 1);
          if (seen <= (previous[key] ?? 0)) continue;
          // Level filter: known severities below the request drop;
          // unknown levels are kept (dropping them could hide errors),
          // except under silent, which means no logs at all.
          final severity = _logSeverity(lvl);
          if (minSeverity >= 4) continue;
          if (severity != null && severity < minSeverity) continue;
          out.add(
            LogEntry(
              level: lvl,
              time: time > 0
                  ? time
                  : DateTime.now().millisecondsSinceEpoch,
              text: text,
            ),
          );
        }
        previous = current;
        _logSeenCounts = current;
      }
      if (out.isNotEmpty) yield out;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  @override
  Stream<({List<DnsEntry> entries, int dropped})> watchDns() =>
      const Stream.empty();

  @override
  int _routeVersion = 0;
  final StreamController<RouteStampDto> _routeChanges =
      StreamController<RouteStampDto>.broadcast();

  /// Mode/running flips bump the route version so routed probes
  /// (dashboard exit IP) drop cached answers and re-probe instead
  /// of showing the previous mode's exit.
  void _bumpRoute() {
    _routeVersion++;
    if (!_routeChanges.isClosed) {
      _routeChanges.add(RouteStampDto(epoch: 0, version: _routeVersion));
    }
  }

  @override
  Stream<RouteStampDto> watchRoute() async* {
    yield RouteStampDto(epoch: 0, version: _routeVersion);
    yield* _routeChanges.stream;
  }

  @override
  Stream<List<CoreEventDto>> watchEvents({
    bool delays = false,
    bool state = false,
  }) async* {
    // Seed known delays on subscribe, then live results as they are
    // tested (testDelay and the proxies poll feed the same cache).
    if (delays && _delayCache.isNotEmpty) {
      yield [for (final result in _delayCache.values) DelayEvent(result)];
    }
    yield* _events.stream
        .map(
          (events) => [
            for (final event in events)
              if (delays || event is! DelayEvent) event,
          ],
        )
        .where((events) => events.isNotEmpty);
  }

  Future<OutboundIp> _directOutboundIp(List<String> urls, int timeout) async {
    final candidates = urls.isEmpty
        ? const ['https://ipapi.co/json/', 'https://ipinfo.io/json']
        : urls;
    Object? lastError;
    for (final url in candidates) {
      final client = HttpClient()
        ..connectionTimeout = Duration(milliseconds: timeout);
      final sw = Stopwatch()..start();
      try {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(Duration(milliseconds: timeout));
        req.headers.set(HttpHeaders.userAgentHeader, 'FlClash iOS');
        final resp = await req.close().timeout(
              Duration(milliseconds: timeout),
            );
        final body = await resp.transform(utf8.decoder).join().timeout(
              Duration(milliseconds: timeout),
            );
        if (resp.statusCode >= 200 && resp.statusCode < 300 && body.isNotEmpty) {
          return OutboundIp.fromJson({
            'url': url,
            'body': body,
            'delay': sw.elapsedMilliseconds,
            'chains': <String>[],
            'error': null,
            'route': _running ? 'tunnel' : 'direct',
            'reused': false,
            'epoch': 0,
            'version': 0,
            'running': _running,
          });
        }
        lastError = 'HTTP ${resp.statusCode}';
      } catch (e) {
        lastError = e;
      } finally {
        client.close(force: true);
      }
    }
    throw CoreMethodException(
      code: 'core_unavailable',
      message: '出口 IP 探测失败：$lastError',
    );
  }

  @override
  Future<OutboundIp> outboundIp(
    String proxy,
    List<String> urls, {
    String? reuse,
    required int timeout,
    Duration? guard,
  }) async {
    await _refreshStatusForProbe();
    // Direct probe from the app process: VPN off shows the real
    // (China) exit, VPN on app traffic rides the tunnel and shows
    // the node exit. Extension RPC probe kept as first try only
    // when running; its failure must not blank the dashboard.
    if (!_running || _configLevel == 0) {
      return _directOutboundIp(urls, timeout);
    }
    Map<String, Object?> map;
    try {
      map = await _cmd('probeOutboundIp', {
      'proxy': proxy,
      'urls': urls,
      'timeout': timeout,
      'reuse': ?reuse,
      }, guard ?? Duration(milliseconds: timeout + 15000));
      if ('${map['body'] ?? ''}'.isEmpty) {
        return _directOutboundIp(urls, timeout);
      }
    } catch (e) {
      _logDiag('warning', 'extension probe failed, direct fallback: $e',
          throttleKey: 'probe-fallback');
      return _directOutboundIp(urls, timeout);
    }
    // Core shape is OutboundIp.fromJson's, stamp flattened at the
    // top level; fill the required fields defensively so a partial
    // reply reads as a failed probe, not a cast crash.
    return OutboundIp.fromJson({
      'url': '${map['url'] ?? (urls.isEmpty ? '' : urls.first)}',
      'body': '${map['body'] ?? ''}',
      'delay': _int(map['delay']),
      'chains': [
        if (map['chains'] is List)
          for (final chain in map['chains'] as List) '$chain',
      ],
      'error': map['error'] is String ? map['error'] : null,
      'route': map['route'] is String ? map['route'] : null,
      'reused': map['reused'] == true,
      'epoch': _int(map['epoch']),
      'version': _int(map['version']),
      'running': map['running'] == true,
    });
  }

  @override
  Future<List<ServiceItem>> checkServices(
    String proxy,
    List<String> names, {
    required int timeout,
    Duration? guard,
  }) async {
    await _refreshStatusForProbe();
    if (!_running || _configLevel == 0) return const [];
    final map = await _cmd('probeServices', {
      'proxy': proxy,
      'names': names,
      'timeout': timeout,
    }, guard ?? Duration(milliseconds: timeout + 15000));
    final items = map['items'];
    if (items is! List) {
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: '服务检测失败：扩展未返回 items',
      );
    }
    return [
      for (final item in items)
        if (item is Map)
          ServiceItem.fromJson({
            'name': '${item['name'] ?? ''}',
            'status': '${item['status'] ?? ''}',
            'region': item['region'] is String ? item['region'] : null,
            'ip': item['ip'] is String ? item['ip'] : null,
            'delay': item['delay'] is num ? _int(item['delay']) : null,
            'chains': [
              if (item['chains'] is List)
                for (final chain in item['chains'] as List) '$chain',
            ],
            'checkedAt': _int(item['checkedAt']),
            'epoch': _int(item['epoch']),
            'version': _int(item['version']),
            'running': item['running'] == true,
          }),
    ];
  }

  @override
  Future<JsonMap?> mitmCertificate() async => null;
  // MITM actions must not fake success on iOS: generating/validating/
  // issuing/running would leave the user believing decryption is on.
  @override
  Future<JsonMap> generateMitmCertificate() => throw const CoreMethodException(
    code: 'unsupported',
    message: 'iOS 不支持 MITM（HTTPS 解密）',
  );
  @override
  Future<JsonMap> validateMitm(JsonMap config) =>
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 不支持 MITM（HTTPS 解密）',
      );
  @override
  Future<String> issueMitmCertificate(String host) =>
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 不支持 MITM（HTTPS 解密）',
      );
  @override
  Future<Object?> runMitmScript(String name, {Duration? guard}) =>
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 不支持 MITM（HTTPS 解密）',
      );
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
  Future<void> fetchMitmModule({String? name}) =>
      throw const CoreMethodException(
        code: 'unsupported',
        message: 'iOS 不支持 MITM 模块',
      );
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

/// Bytes variant of [_readProviderFile] for binary (MRS) sets,
/// with .mrs filename candidates added.
Future<List<int>> _readProviderBytes(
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
    if (providersDir != null) '$providersDir/$kind/$name.mrs',
    if (providersDir != null) '$providersDir/$name.mrs',
    if (providersDir != null) '$providersDir/$kind/$name.yaml',
  ];
  for (final candidate in candidates) {
    final file = File(candidate);
    if (await file.exists()) return file.readAsBytes();
  }
  throw CoreMethodException(
    code: 'rejected',
    message: '本地 provider「$name」的文件未找到，隧道无法读取',
  );
}

Future<List<JsonMap>> _readProviderProxies(
  String name,
  Map<dynamic, dynamic> provider,
  Recipe recipe,
) async {
  final text = await _readProviderFile(name, provider, recipe, 'proxies');
  return _providerProxiesFromText(name, provider, text);
}

List<JsonMap> _providerProxiesFromText(
  String name,
  Map<dynamic, dynamic> provider,
  String text,
) {
  final Object? doc;
  try {
    doc = yaml_codec.loadPlainYaml(text);
  } catch (_) {
    throw CoreMethodException(
      code: 'rejected',
      message: 'provider「$name」不是有效的 YAML，未切换配置',
    );
  }
  final rawValue = doc is Map ? doc['proxies'] : doc;
  final List<dynamic> raw;
  if (rawValue is List) {
    raw = rawValue;
  } else {
    // A side-loaded or downloaded provider may be share links.
    final links = [
      for (final line in text.split('\n')) ..._decodeLinkLine(line),
    ];
    if (links.isEmpty) {
      throw CoreMethodException(
        code: 'rejected',
        message: 'provider「$name」没有 proxies 列表，未切换配置',
      );
    }
    raw = links;
  }
  final filterText = provider['filter'];
  final excludeText = provider['exclude-filter'];
  if ((filterText is String && _filterIssue(filterText) != null) ||
      (excludeText is String && _filterIssue(excludeText) != null)) {
    throw CoreMethodException(
      code: 'rejected',
      message: 'provider「$name」的 filter 不是有效正则，未切换配置',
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
        if ((filterText is! String ||
                _filterMatches(filterText, '${item['name']}')) &&
            (excludeText is! String ||
                !_filterMatches(excludeText, '${item['name']}')))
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

/// Inlines file providers (the tunnel sandbox cannot read the app
/// container). A single provider that cannot be inlined or shipped
/// must never block switching the whole config (#57: an MRS set
/// rewritten to type:file by the HTTP prefetch was rejected here as
/// a "local MRS" and the tunnel would not start at all): it is
/// dropped with a warning and the rest of the config applies.
Future<void> _inlineFileProviders(
  Map<String, Object?> config,
  Recipe recipe, {
  Map<String, String> overrides = const {},
  Map<String, String>? providerFiles,
  void Function(String text)? onWarning,
}) async {
  final files = providerFiles ?? <String, String>{};
  void warn(String text) => onWarning?.call(text);
  final inlinedNames = <String, List<String>>{};
  final droppedProxyProviders = <String>{};
  final droppedRuleProviders = <String>{};
  var hasRemoteProxyProvider = false;
  final proxyProviders = config['proxy-providers'];
  if (proxyProviders is Map<String, Object?>) {
    for (final name in proxyProviders.keys.toList()) {
      final provider = proxyProviders[name];
      if (provider is! Map) continue;
      final override = overrides[name];
      if (override == null && !_isFileProvider(provider)) {
        hasRemoteProxyProvider = true;
        continue;
      }
      try {
        final proxies = override != null
            ? _providerProxiesFromText(name, provider, override)
            : await _readProviderProxies(name, provider, recipe);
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
      } catch (error) {
        warn('代理 provider「$name」处理失败，已跳过该 provider，其余配置继续生效：$error');
        droppedProxyProviders.add(name);
      }
      proxyProviders.remove(name);
    }
    if (proxyProviders.isEmpty) config.remove('proxy-providers');
  }
  if (inlinedNames.isNotEmpty || droppedProxyProviders.isNotEmpty) {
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
            } else if (!droppedProxyProviders.contains('$item')) {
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
        // A group left with no members (its only provider was
        // dropped) would make the core refuse the whole config.
        if (members.isEmpty && remainingUse.isEmpty) members.add('DIRECT');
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
      if (provider is! Map) continue;
      // Already shipped as a file by the HTTP prefetch (rewritten
      // to type:file above): the extension writes it before
      // config.apply, nothing to inline. Rejecting it here was
      // the #57 "local MRS cannot inline" tunnel blocker.
      if (files.containsKey(name)) continue;
      final override = overrides[name];
      if (override == null && !_isFileProvider(provider)) continue;
      try {
        final format = '${provider['format'] ?? 'yaml'}';
        if (format == 'mrs') {
          // Local MRS: read the bytes from the app sandbox and
          // ship them to the extension exactly like prefetched
          // HTTP MRS sets.
          final bytes = await _readProviderBytes(
            name,
            provider,
            recipe,
            'rules',
          );
          if (!_isMrsBytes(bytes)) {
            throw CoreMethodException(
              code: 'rejected',
              message: '本地规则集「$name」不是有效的 MRS 文件',
            );
          }
          if (bytes.length > 2 * 1024 * 1024) {
            throw CoreMethodException(
              code: 'rejected',
              message: '本地规则集「$name」过大（超过 2MB），无法下发',
            );
          }
          files[name] = base64Encode(bytes);
          final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
          provider['type'] = 'file';
          provider['path'] = './rules/$safe.mrs';
          provider.remove('url');
          provider.remove('interval');
          continue;
        }
        final text =
            override ??
            await _readProviderFile(name, provider, recipe, 'rules');
        final yamlPayload = _rulePayloadLines(text);
        if (format == 'yaml' && yamlPayload == null) {
          throw CoreMethodException(
            code: 'rejected',
            message: '本地规则集「$name」没有 payload 列表',
          );
        }
        final payload = yamlPayload ??
            [
              for (final line in text.split('\n'))
                if (line.trim().isNotEmpty && !line.trim().startsWith('#'))
                  line.trim(),
            ];
        if (payload.isEmpty) {
          throw CoreMethodException(
            code: 'rejected',
            message: '本地规则集「$name」没有 payload',
          );
        }
        fileProviders[name] = (
          behavior: provider['behavior'] is String
              ? provider['behavior'] as String
              : _detectRuleBehavior(payload),
          payload: payload,
        );
        ruleProviders.remove(name);
      } catch (error) {
        warn('规则集「$name」处理失败，已跳过该规则集，其余配置继续生效：$error');
        droppedRuleProviders.add(name);
        ruleProviders.remove(name);
      }
    }
    if (ruleProviders.isEmpty) config.remove('rule-providers');
    if (fileProviders.isNotEmpty || droppedRuleProviders.isNotEmpty) {
      List<Object?> expandRules(List<dynamic> rules) {
        final expanded = <Object?>[];
        for (final rule in rules) {
          final parts = rule is String ? rule.split(',') : const <String>[];
          final isRuleSet =
              parts.length >= 3 && parts[0].trim() == 'RULE-SET';
          final provider =
              isRuleSet ? fileProviders[parts[1].trim()] : null;
          if (isRuleSet && droppedRuleProviders.contains(parts[1].trim())) {
            // Provider was dropped above; a dangling RULE-SET
            // reference would make the core refuse the config.
            continue;
          }
          if (provider == null) {
            expanded.add(rule);
          } else {
            var skipped = 0;
            for (final line in provider.payload) {
              try {
                expanded.add(
                  _expandRulePayload(
                    parts[1].trim(),
                    provider.behavior,
                    line,
                    parts[2].trim(),
                    [for (final param in parts.skip(3)) param.trim()],
                  ),
                );
              } catch (_) {
                skipped++;
              }
            }
            if (skipped > 0) {
              warn(
                '规则集「${parts[1].trim()}」有 $skipped 条规则无法在 iOS 内联，已跳过这些条目，其余继续生效',
              );
            }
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

/// Splits raw userinfo on the first ':' BEFORE percent-decoding:
/// decoding first turns an encoded %3A inside a password into a
/// separator and silently truncates it.
(String, String?) _splitUserinfo(String rawUser) {
  final colon = rawUser.indexOf(':');
  if (colon < 0) return (_decodeSafe(rawUser), null);
  return (
    _decodeSafe(rawUser.substring(0, colon)),
    _decodeSafe(rawUser.substring(colon + 1)),
  );
}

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
    if (parsed.user.contains(':')) {
      final (cipher, password) = _splitUserinfo(parsed.user);
      credentials = '$cipher:$password';
    } else {
      credentials = _tryBase64Text(_decodeSafe(parsed.user)) ?? '';
    }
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
  if (query['security'] == 'reality') {
    final publicKey = query['pbk'];
    if (publicKey == null || publicKey.isEmpty) return null;
    proxy['reality-opts'] = {
      'public-key': publicKey,
      if (query['sid'] != null && query['sid']!.isNotEmpty)
        'short-id': query['sid'],
    };
  }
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
  // Realm rendezvous has no agreed link form here; guessing one
  // would produce a node that silently connects elsewhere.
  if (query.keys.any((key) => key.startsWith('realm'))) return null;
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
  final (uuid, password) = _splitUserinfo(auth.user);
  if (uuid.isEmpty || password == null) return null;
  final proxy = _baseProxy(name, 'tuic', auth)
    ..['uuid'] = uuid
    ..['password'] = password;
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
    final (username, password) = _splitUserinfo(auth.user);
    proxy['username'] = username;
    if (password != null) proxy['password'] = password;
  }
  if (tls) proxy['tls'] = true;
  return proxy;
}

JsonMap? _parseHysteria(
  String authority,
  Map<String, String> query,
  String name,
) {
  final auth = _parseAuthority(authority);
  if (auth == null) return null;
  final authStr = query['auth'] ??
      (auth.user.isNotEmpty ? _decodeSafe(auth.user) : '');
  if (authStr.isEmpty) return null;
  final proxy = _baseProxy(name, 'hysteria', auth)..['auth-str'] = authStr;
  final ports = query['mport'] ?? auth.ports;
  if (ports != null && ports.isNotEmpty) proxy['ports'] = ports;
  if (query['obfs'] != null) proxy['obfs'] = query['obfs'];
  if (query['protocol'] != null) proxy['protocol'] = query['protocol'];
  final up = query['up'] ?? query['upmbps'];
  if (up != null) proxy['up'] = up.contains(' ') ? up : '$up Mbps';
  final down = query['down'] ?? query['downmbps'];
  if (down != null) proxy['down'] = down.contains(' ') ? down : '$down Mbps';
  final hopInterval = int.tryParse(query['hop-interval'] ?? '');
  if (hopInterval != null) proxy['hop-interval'] = hopInterval;
  _setTlsFields(proxy, query, sniKey: 'sni');
  return proxy;
}

/// ssr://base64(server:port:protocol:cipher:obfs:base64(password)
///   /?obfsparam=base64&protoparam=base64&remarks=base64)
JsonMap? _parseSsr(String authority, Map<String, String> query, String name) {
  final decoded = _tryBase64Authority(authority);
  if (decoded == null) return null;
  final mainEnd = decoded.indexOf('/?');
  final main = mainEnd < 0 ? decoded : decoded.substring(0, mainEnd);
  final params = mainEnd < 0
      ? const <String, String>{}
      : _parseQuery(decoded.substring(mainEnd + 2));
  // server may be IPv6 without brackets in ssr links: split from
  // the right, the last five fields are fixed.
  final parts = main.split(':');
  if (parts.length < 6) return null;
  final password = _tryBase64Text(parts.last);
  final obfs = parts[parts.length - 2];
  final cipher = parts[parts.length - 3];
  final protocol = parts[parts.length - 4];
  final port = int.tryParse(parts[parts.length - 5]);
  final server = parts.sublist(0, parts.length - 5).join(':');
  if (server.isEmpty ||
      port == null ||
      port < 1 ||
      port > 65535 ||
      cipher.isEmpty ||
      password == null ||
      password.isEmpty) {
    return null;
  }
  String? param(String key) {
    final value = params[key];
    return value == null ? null : _tryBase64Text(value);
  }

  final remarks = param('remarks');
  return {
    'name': name.isNotEmpty ? name : (remarks ?? ''),
    'type': 'ssr',
    'server': server,
    'port': port,
    'cipher': cipher,
    'password': password,
    'protocol': protocol,
    'obfs': obfs,
    if (param('protoparam') != null) 'protocol-param': param('protoparam'),
    if (param('obfsparam') != null) 'obfs-param': param('obfsparam'),
  };
}

JsonMap? _parseMieru(String authority, Map<String, String> query, String name) {
  final auth = _parseAuthority(authority);
  if (auth == null) return null;
  final (username, password) = _splitUserinfo(auth.user);
  if (username.isEmpty || password == null || password.isEmpty) return null;
  final proxy = _baseProxy(name, 'mieru', auth)
    ..['username'] = username
    ..['password'] = password;
  final transport = query['transport'];
  if (transport != null && transport.isNotEmpty) {
    proxy['transport'] = transport.toUpperCase();
  }
  for (final key in const [
    'multiplexing',
    'handshake-mode',
    'traffic-pattern',
    'port-range',
  ]) {
    final value = query[key];
    if (value != null && value.isNotEmpty) proxy[key] = value;
  }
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
    'hysteria' || 'hy' => _parseHysteria(rest, query, name),
    'ssr' => _parseSsr(rest, query, name),
    'mierus' || 'mieru' => _parseMieru(rest, query, name),
    'anytls' => _parseAnytls(rest, query, name),
    'tuic' => _parseTuic(rest, query, name),
    'socks5' || 'socks5h' || 'socks' =>
      _parseUserPasswordProxy('socks5', rest, name),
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
  if (reality is Map &&
      (reality['public-key'] == null ||
          '${reality['public-key']}'.isEmpty)) {
    return '';
  }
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
  final reality = proxy['reality-opts'];
  if (reality is Map &&
      (reality['public-key'] == null ||
          '${reality['public-key']}'.isEmpty)) {
    return '';
  }
  final query = _queryString({
    ..._transportQuery(proxy),
    if (reality is Map) 'security': 'reality',
    if (reality is Map) 'pbk': '${reality['public-key']}',
    if (reality is Map && reality['short-id'] != null)
      'sid': '${reality['short-id']}',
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
  // Realm rendezvous: no agreed link form, do not guess one.
  final realm = proxy['realm-opts'];
  if (realm is Map && realm.isNotEmpty) return '';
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

String _encodeHysteria(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final authStr = _str(proxy, 'auth-str') ?? _str(proxy, 'auth');
  if (hostPort == null || authStr == null) return '';
  String? mbps(String key) {
    final value = _str(proxy, key);
    if (value == null) return null;
    final match = RegExp(r'^([\d.]+)').firstMatch(value);
    return match?.group(1);
  }

  final query = _queryString({
    'auth': authStr,
    'insecure': proxy['skip-cert-verify'] == true ? '1' : null,
    'peer': _str(proxy, 'sni'),
    'obfs': _str(proxy, 'obfs'),
    'protocol': _str(proxy, 'protocol'),
    'upmbps': mbps('up'),
    'downmbps': mbps('down'),
    'alpn': _alpnText(proxy),
    'mport': _str(proxy, 'ports'),
    'hop-interval': _str(proxy, 'hop-interval'),
  });
  return 'hysteria://$hostPort$query${_fragment(proxy)}';
}

String _encodeSsr(JsonMap proxy) {
  final server = _str(proxy, 'server');
  final port = _intValue(proxy['port']);
  final cipher = _str(proxy, 'cipher');
  final password = _str(proxy, 'password');
  if (server == null || port == null || cipher == null || password == null) {
    return '';
  }
  String b64(String value) =>
      base64Url.encode(utf8.encode(value)).replaceAll('=', '');
  final params = <String>[
    if (_str(proxy, 'obfs-param') != null)
      'obfsparam=${b64(_str(proxy, 'obfs-param')!)}',
    if (_str(proxy, 'protocol-param') != null)
      'protoparam=${b64(_str(proxy, 'protocol-param')!)}',
    if (_str(proxy, 'name') != null) 'remarks=${b64(_str(proxy, 'name')!)}',
  ];
  final main =
      '$server:$port:${_str(proxy, 'protocol') ?? 'origin'}:$cipher:'
      '${_str(proxy, 'obfs') ?? 'plain'}:${b64(password)}'
      '${params.isEmpty ? '' : '/?${params.join('&')}'}';
  return 'ssr://${b64(main)}';
}

String _encodeMieru(JsonMap proxy) {
  final hostPort = _hostPort(proxy);
  final username = _str(proxy, 'username');
  final password = _str(proxy, 'password');
  if (hostPort == null || username == null || password == null) return '';
  final query = _queryString({
    'transport': _str(proxy, 'transport'),
    'multiplexing': _str(proxy, 'multiplexing'),
    'handshake-mode': _str(proxy, 'handshake-mode'),
    'traffic-pattern': _str(proxy, 'traffic-pattern'),
    'port-range': _str(proxy, 'port-range'),
  });
  return 'mierus://${Uri.encodeComponent(username)}:'
      '${Uri.encodeComponent(password)}@$hostPort$query${_fragment(proxy)}';
}

String _encodeLink(JsonMap proxy) {
  try {
    return switch ('${proxy['type']}') {
      'ss' => _encodeSs(proxy),
      'vless' => _encodeVless(proxy),
      'trojan' => _encodeTrojan(proxy),
      'vmess' => _encodeVmess(proxy),
      'hysteria2' => _encodeHysteria2(proxy),
      'hysteria' => _encodeHysteria(proxy),
      'ssr' => _encodeSsr(proxy),
      'mieru' => _encodeMieru(proxy),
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

/// SHA-256 of the composed YAML: apply/preview digests must match
/// what any other tool computes over the same bytes, and the
/// same-hash restart skip must not collide on a weak hash.
String _digestOf(String text) => sha256.convert(utf8.encode(text)).toString();

bool _isMrsBytes(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x28 &&
    bytes[1] == 0xb5 &&
    bytes[2] == 0x2f &&
    bytes[3] == 0xfd;

/// Payload lines of a YAML rule set, null when the text is not one.
List<String>? _rulePayloadLines(String text) {
  try {
    final doc = yaml_codec.loadPlainYaml(text);
    final raw = doc is Map ? doc['payload'] : doc;
    if (raw is List) return [for (final item in raw) '$item'];
  } catch (_) {}
  return null;
}

bool _isCidr(String value) {
  final slash = value.lastIndexOf('/');
  if (slash <= 0) return false;
  final address = InternetAddress.tryParse(value.substring(0, slash));
  final prefix = int.tryParse(value.substring(slash + 1));
  if (address == null || prefix == null) return false;
  return prefix >= 0 &&
      prefix <= (address.type == InternetAddressType.IPv6 ? 128 : 32);
}

String _detectRuleBehavior(List<String> lines) {
  if (lines.every(_isCidr)) return 'ipcidr';
  final domainLike = RegExp(r'^\+?\.?[A-Za-z0-9_*.-]+$');
  if (lines.every((line) => !line.contains(',') && domainLike.hasMatch(line))) {
    return 'domain';
  }
  return 'classical';
}

String _ruleTypeOf(String rule) {
  final comma = rule.indexOf(',');
  return (comma < 0 ? rule : rule.substring(0, comma)).trim().toUpperCase();
}

JsonMap _ruleTableEntry(String rule) {
  final parts = rule.split(',');
  final type = _ruleTypeOf(rule);
  if (type == 'MATCH' || parts.length < 2) {
    return {'type': type, 'payload': ''};
  }
  if (const {'AND', 'OR', 'NOT'}.contains(type)) {
    final close = rule.lastIndexOf('),');
    return {
      'type': type,
      'payload': close < 0 ? '' : rule.substring(type.length + 1, close + 1),
    };
  }
  return {'type': type, 'payload': parts[1].trim()};
}

/// Why a filter regex would be rejected, in mihomo's RE2 dialect:
/// backtick-separated parts, inline flags, no lookaround/backrefs.
String? _filterIssue(String filter) {
  for (final part in filter.split('`')) {
    if (part.isEmpty) continue;
    if (RegExp(r'\(\?<?[=!]').hasMatch(part)) {
      return '正则不支持前瞻/后顾（RE2）：$part';
    }
    if (RegExp(r'\\[1-9]|\\k<|\(\?>').hasMatch(part)) {
      return '正则不支持反向引用（RE2）：$part';
    }
    try {
      _compileFilterPart(part);
    } catch (_) {
      return '正则不合法：$part';
    }
  }
  return null;
}

RegExp _compileFilterPart(String part) {
  var pattern = part;
  var caseSensitive = true;
  var multiLine = false;
  var dotAll = false;
  // RE2 inline flags Dart cannot parse: (?i), (?i:...), (?P<name>...)
  pattern = pattern.replaceAllMapped(
    RegExp(r'\(\?([imsU]+)([:)])'),
    (match) {
      final flags = match.group(1)!;
      if (flags.contains('i')) caseSensitive = false;
      if (flags.contains('m')) multiLine = true;
      if (flags.contains('s')) dotAll = true;
      return match.group(2) == ':' ? '(?:' : '';
    },
  );
  pattern = pattern.replaceAll('(?P<', '(?<');
  return RegExp(
    pattern,
    caseSensitive: caseSensitive,
    multiLine: multiLine,
    dotAll: dotAll,
  );
}

bool _filterMatches(String filter, String value) {
  for (final part in filter.split('`')) {
    if (part.isEmpty) continue;
    try {
      if (_compileFilterPart(part).hasMatch(value)) return true;
    } catch (_) {
      return false;
    }
  }
  return false;
}

const _proxyTypes = {
  'ss', 'ssr', 'vmess', 'vless', 'trojan', 'anytls', 'hysteria2',
  'hysteria', 'tuic', 'wireguard', 'socks5', 'http', 'snell', 'ssh',
  'mieru', 'easytier', 'shadowquic', 'gost-relay', 'sudoku', 'masque',
  'trusttunnel', 'openvpn', 'zerotier', 'direct', 'dns', 'reject',
  'rematch', 'pass', 'relay',
};

/// Transports the validator accepts; capabilities() reports the
/// same set, one source for both.
const _transports = {
  'tcp', 'ws', 'grpc', 'h2', 'http', 'xhttp', 'splithttp',
  'httpupgrade', 'kcp', 'quic',
};

/// SS plugins the link codec and validator handle.
const _ssPlugins = {'obfs', 'v2ray-plugin', 'shadow-tls'};

const _noServerTypes = {
  'direct', 'dns', 'reject', 'rematch', 'pass', 'wireguard', 'zerotier',
  'easytier',
};

const _requiredProxyFields = <String, List<String>>{
  'ss': ['cipher', 'password'],
  'ssr': ['cipher', 'password'],
  'vmess': ['uuid'],
  'vless': ['uuid'],
  'trojan': ['password'],
  'anytls': ['password'],
  'tuic': ['password'],
  'snell': ['psk'],
  'wireguard': ['private-key'],
};

/// First clear defect in one proxy definition, null when usable.
/// Deliberately conservative: only what the core would refuse.
String? _proxyIssue(JsonMap proxy) {
  final name = proxy['name'];
  if (name is! String || name.trim().isEmpty) return '节点缺少名称';
  final type = proxy['type'];
  if (type is! String || type.isEmpty) return '节点「$name」缺少类型';
  if (!_proxyTypes.contains(type.toLowerCase())) {
    return '节点「$name」类型「$type」不受支持';
  }
  final kind = type.toLowerCase();
  if (!_noServerTypes.contains(kind)) {
    final server = proxy['server'];
    if (server is! String || server.trim().isEmpty) {
      return '节点「$name」缺少服务器地址';
    }
    if (server.contains(' ') || server.contains('://')) {
      return '节点「$name」服务器地址不合法';
    }
    final port = _intValue(proxy['port']);
    if (port == null || port < 1 || port > 65535) {
      return '节点「$name」端口不合法';
    }
  }
  for (final field in _requiredProxyFields[kind] ?? const <String>[]) {
    final value = proxy[field];
    if (value == null || '$value'.isEmpty) {
      return '节点「$name」缺少 $field';
    }
  }
  if (kind == 'hysteria2' &&
      (proxy['password'] == null || '${proxy['password']}'.isEmpty)) {
    return '节点「$name」缺少 password';
  }
  if (kind == 'hysteria' &&
      (proxy['auth-str'] == null || '${proxy['auth-str']}'.isEmpty) &&
      (proxy['auth_str'] == null || '${proxy['auth_str']}'.isEmpty)) {
    return '节点「$name」缺少 auth-str';
  }
  if (kind == 'wireguard' &&
      proxy['public-key'] == null &&
      proxy['peers'] == null) {
    return '节点「$name」缺少 public-key/peers';
  }
  final network = proxy['network'];
  if (network != null &&
      !_transports.contains('$network'.toLowerCase())) {
    return '节点「$name」传输类型「$network」不受支持';
  }
  final reality = proxy['reality-opts'];
  if (reality is Map &&
      (reality['public-key'] == null ||
          '${reality['public-key']}'.isEmpty)) {
    return '节点「$name」reality 缺少 public-key';
  }
  return null;
}

const _ruleTypes = {
  'DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD', 'DOMAIN-REGEX',
  'DOMAIN-WILDCARD', 'GEOSITE', 'GEOIP', 'IP-CIDR', 'IP-CIDR6',
  'IP-SUFFIX', 'IP-ASN', 'SRC-GEOIP', 'SRC-IP-ASN', 'SRC-IP-CIDR',
  'SRC-IP-SUFFIX', 'SRC-PORT', 'DST-PORT', 'IN-PORT', 'IN-TYPE',
  'IN-USER', 'IN-NAME', 'PROCESS-NAME', 'PROCESS-PATH',
  'PROCESS-NAME-REGEX', 'PROCESS-PATH-REGEX', 'UID', 'NETWORK', 'DSCP',
  'RULE-SET', 'AND', 'OR', 'NOT', 'SUB-RULE', 'MATCH', 'FINAL',
  'REMATCH-NAME',
};

const _groupTypes = {
  'select', 'url-test', 'fallback', 'load-balance', 'relay',
};

/// Validates the composed config the way the tunnel core would
/// refuse it, so preview/apply fail here with a named cause instead
/// of the tunnel dying on start. Conservative: unknown references
/// pass while an HTTP proxy provider could still supply them.
void _validateComposed(Map<String, Object?> config) {
  Never fail(String message) =>
      throw CoreMethodException(code: 'rejected', message: '配置校验失败：$message');

  // A map with none of the profile sections is garbage that parsed
  // as YAML, not a profile: preview/apply must refuse it instead
  // of reporting an empty-but-healthy config.
  if (!const [
    'proxies',
    'proxy-groups',
    'proxy-providers',
    'rules',
  ].any(config.containsKey)) {
    fail('不是有效的代理配置（缺少 proxies/proxy-groups/rules）');
  }
  for (final section in const ['dns', 'sniffer', 'tun', 'ntp']) {
    final value = config[section];
    if (value != null && value is! Map) fail('$section 不是映射');
  }
  final sniffer = config['sniffer'];
  if (sniffer is Map &&
      sniffer['enable'] != null &&
      sniffer['enable'] is! bool) {
    fail('sniffer.enable 不是布尔值');
  }
  final mode = config['mode'];
  if (mode != null &&
      !const {'rule', 'global', 'direct'}.contains('$mode'.toLowerCase())) {
    fail('mode「$mode」不合法');
  }

  final outboundNames = <String>{
    'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS',
  };
  final proxies = config['proxies'];
  if (proxies != null && proxies is! List) fail('proxies 不是列表');
  if (proxies is List) {
    for (final item in proxies) {
      if (item is! Map) fail('proxies 里有非映射条目');
      final issue = _proxyIssue(_deepCopy(item) as JsonMap);
      if (issue != null) fail(issue);
      final name = '${item['name']}';
      if (!outboundNames.add(name)) fail('出站名称「$name」重复');
    }
  }

  final proxyProviders = config['proxy-providers'];
  if (proxyProviders != null && proxyProviders is! Map) {
    fail('proxy-providers 不是映射');
  }
  final hasRemoteProviders =
      proxyProviders is Map && proxyProviders.isNotEmpty;
  if (proxyProviders is Map) {
    for (final entry in proxyProviders.entries) {
      final provider = entry.value;
      if (provider is! Map) fail('proxy-provider「${entry.key}」不是映射');
      final type = '${provider['type'] ?? ''}'.toLowerCase();
      if (type == 'http' &&
          (provider['url'] == null || '${provider['url']}'.isEmpty)) {
        fail('proxy-provider「${entry.key}」缺少 url');
      }
      for (final key in const ['filter', 'exclude-filter']) {
        final filter = provider[key];
        if (filter is String && _filterIssue(filter) != null) {
          fail('proxy-provider「${entry.key}」的 $key 正则不合法');
        }
      }
    }
  }
  final ruleProviders = config['rule-providers'];
  if (ruleProviders != null && ruleProviders is! Map) {
    fail('rule-providers 不是映射');
  }
  if (ruleProviders is Map) {
    for (final entry in ruleProviders.entries) {
      final provider = entry.value;
      if (provider is! Map) fail('rule-provider「${entry.key}」不是映射');
      final behavior = provider['behavior'];
      if (behavior != null &&
          !const {
            'domain', 'ipcidr', 'classical',
          }.contains('$behavior'.toLowerCase())) {
        fail('rule-provider「${entry.key}」behavior「$behavior」不合法');
      }
      final format = provider['format'];
      if (format != null &&
          !const {'yaml', 'text', 'mrs'}.contains('$format'.toLowerCase())) {
        fail('rule-provider「${entry.key}」format「$format」不合法');
      }
      final type = '${provider['type'] ?? ''}'.toLowerCase();
      if (type == 'http' &&
          (provider['url'] == null || '${provider['url']}'.isEmpty)) {
        fail('rule-provider「${entry.key}」缺少 url');
      }
    }
  }

  final groups = config['proxy-groups'];
  if (groups != null && groups is! List) fail('proxy-groups 不是列表');
  final groupMembers = <String, List<String>>{};
  if (groups is List) {
    for (final item in groups) {
      if (item is! Map) fail('proxy-groups 里有非映射条目');
      final name = item['name'];
      if (name is! String || name.trim().isEmpty) fail('代理组缺少名称');
      final type = '${item['type'] ?? 'select'}'.toLowerCase();
      if (!_groupTypes.contains(type)) {
        fail('代理组「$name」类型「$type」不受支持');
      }
      if (!outboundNames.add(name)) fail('出站名称「$name」重复');
      final members = item['proxies'];
      if (members != null && members is! List) {
        fail('代理组「$name」的 proxies 不是列表');
      }
      groupMembers[name] = [
        if (members is List) for (final member in members) '$member',
      ];
      final use = item['use'];
      if (use is List) {
        for (final item in use) {
          if (!(proxyProviders is Map &&
              proxyProviders.containsKey('$item'))) {
            fail('代理组「$name」引用了不存在的 provider「$item」');
          }
        }
      }
      for (final key in const ['filter', 'exclude-filter']) {
        final filter = item[key];
        if (filter is String && _filterIssue(filter) != null) {
          fail('代理组「$name」的 $key 正则不合法');
        }
      }
    }
    if (!hasRemoteProviders) {
      for (final entry in groupMembers.entries) {
        for (final member in entry.value) {
          if (!outboundNames.contains(member) && member != 'GLOBAL') {
            fail('代理组「${entry.key}」引用了不存在的出站「$member」');
          }
        }
      }
    }
  }
  outboundNames.add('GLOBAL');

  void validateRules(Object? rules, String where) {
    if (rules == null) return;
    if (rules is! List) fail('$where 不是列表');
    for (final item in rules) {
      if (item is! String || item.trim().isEmpty) {
        fail('$where 里有空规则');
      }
      final rule = item.trim();
      final type = _ruleTypeOf(rule);
      if (!_ruleTypes.contains(type)) fail('规则类型「$type」不受支持：$rule');
      final String target;
      if (type == 'MATCH' || type == 'FINAL') {
        final parts = rule.split(',');
        if (parts.length < 2 || parts[1].trim().isEmpty) {
          fail('MATCH 规则缺少目标：$rule');
        }
        target = parts[1].trim();
      } else if (const {'AND', 'OR', 'NOT'}.contains(type)) {
        final close = rule.lastIndexOf('),');
        if (close < 0) fail('逻辑规则缺少目标：$rule');
        target = rule.substring(close + 2).split(',').first.trim();
        if (target.isEmpty) fail('逻辑规则缺少目标：$rule');
      } else {
        final parts = rule.split(',');
        if (parts.length < 3) fail('规则缺少目标：$rule');
        final payload = parts[1].trim();
        if (payload.isEmpty) fail('规则缺少匹配内容：$rule');
        if (const {'IP-CIDR', 'IP-CIDR6', 'SRC-IP-CIDR'}.contains(type) &&
            !_isCidr(payload)) {
          fail('规则 CIDR 不合法：$rule');
        }
        if (const {'DST-PORT', 'SRC-PORT', 'IN-PORT'}.contains(type)) {
          for (final token in payload.split('/')) {
            for (final bound in token.split('-')) {
              final port = int.tryParse(bound.trim());
              if (port == null || port < 0 || port > 65535) {
                fail('规则端口不合法：$rule');
              }
            }
          }
        }
        if (type == 'RULE-SET' &&
            !(ruleProviders is Map && ruleProviders.containsKey(payload))) {
          fail('规则引用了不存在的规则集「$payload」');
        }
        target = const {'no-resolve', 'src'}.contains(parts.last.trim())
            ? parts[parts.length - 2].trim()
            : parts.last.trim();
        if (target.isEmpty) fail('规则缺少目标：$rule');
        if (type == 'SUB-RULE') {
          // SUB-RULE,((condition)),name — the name is the target.
          final subRules = config['sub-rules'];
          if (!(subRules is Map && subRules.containsKey(target))) {
            fail('规则引用了不存在的子规则「$target」');
          }
          continue;
        }
      }
      if (!hasRemoteProviders && !outboundNames.contains(target)) {
        fail('规则目标「$target」不存在：$rule');
      }
    }
  }

  validateRules(config['rules'], 'rules');
  final subRules = config['sub-rules'];
  if (subRules != null) {
    if (subRules is! Map) fail('sub-rules 不是映射');
    for (final entry in subRules.entries) {
      validateRules(entry.value, 'sub-rules.${entry.key}');
    }
  }
}

final class _IosProxiesReset extends ProxiesReset {
  const _IosProxiesReset(this.groups);
  @override
  final ProxyGroupsDto groups;
}
