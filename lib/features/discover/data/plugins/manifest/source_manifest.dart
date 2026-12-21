import 'dart:convert';

import '../../../../video/video_link.dart';
import '../../../model/source_capabilities.dart';
import '../../custom_booru_source.dart' show CustomSourceType;
import '../contracts/source_contract.dart';

const maxSourceFileBytes = 128 * 1024;
const pluginSubscriptionId = 'default';

final _key = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');
final _fieldPath = RegExp(r'^[A-Za-z0-9_-]+(?:\.(?:[A-Za-z0-9_-]+|\*)){0,7}$');
final _css = RegExp(
    r'^[.#A-Za-z0-9_-]+(?:[ >]+[.#A-Za-z0-9_-]+){0,3}(?:@[a-z][a-z0-9_-]{0,24})?$');
final _id = RegExp(r'^[a-z][a-z0-9-]*(?:\.[a-z][a-z0-9-]*){1,5}$');
final _version =
    RegExp(r'^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})$');
final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _unsafe = RegExp(r'[\x00-\x1f\x7f\\\u202a-\u202e\u2066-\u2069]');
final _queryCredential = RegExp(
    r'(?:auth|token|secret|credential|password|session|cookie|api[-_]?key|signature|client[-_]?id)',
    caseSensitive: false);

bool isPluginPublicHost(String host) {
  final labels = host.split('.');
  return host.length <= 253 &&
      labels.length > 1 &&
      labels.every(_hostLabel.hasMatch) &&
      !isStreamingOnlySite(Uri.https(host, '/')) &&
      RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(labels.last) &&
      !const {
        'localhost',
        'local',
        'lan',
        'internal',
        'intranet',
        'home',
        'corp',
        'arpa',
        'onion',
        'test',
        'invalid',
      }.contains(labels.last);
}

/// Validates raw authority before Uri can normalize escapes/numeric hosts.
Uri? pluginHttpsUri(String value) {
  if (value.length > 2048 || _unsafe.hasMatch(value)) return null;
  if (!RegExp(r'^https://[A-Za-z0-9.-]+(?::443)?(?:/|\?|$)').hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.hasFragment || !isPluginPublicHost(uri.host)) {
    return null;
  }
  return uri;
}

final class SourceManifestProblem implements Exception {
  const SourceManifestProblem(this.field, this.message);
  final String field;
  final String message;
  @override
  String toString() => '$field：$message';
}

Never _bad(String field, String text) =>
    throw SourceManifestProblem(field, text);

Map<String, Object?> _object(Object? value, String field) {
  if (value is! Map<String, Object?>) _bad(field, '应为对象');
  return value;
}

String _text(Object? value, String field, {int max = 128}) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > max ||
      _unsafe.hasMatch(value)) {
    _bad(field, '无效文本');
  }
  return value.trim();
}

void _only(Map<String, Object?> map, Set<String> fields, String path) {
  if (map.keys.any((key) => !fields.contains(key))) {
    _bad(path, '包含不支持的字段');
  }
}

List<Object?> _list(Object? value, String field, int max) {
  if (value is! List<Object?> || value.length > max) {
    _bad(field, '无效列表或超过数量限制');
  }
  return value;
}

/// jsonDecode otherwise silently accepts duplicate object keys.
Map<String, Object?> decodeSourceObject(List<int> bytes) {
  if (bytes.length > maxSourceFileBytes) _bad('file', '超过 128 KiB');
  try {
    final raw = utf8.decode(bytes);
    final depth = <Set<String>?>[];
    final tokens = RegExp(r'"(?:[^"\\]|\\[\s\S])*"|[{}\[\]]');
    var count = 0;
    for (final token in tokens.allMatches(raw)) {
      final value = token.group(0)!;
      if (++count > 4096) _bad('file', '字段太多');
      if (value == '{' || value == '[') {
        depth.add(value == '{' ? <String>{} : null);
        if (depth.length > 12) _bad('file', '结构过深');
      } else if (value == '}' || value == ']') {
        if (depth.isEmpty) _bad('file', 'JSON 结构异常');
        depth.removeLast();
      } else if (depth.isNotEmpty && depth.last != null) {
        var position = token.end;
        while (position < raw.length &&
            const [9, 10, 13, 32].contains(raw.codeUnitAt(position))) {
          position++;
        }
        if (position < raw.length &&
            raw.codeUnitAt(position) == 58 &&
            !depth.last!.add(jsonDecode(value) as String)) {
          _bad('file', 'JSON 存在重复字段');
        }
      }
    }
    return _object(jsonDecode(raw), 'file');
  } on FormatException {
    _bad('file', '需要 UTF-8 JSON 对象');
  }
}

enum RulePagination {
  none(SourcePaginationMode.none),
  page(SourcePaginationMode.pageNumber),
  offset(SourcePaginationMode.offset),
  cursor(SourcePaginationMode.cursor),
  link(SourcePaginationMode.cursor);

  const RulePagination(this.mode);
  final SourcePaginationMode mode;
}

