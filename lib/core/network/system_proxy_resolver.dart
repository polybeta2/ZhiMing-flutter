import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 解析后的系统代理配置（支持 Windows 注册表 / iOS CFNetwork / 环境变量，无需 TUN 虚拟网卡）。
class SystemProxyConfig {
  const SystemProxyConfig({
    required this.enabled,
    this.httpProxy,
    this.httpsProxy,
    this.bypassRules = const [],
    this.pacUrl,
  });

  static const SystemProxyConfig direct = SystemProxyConfig(enabled: false);

  final bool enabled;
  final String? httpProxy;
  final String? httpsProxy;
  final List<String> bypassRules;
  final String? pacUrl;

  bool get hasAnyProxy =>
      enabled &&
      ((httpProxy != null && httpProxy!.isNotEmpty) ||
          (httpsProxy != null && httpsProxy!.isNotEmpty));

  String get displaySummary {
    if (!hasAnyProxy) {
      if (pacUrl != null && pacUrl!.isNotEmpty) {
        return 'PAC 脚本 ($pacUrl) — 建议改为固定系统代理端口';
      }
      return '未开启或直连';
    }
    final h = httpProxy ?? '';
    final hs = httpsProxy ?? '';
    if (h.isNotEmpty && hs.isNotEmpty && h != hs) {
      return 'HTTP $h · HTTPS $hs';
    }
    return hs.isNotEmpty ? hs : h;
  }

  /// 解析 Windows Internet Settings (`ProxyEnable` / `ProxyServer` / `ProxyOverride`)。
  /// 支持 `127.0.0.1:7890`、`http://127.0.0.1:7890` 以及 `http=127.0.0.1:7890;https=127.0.0.1:7890;socks=...`。
  factory SystemProxyConfig.fromWindowsRegistry({
    required bool enabled,
    required String proxyServer,
    String proxyOverride = '',
    String pacUrl = '',
  }) {
    final trimmedPac = pacUrl.trim();
    if (!enabled) {
      return SystemProxyConfig(
        enabled: false,
        pacUrl: trimmedPac.isEmpty ? null : trimmedPac,
      );
    }
    final raw = proxyServer.trim();
    if (raw.isEmpty) {
      return SystemProxyConfig(
        enabled: false,
        pacUrl: trimmedPac.isEmpty ? null : trimmedPac,
      );
    }

    String? http;
    String? https;
    if (raw.contains('=')) {
      for (final part in raw.split(';')) {
        final idx = part.indexOf('=');
        if (idx <= 0) continue;
        final scheme = part.substring(0, idx).trim().toLowerCase();
        final addr = _cleanHostPort(part.substring(idx + 1));
        if (addr == null) continue;
        if (scheme == 'http') http = addr;
        if (scheme == 'https') https = addr;
      }
      https ??= http;
      http ??= https;
    } else {
      final addr = _cleanHostPort(raw);
      http = addr;
      https = addr;
    }

    final bypass = proxyOverride
        .split(';')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    return SystemProxyConfig(
      enabled: (http != null && http.isNotEmpty) ||
          (https != null && https.isNotEmpty),
      httpProxy: http,
      httpsProxy: https,
      bypassRules: bypass,
      pacUrl: trimmedPac.isEmpty ? null : trimmedPac,
    );
  }

  /// 解析 iOS `CFNetworkCopySystemProxySettings` 返回字典。
  factory SystemProxyConfig.fromIosSettings(Map<Object?, Object?> raw) {
    final httpEnable = raw['httpEnable'] == true;
    final httpsEnable = raw['httpsEnable'] == true;
    final httpHost = raw['httpProxy']?.toString().trim() ?? '';
    final httpPort = (raw['httpPort'] as num?)?.toInt() ?? 0;
    final httpsHost = raw['httpsProxy']?.toString().trim() ?? '';
    final httpsPort = (raw['httpsPort'] as num?)?.toInt() ?? 0;

    String? httpAddr =
        httpEnable && httpHost.isNotEmpty && httpPort > 0
            ? '$httpHost:$httpPort'
            : null;
    String? httpsAddr =
        httpsEnable && httpsHost.isNotEmpty && httpsPort > 0
            ? '$httpsHost:$httpsPort'
            : null;
    httpsAddr ??= httpAddr;
    httpAddr ??= httpsAddr;

    final excRaw = raw['exceptionsList'];
    final bypass = excRaw is List
        ? excRaw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final pacUrl = raw['pacUrl']?.toString().trim();

    return SystemProxyConfig(
      enabled: httpAddr != null || httpsAddr != null,
      httpProxy: httpAddr,
      httpsProxy: httpsAddr,
      bypassRules: bypass,
      pacUrl: pacUrl != null && pacUrl.isNotEmpty ? pacUrl : null,
    );
  }

