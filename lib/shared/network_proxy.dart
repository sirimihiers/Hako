import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 一条 HTTP 代理地址（只支持 HTTP CONNECT 隧道，够 Clash / Surge 之类的本地代理用）。
class NetworkProxy {
  const NetworkProxy({required this.host, required this.port});

  final String host;
  final int port;

  String get authority => '$host:$port';

  /// 解析 `127.0.0.1:7890`、`http://127.0.0.1:7890` 这类输入。
  static NetworkProxy? tryParse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (text.contains('://')) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.host.isEmpty) return null;
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      return _validated(uri.host, port);
    }
    final idx = text.lastIndexOf(':');
    if (idx <= 0) return null;
    final host = text.substring(0, idx).trim();
    final port = int.tryParse(text.substring(idx + 1).trim());
    if (port == null) return null;
    return _validated(host, port);
  }

  static NetworkProxy? _validated(String host, int port) {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty ||
        cleanHost.contains(RegExp(r'\s')) ||
        cleanHost.contains('/') ||
        port <= 0 ||
        port > 65535) {
      return null;
    }
    return NetworkProxy(host: cleanHost, port: port);
  }

  Map<String, Object?> toJson() => {'host': host, 'port': port};

  static NetworkProxy? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final host = raw['host']?.toString().trim() ?? '';
    final rawPort = raw['port'];
    final port = rawPort is int ? rawPort : int.tryParse('$rawPort');
    if (port == null) return null;
    return _validated(host, port);
  }

  @override
  bool operator ==(Object other) =>
      other is NetworkProxy && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => authority;
}

/// 全局 HttpOverrides：把所有 `dart:io` HttpClient（http 包、Image.network、
/// 图片下载保存）都接到同一个 HTTP 代理上，避免 Dart 层无视系统代理裸连 Pixiv。
class HakoHttpOverrides extends HttpOverrides {
  HakoHttpOverrides({this.proxy});

  final NetworkProxy? proxy;

  /// 返回给 HttpClient.findProxy 的代理串；没有代理时为 DIRECT。
  ///
  /// 回环地址永远直连：系统代理的旁路列表（如 Clash 的 `127.*`）不会自动
  /// 传给 Dart，若把 127.0.0.1 也交给代理，本地调试服务会被代理拒绝（502）。
  String findProxyFor(Uri uri) {
    final active = proxy;
    if (active == null || _isLoopbackHost(uri.host)) return 'DIRECT';
    return 'PROXY ${active.host}:${active.port}';
  }

  static bool _isLoopbackHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost' || lower == '::1') return true;
    final parts = lower.split('.');
    return parts.length == 4 &&
        parts[0] == '127' &&
        parts.every((part) => int.tryParse(part) != null);
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = findProxyFor;
    return client;
  }
}

/// 原生侧读取系统 HTTP 代理的通道（Android ConnectivityManager / iOS CFNetwork）。
const MethodChannel networkProxyChannel = MethodChannel('hako/network_proxy');

/// 读取手机系统里配置的 HTTP 代理；没有或平台未实现时返回 null。
Future<NetworkProxy?> readSystemProxy({
  MethodChannel channel = networkProxyChannel,
}) async {
  try {
    final raw = await channel.invokeMethod<Object?>('getProxy');
    if (raw is Map) {
      final host = raw['host']?.toString().trim() ?? '';
      final rawPort = raw['port'];
      final port = rawPort is int ? rawPort : int.tryParse('$rawPort');
      if (host.isNotEmpty && port != null) {
        return NetworkProxy._validated(host, port);
      }
    }
  } on MissingPluginException {
    // 单元测试或桌面端没有注册原生通道，按没有代理处理。
  } on PlatformException {
    // 系统读取失败时按没有代理处理。
  }
  return null;
}

/// 持久化用户手动填写的 HTTP 代理（优先级高于系统代理）。
class NetworkProxyStore extends ChangeNotifier {
  NetworkProxyStore({
    NetworkProxy? initial,
    Future<File> Function()? resolveFile,
  })  : _manual = initial,
        _resolveFile = resolveFile;

  /// 纯内存模式（用于单元测试或临时状态）。
  NetworkProxyStore.memory({NetworkProxy? initial})
      : _manual = initial,
        _resolveFile = null;

  NetworkProxy? _manual;
  final Future<File> Function()? _resolveFile;
  bool _loaded = false;

  NetworkProxy? get manualProxy => _manual;
  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final resolver = _resolveFile;
    if (resolver == null) return;
    try {
      final file = await resolver();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      final parsed =
          decoded is Map ? NetworkProxy.tryFromJson(decoded['proxy']) : null;
      if (parsed != null) {
        _manual = parsed;
        notifyListeners();
      }
    } catch (_) {
      // 配置文件损坏或无法读取时回退「跟随系统」。
    }
  }

  Future<void> setManualProxy(NetworkProxy? proxy) async {
    if (_manual == proxy) return;
    _manual = proxy;
    notifyListeners();
    final resolver = _resolveFile;
    if (resolver == null) return;
    try {
      final file = await resolver();
      await file.parent.create(recursive: true);
      // 先写临时文件再原子改名：写入中途被杀掉时不会留下半截 JSON。
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(
        jsonEncode({'proxy': proxy?.toJson()}),
        flush: true,
      );
      try {
        await temp.rename(file.path);
      } on FileSystemException {
        // Windows 不允许 rename 覆盖已存在的文件。
        if (await file.exists()) await file.delete();
        await temp.rename(file.path);
      }
    } catch (_) {
      // 忽略写入异常，内存状态仍生效。
    }
  }
}

NetworkProxyStore createDefaultNetworkProxyStore() {
  return NetworkProxyStore(
    resolveFile: () async {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'network_proxy.json'));
    },
  );
}

/// App 启动时读取手动代理与系统代理，并安装全局 [HttpOverrides]。
class NetworkProxyRuntime {
  NetworkProxyRuntime._();

  static final NetworkProxyStore store = createDefaultNetworkProxyStore();
  static NetworkProxy? systemProxy;

  /// 手动代理优先，其次系统代理。
  static NetworkProxy? get activeProxy => store.manualProxy ?? systemProxy;

  static Future<void> initialize() async {
    await store.load();
    systemProxy = await readSystemProxy();
    apply();
  }

  /// 安装（或更新）全局 HttpOverrides。没有代理时也安装空覆写，保证
  /// 从「手动代理」切回「跟随系统」后旧的 findProxy 不会残留。
  static void apply() {
    HttpOverrides.global = HakoHttpOverrides(proxy: activeProxy);
  }

  static Future<void> setManualProxy(NetworkProxy? proxy) async {
    await store.setManualProxy(proxy);
    if (proxy == null) {
      systemProxy = await readSystemProxy();
    }
    apply();
  }
}
