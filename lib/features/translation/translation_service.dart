import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../shared/incognito_preference.dart';
import '../../shared/media/translation_scope.dart';

abstract interface class TranslationService {
  Future<List<String>> translate({
    required Uri endpoint,
    required String target,
    required List<String> texts,
  });
}

bool validTranslationEndpoint(Uri? endpoint) =>
    endpoint != null &&
    endpoint.scheme == 'https' &&
    endpoint.host.isNotEmpty &&
    !endpoint.host.contains('%') &&
    endpoint.userInfo.isEmpty &&
    !endpoint.hasQuery &&
    !endpoint.hasFragment &&
    endpoint.port > 0 &&
    endpoint.port <= 65535;

/// 只支持用户配置的无密钥 LibreTranslate 兼容接口。每次使用独立客户端，
/// 不继承媒体请求头、会话或 Cookie，不跟随重定向转发正文。
class LibreTranslateService implements TranslationService {
  LibreTranslateService({this.createClient = http.Client.new});

  final http.Client Function() createClient;

  @override
  Future<List<String>> translate({
    required Uri endpoint,
    required String target,
    required List<String> texts,
  }) async {
    if (!validTranslationEndpoint(endpoint)) throw const FormatException();
    final client = createClient();
    try {
      final request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json; charset=utf-8'
        ..body = jsonEncode({
          'q': texts.length == 1 ? texts.single : texts,
          'source': 'auto',
          'target': target,
          'format': 'text',
        });
      final response =
          await client.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw const FormatException();
      final buffer = <int>[];
      await response.stream.forEach((bytes) {
        if (buffer.length + bytes.length > 1024 * 1024) {
          throw const FormatException();
        }
        buffer.addAll(bytes);
      }).timeout(const Duration(seconds: 15));
      final data = jsonDecode(utf8.decode(buffer));
      if (data is! Map) throw const FormatException();
      final translated = data['translatedText'];
      if (translated is String && texts.length == 1) return [translated];
      if (translated is List &&
          translated.length == texts.length &&
          translated.every((item) => item is String)) {
        return translated.cast<String>();
      }
      throw const FormatException();
    } on Exception {
      // 网络错误和格式错误可能含地址或响应片段，不向界面或日志透传。
      throw const FormatException('无法完成翻译');
    } finally {
      client.close();
    }
  }
}

class TranslationSettings extends DetailTranslationController {
  TranslationSettings({
    TranslationService? service,
    this.resolveFile,
    this.incognito,
  }) : _service = service ?? LibreTranslateService() {
    incognito?.addListener(_invalidate);
  }

  static final shared = TranslationSettings(
    incognito: IncognitoPreference.shared,
    resolveFile: () async => File(p.join(
      (await getApplicationSupportDirectory()).path,
      'translation.json',
    )),
  );

  final TranslationService _service;
  final Future<File> Function()? resolveFile;
  final IncognitoPreference? incognito;
  final _cache = <(Uri, String, String), String>{};
  Uri? _endpoint;
  bool _enabled = false;
  int _revision = 0;

  Uri? get endpoint => _endpoint;
  @override
  bool get enabled => _enabled;
  @override
  int get revision => _revision;

  @override
  void dispose() {
    incognito?.removeListener(_invalidate);
    _revision++;
    _cache.clear();
    super.dispose();
  }

  void _invalidate() {
    _revision++;
    _cache.clear();
    notifyListeners();
  }

  Future<void> load() async {
    final resolve = resolveFile;
    if (resolve == null) return;
    Uri? endpoint;
    var enabled = false;
    try {
      final file = await resolve();
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json
            case {'endpoint': final String url, 'enabled': final bool on}) {
          final candidate = Uri.tryParse(url);
          if (validTranslationEndpoint(candidate)) {
            endpoint = candidate;
            enabled = on;
          }
        }
      }
    } on Exception {
      // 损坏或无法读取时关闭，不使用默认第三方服务。
    }
    _apply(endpoint, enabled);
  }

  Future<void> configure(
      {required Uri? endpoint, required bool enabled}) async {
    if ((endpoint != null || enabled) && !validTranslationEndpoint(endpoint)) {
      throw const FormatException();
    }
    final resolve = resolveFile;
    if (resolve != null) {
      final file = await resolve();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
          jsonEncode({
            'endpoint': endpoint?.toString(),
            'enabled': enabled,
          }),
          flush: true);
      await tmp.rename(file.path);
    }
    _apply(endpoint, enabled);
  }

  void _apply(Uri? endpoint, bool enabled) {
    if (_endpoint == endpoint && _enabled == enabled) return;
    _endpoint = endpoint;
    _enabled = enabled;
    _invalidate();
  }

  @override
  Future<List<String>> translate(List<String> texts, String target) async {
    final endpoint = _endpoint;
    if (!enabled || endpoint == null || texts.isEmpty) {
      throw const FormatException();
    }
    final generation = _revision;
    final cacheable = incognito?.enabled != true;
    final found = <String, String>{};
    final missing = <String>{};
    for (final text in texts) {
      final cached = cacheable ? _cache[(endpoint, target, text)] : null;
      if (cached != null) {
        found[text] = cached;
      } else {
        missing.add(text);
      }
    }
    if (missing.isNotEmpty) {
      final request = missing.toList(growable: false);
      final results = await _service.translate(
        endpoint: endpoint,
        target: target,
        texts: request,
      );
      if (generation != _revision ||
          request.length != results.length ||
          results.any((text) => text.trim().isEmpty)) {
        throw const FormatException();
      }
      for (var i = 0; i < request.length; i++) {
        found[request[i]] = results[i];
        if (cacheable && request[i].length + results[i].length <= 8192) {
          _cache[(endpoint, target, request[i])] = results[i];
          if (_cache.length > 256) _cache.remove(_cache.keys.first);
        }
      }
    }
    return [for (final text in texts) found[text]!];
  }
}