  /// 兜底从环境变量 (`HTTP_PROXY` / `HTTPS_PROXY` / `NO_PROXY`) 读取代理。
  factory SystemProxyConfig.fromEnvironment(Map<String, String> env) {
    String? pick(List<String> keys) {
      for (final k in keys) {
        final v = env[k];
        if (v != null && v.trim().isNotEmpty) {
          final cleaned = _cleanHostPort(v);
          if (cleaned != null) return cleaned;
        }
      }
      return null;
    }

    var http = pick(const ['HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy']);
    var https = pick(const ['HTTPS_PROXY', 'https_proxy', 'ALL_PROXY', 'all_proxy']);
    https ??= http;
    http ??= https;

    final noProxy = env['NO_PROXY'] ?? env['no_proxy'] ?? '';
    final bypass = noProxy
        .split(RegExp(r'[,;]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    return SystemProxyConfig(
      enabled: http != null || https != null,
      httpProxy: http,
      httpsProxy: https,
      bypassRules: bypass,
    );
  }

  static String? _cleanHostPort(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.contains('://')) {
      final parsed = Uri.tryParse(s);
      if (parsed != null && parsed.host.isNotEmpty) {
        return parsed.hasPort ? '${parsed.host}:${parsed.port}' : parsed.host;
      }
    }
    s = s.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final slashIdx = s.indexOf('/');
    if (slashIdx >= 0) s = s.substring(0, slashIdx);
    s = s.trim();
    return s.isEmpty ? null : s;
  }

  /// 为 `dart:io` `HttpClient.findProxy` 生成指令（支持 `http`/`https`/`ws`/`wss`）。
  String findProxyDirective(Uri uri) {
    if (!hasAnyProxy) return 'DIRECT';
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty || _isBypassed(host)) return 'DIRECT';

    final scheme = uri.scheme.toLowerCase();
    final isSecure = scheme == 'https' || scheme == 'wss';
    final proxy = isSecure ? (httpsProxy ?? httpProxy) : (httpProxy ?? httpsProxy);
    if (proxy == null || proxy.isEmpty) return 'DIRECT';
    return 'PROXY $proxy; DIRECT';
  }

  bool _isBypassed(String host) {
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return true;
    }
    for (final rawRule in bypassRules) {
      final rule = rawRule.trim().toLowerCase();
      if (rule.isEmpty) continue;
      if (rule == '<local>') {
        if (!host.contains('.')) return true;
        continue;
      }
      if (rule == host) return true;
      if (rule.startsWith('*.') && host.endsWith(rule.substring(1))) {
        return true;
      }
      if (rule.endsWith('*') &&
          host.startsWith(rule.substring(0, rule.length - 1))) {
        return true;
      }
      final escaped = RegExp.escape(rule)
          .replaceAll(r'\*', '.*')
          .replaceAll(r'\?', '.');
      if (RegExp('^$escaped\$').hasMatch(host)) return true;
    }
    return false;
  }
}

typedef SystemProxyInvoke = Future<dynamic> Function(String method);

/// 跨平台系统代理探测与全局开关管理器（Windows 注册表 + iOS CFNetwork + 环境变量兜底）。
class SystemProxyResolver {
  SystemProxyResolver._({SystemProxyInvoke? invoker})
      : _invoker = invoker ?? _defaultInvoke;

  @visibleForTesting
  factory SystemProxyResolver.forTesting({SystemProxyInvoke? invoker}) =>
      SystemProxyResolver._(invoker: invoker);

  static final SystemProxyResolver instance = SystemProxyResolver._();

  static const String prefKey = 'network.useSystemProxy';
  static const MethodChannel _channel = MethodChannel('zhiming/system_proxy');
  static const Duration _cacheTtl = Duration(seconds: 5);