class SourceRules {
  const SourceRules({
    required this.browse,
    required this.items,
    required this.fields,
    required this.pagination,
    this.search,
    this.detail,
    this.detailFields,
    this.next,
    this.empty,
  });

  final String browse;
  final String? search;
  final String? detail;
  final String items;
  final Map<String, String> fields;
  final Map<String, String>? detailFields;
  final RulePagination pagination;
  final String? next;
  final String? empty;

  static const _fields = {
    'id',
    'media',
    'images',
    'preview',
    'page',
    'title',
    'creator',
    'tags',
    'rating',
    'publishedAt',
    'width',
    'height',
    'origin',
  };

  factory SourceRules.parse(Object? value, {required bool html}) {
    final object = _object(value, 'rules');
    _only(
        object,
        {
          'browse',
          'search',
          'detail',
          'items',
          'fields',
          'detailFields',
          'pagination',
          'next',
          'empty',
        },
        'rules');
    String selector(Object? value, String key, {bool element = false}) {
      final s = _text(value, key, max: 96);
      if (!(html ? _css.hasMatch(s) : s == '\$' || _fieldPath.hasMatch(s)) ||
          (html && element && s.contains('@'))) {
        _bad(key, '只支持有限字段路径或静态 CSS');
      }
      return s;
    }

    Map<String, String> mapping(Object? value, String path) {
      final map = _object(value, path);
      _only(map, _fields, path);
      if (!map.keys.toSet().containsAll({'id', 'tags', 'rating'}) ||
          !(map.containsKey('media') || map.containsKey('images'))) {
        _bad(path, '需要 ID、媒体、原文标签与分级字段');
      }
      return Map.unmodifiable({
        for (final entry in map.entries)
          entry.key: selector(entry.value, '$path.${entry.key}'),
      });
    }

    String endpoint(Object? value, String field, Set<String> variables) {
      final s = _text(value, field, max: 512);
      if (!s.startsWith('/') || s.startsWith('//') || s.contains('#')) {
        _bad(field, '仅允许同站绝对路径');
      }
      final tokens = RegExp(r'\{([a-z]+)\}');
      for (final token in tokens.allMatches(s)) {
        if (!variables.contains(token[1])) _bad(field, '未知占位符');
      }
      final sample = s.replaceAll(tokens, 'placeholder');
      if (sample.contains(RegExp(r'[{}%]')) ||
          sample.split('?').length > 2 ||
          Uri.tryParse(sample)
                  ?.queryParametersAll
                  .keys
                  .any(_queryCredential.hasMatch) !=
              false) {
        _bad(field, '路径或查询参数不允许');
      }
      return s;
    }

    final pagination =
        RulePagination.values.asNameMap()[object['pagination'] ?? 'none'];
    if (pagination == null) _bad('rules.pagination', '不支持的分页模式');
    if (pagination == RulePagination.link && !html) {
      _bad('rules.pagination', '仅静态 HTML 支持下一页链接');
    }
    const variables = {'query', 'page', 'offset', 'cursor', 'limit'};
    final browse = endpoint(object['browse'], 'rules.browse', variables);
    final search = object.containsKey('search')
        ? endpoint(object['search'], 'rules.search', variables)
        : null;
    if (search != null && !search.contains('{query}')) {
      _bad('rules.search', '须包含 {query}');
    }
    if (browse.contains('{query}')) _bad('rules.browse', '浏览不能依赖查询词');
    final detail = object.containsKey('detail')
        ? endpoint(object['detail'], 'rules.detail', {'id'})
        : null;
    if ((detail == null) != !object.containsKey('detailFields') ||
        (detail != null && !detail.contains('{id}'))) {
      _bad('rules.detail', '需要 {id} 和详情字段');
    }
    final next = object.containsKey('next')
        ? selector(object['next'], 'rules.next')
        : null;
    if ((pagination == RulePagination.link ||
            pagination == RulePagination.cursor) &&
        next == null) {
      _bad('rules.next', '该分页需要下一页字段');
    }
    final placeholder = switch (pagination) {
      RulePagination.page => '{page}',
      RulePagination.offset => '{offset}',
      RulePagination.cursor => '{cursor}',
      _ => null,
    };
    if (placeholder != null &&
        !(browse.contains(placeholder) &&
            (search?.contains(placeholder) ?? true))) {
      _bad('rules.pagination', '路径缺少分页占位符');
    }
    return SourceRules(
      browse: browse,
      search: search,
      detail: detail,
      items: selector(object['items'], 'rules.items', element: true),
      fields: mapping(object['fields'], 'rules.fields'),
      detailFields: detail == null
          ? null
          : mapping(object['detailFields'], 'rules.detailFields'),
      pagination: pagination,
      next: next,
      empty: object.containsKey('empty')
          ? selector(object['empty'], 'rules.empty', element: true)
          : null,
    );
  }
}

final class SourceManifest {
  const SourceManifest._({
    required this.descriptor,
    required this.name,
    required this.base,
    required this.canonical,
    required this.mediaKind,
    this.template,
    this.rules,
  });