  static Future<dynamic> _defaultInvoke(String method) =>
      _channel.invokeMethod<dynamic>(method);

  final SystemProxyInvoke _invoker;
  bool _followSystemProxy = true;
  bool _prefsLoaded = false;
  SystemProxyConfig _cached = SystemProxyConfig.direct;
  DateTime? _lastFetchedAt;
  Future<SystemProxyConfig>? _inflight;

  bool get followSystemProxy => _followSystemProxy;
  SystemProxyConfig get currentConfig => _cached;

  Future<bool> loadPreference() async {
    if (_prefsLoaded) return _followSystemProxy;
    try {
      final prefs = await SharedPreferences.getInstance();
      _followSystemProxy = prefs.getBool(prefKey) ?? true;
    } catch (_) {}
    _prefsLoaded = true;
    return _followSystemProxy;
  }

  Future<void> setFollowSystemProxy(bool enabled) async {
    _followSystemProxy = enabled;
    _prefsLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {}
    if (!enabled) {
      _cached = SystemProxyConfig.direct;
      _lastFetchedAt = DateTime.now();
    } else {
      await refresh(force: true);
    }
  }

  /// 刷新系统代理设置（带 5s TTL 缓存，避免高频请求重复读取注册表）。
  Future<SystemProxyConfig> refresh({bool force = false}) async {
    await loadPreference();
    if (!_followSystemProxy) {
      _cached = SystemProxyConfig.direct;
      _lastFetchedAt = DateTime.now();
      return _cached;
    }
    final now = DateTime.now();
    if (!force &&
        _lastFetchedAt != null &&
        now.difference(_lastFetchedAt!) < _cacheTtl) {
      return _cached;
    }
    final ongoing = _inflight;
    if (ongoing != null && !force) return ongoing;

    final future = _fetchNativeOrEnv();
    _inflight = future;
    try {
      final resolved = await future;
      _cached = resolved;
      _lastFetchedAt = DateTime.now();
      return resolved;
    } finally {
      if (identical(_inflight, future)) _inflight = null;
    }
  }

  Future<SystemProxyConfig> _fetchNativeOrEnv() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      try {
        final raw = await _invoker('getSystemProxy');
        if (raw is Map) {
          if (defaultTargetPlatform == TargetPlatform.windows) {
            final cfg = SystemProxyConfig.fromWindowsRegistry(
              enabled: raw['enabled'] == true,
              proxyServer: raw['proxyServer']?.toString() ?? '',
              proxyOverride: raw['proxyOverride']?.toString() ?? '',
              pacUrl: raw['pacUrl']?.toString() ?? '',
            );
            if (cfg.hasAnyProxy) return cfg;
            final envCfg = SystemProxyConfig.fromEnvironment(
              Platform.environment,
            );
            return envCfg.hasAnyProxy ? envCfg : cfg;
          } else {
            final cfg = SystemProxyConfig.fromIosSettings(raw);
            if (cfg.hasAnyProxy) return cfg;
          }
        }
      } on MissingPluginException {
        // 测试或未注册原生通道时安全回退环境变量
      } catch (_) {}
    }
    return SystemProxyConfig.fromEnvironment(Platform.environment);
  }

  String findProxyForUri(Uri uri) {
    if (!_followSystemProxy) return 'DIRECT';
    return _cached.findProxyDirective(uri);
  }
}

/// 全局 `HttpOverrides`：确保默认 `HttpClient` / `WebView` 辅助下载等均自动走系统代理。
class ZhiMingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = SystemProxyResolver.instance.findProxyForUri;
    return client;
  }
}

class SystemProxyEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    _load();
    return SystemProxyResolver.instance.followSystemProxy;
  }

  Future<void> _load() async {
    final val = await SystemProxyResolver.instance.loadPreference();
    state = val;
    if (val) {
      unawaited(SystemProxyResolver.instance.refresh(force: true));
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await SystemProxyResolver.instance.setFollowSystemProxy(enabled);
  }
}

final systemProxyEnabledProvider =
    NotifierProvider<SystemProxyEnabledNotifier, bool>(
      SystemProxyEnabledNotifier.new,
    );