  final SourceDescriptor descriptor;
  final String name;
  final Uri base;
  final String canonical;
  final SourcePluginMediaKind mediaKind;
  final CustomSourceType? template;
  final SourceRules? rules;
  String get id => descriptor.pluginId;
  String get version => descriptor.version;

  factory SourceManifest.fromBytes(List<int> bytes) {
    final json = decodeSourceObject(bytes);
    _only(
        json,
        {
          'schemaVersion',
          'id',
          'name',
          'version',
          'type',
          'template',
          'baseUrl',
          'media',
          'mediaHosts',
          'channels',
          'rules',
        },
        'file');
    if (json['schemaVersion'] is! int || json['schemaVersion'] != 1) {
      _bad('schemaVersion', '仅支持版本 1');
    }
    final id = _text(json['id'], 'id', max: 80);
    if (!_id.hasMatch(id) ||
        const {'hako', 'builtin', 'native'}.contains(id.split('.').first) ||
        id.startsWith('org.hako.') ||
        id.startsWith('dev.hako.')) {
      _bad('id', '需要非保留的反向域名 ID');
    }
    final name = _text(json['name'], 'name', max: 80);
    final version = _text(json['version'], 'version', max: 20);
    if (!_version.hasMatch(version)) _bad('version', '需要 x.y.z');
    final protocol = SourcePluginProtocol.values.asNameMap()[json['type']];
    if (protocol == null || protocol == SourcePluginProtocol.builtin) {
      _bad('type', '只支持 Booru、JSON 和静态 HTML 图源');
    }
    final base = pluginHttpsUri(_text(json['baseUrl'], 'baseUrl', max: 253));
    if (base == null ||
        (base.path.isNotEmpty && base.path != '/') ||
        base.hasQuery) {
      _bad('baseUrl', '需要公开 HTTPS 站点根地址');
    }
    final media = _list(json['media'], 'media', 1);
    final mediaKind = switch (media.singleOrNull) {
      'image' => SourcePluginMediaKind.image,
      'video' => SourcePluginMediaKind.video,
      _ => _bad('media', '仅支持 image 或 video'),
    };
    final mediaHosts = <String>{base.host};
    for (final host in _list(json['mediaHosts'] ?? [], 'mediaHosts', 6)) {
      final value = _text(host, 'mediaHosts', max: 253).toLowerCase();
      if (!isPluginPublicHost(value)) _bad('mediaHosts', '需要精确公开域名');
      mediaHosts.add(value);
    }
    final channels = <SourceChannel>[];
    final channelIds = <String>{};
    for (final raw in _list(json['channels'], 'channels', 8)) {
      final channel = _object(raw, 'channels');
      _only(channel, {'id', 'features'}, 'channels');
      final channelId = _text(channel['id'], 'channels.id', max: 32);
      if (!_key.hasMatch(channelId) || !channelIds.add(channelId)) {
        _bad('channels.id', '频道 ID 无效或重复');
      }
      final features = <SourcePluginFeature>{};
      for (final entry in _list(channel['features'], 'channels.features', 4)) {
        final feature = SourcePluginFeature.values.asNameMap()[entry];
        if (feature == null || !features.add(feature)) {
          _bad('channels.features', '能力不受支持或重复');
        }
      }
      if (!features.contains(SourcePluginFeature.browse)) {
        _bad('channels.features', '需包含浏览');
      }
      channels.add(SourceChannel(channelId, features));
    }
    if (channels.isEmpty) _bad('channels', '至少一个频道');
    final template = CustomSourceType.tryFromName(json['template']);
    final booru = protocol == SourcePluginProtocol.booru;
    if (booru
        ? template == null || json.containsKey('rules')
        : json.containsKey('template')) {
      _bad('template', '协议和模板不匹配');
    }
    final rules = booru
        ? null
        : SourceRules.parse(json['rules'],
            html: protocol == SourcePluginProtocol.html);
    for (final channel in channels) {
      if (!booru &&
          channel.features.contains(SourcePluginFeature.search) &&
          rules?.search == null) {
        _bad('channels.features', '缺少搜索规则');
      }
      if (channel.features.contains(SourcePluginFeature.detail) &&
          rules?.detail == null) {
        _bad('channels.features', '缺少详情规则');
      }
    }
    return SourceManifest._(
      descriptor: SourceDescriptor(
        pluginId: id,
        version: version,
        protocol: protocol,
        siteKey: base.host,
        requestHosts: [base.host],
        mediaHosts: mediaHosts,
        channels: channels,
      ),
      name: name,
      base: base,
      canonical: jsonEncode(_sorted(json)),
      mediaKind: mediaKind,
      template: template,
      rules: rules,
    );
  }

  static Object? _sorted(Object? value) {
    if (value is List) return value.map(_sorted).toList();
    if (value is! Map<String, Object?>) return value;
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _sorted(value[key])};
  }
}

int compareSourceVersion(String left, String right) {
  final a = left.split('.').map(int.parse).toList();
  final b = right.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    final result = a[i].compareTo(b[i]);
    if (result != 0) return result;
  }
  return 0;
}
