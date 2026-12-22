import 'dart:convert';

import '../../../model/feed_item.dart';
import '../../../model/source_capabilities.dart';
import '../../booru_metadata.dart';
import '../../custom_booru_source.dart';
import '../../feed_source.dart';
import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';
import '../network/plugin_transport.dart';
import '../normalize/plugin_row.dart';

const pluginPageSize = 25;

RuleResult parseBooruPlugin(
    SourceManifest manifest, PluginResponse response, String? cursor) {
  final type = manifest.template!;
  final decoded = _booruJson(response);
  final raw = _posts(type, decoded);
  if (raw == null || raw.length > 100) {
    throw const PluginDocumentError('Booru 作品列表结构异常。');
  }
  final config = CustomSourceConfig(
      id: manifest.id,
      name: manifest.name,
      type: type,
      host: manifest.base.host);
  final tagged = type == CustomSourceType.moebooru
      ? decodeMoebooruPosts(decoded)?.tagTypes
      : null;
  final rows = <PluginRow>[];
  for (final object in raw) {
    if (object is! Map<String, dynamic>) {
      rows.add(PluginRow({}));
      continue;
    }
    final id = pluginText(object['id'], max: 64);
    final tagFields = [
      if (type == CustomSourceType.danbooru)
        for (final key in const [
          'tag_string',
          'tag_string_general',
          'tag_string_character',
          'tag_string_copyright',
          'tag_string_artist',
          'tag_string_meta',
          'tags',
        ])
          if (object[key] != null) object[key],
      if (type != CustomSourceType.danbooru) object['tags'],
    ];
    final rating = pluginRating(object['rating']);
    final parsed = (switch (type) {
      CustomSourceType.moebooru => parseCustomMoebooruPosts([object],
          config: config, tagTypes: tagged ?? const {}),
      CustomSourceType.danbooru =>
        parseCustomDanbooruPosts([object], config: config),
      CustomSourceType.gelbooru =>
        parseCustomGelbooruPosts([object], config: config),
    })
        .firstOrNull;
    if (parsed != null &&
        (parsed.kind == MediaKind.video) !=
            (manifest.mediaKind == SourcePluginMediaKind.video)) {
      continue;
    }
    final fieldsValid =
        tagFields.isNotEmpty && tagFields.every((value) => value is String);
    final parsedTags = fieldsValid
        ? parsePluginTags(tagFields.join(' '), whitespaceSeparated: true)
        : null;
    final blockedTagEvidence = <String>{
      ...?parsedTags?.blockedEvidence,
      if (!fieldsValid) ...[
        if (tagFields.any((value) => value is String))
          ...parsePluginTags(
            tagFields.whereType<String>().join(' '),
            whitespaceSeparated: true,
          ).blockedEvidence,
        for (final value in tagFields)
          if (value is! String)
            ...parsePluginTags(value, whitespaceSeparated: true)
                .blockedEvidence,
      ],
    };
    final downloadAllowed = object['is_banned'] != true &&
        object['is_deleted'] != true &&
        object['is_flagged'] != true &&
        object['downloadable'] != false &&
        object['can_download'] != false;
    rows.add(PluginRow(
      {
        'id': id,
        'tags': parsedTags?.tags,
        'rating': object['rating'],
        if (parsed != null) ...{
          'media': parsed.mediaUrl,
          if (parsed.thumbnailUrl != null) 'preview': parsed.thumbnailUrl,
          'page': parsed.pageUrl,
          'title': parsed.title,
          'creator': parsed.displayAuthorName,
          'origin': parsed.originSourceUrl,
          'publishedAt': parsed.hasVerifiedPublishedAt
              ? parsed.publishedAt.toIso8601String()
              : null,
          'width': parsed.width,
          'height': parsed.height,
        },
      },
      trustedBooruRating: rating == null ? null : parsed?.rating,
      hasVerifiedOriginal: parsed?.hasVerifiedOriginal ?? false,
      blockedTagEvidence: List.unmodifiable(blockedTagEvidence),
      downloadLinks: [
        if (downloadAllowed) object['file_url'],
      ],
    ));
  }
  final first = type == CustomSourceType.gelbooru ? 0 : 1;
  return RuleResult(rows,
      next: raw.length < pluginPageSize
          ? null
          : '${(int.tryParse(cursor ?? '') ?? first) + 1}');
}

Object? _booruJson(PluginResponse response) {
  try {
    final body = decodePluginText(response).trim();
    if (body.isEmpty) return null;
    if (body.startsWith('<')) {
      throw const PluginDocumentError('站点返回了登录、验证或网页，而非 API 数据。',
          failureKind: FeedFailureKind.accessDenied);
    }
    return jsonDecode(body);
  } on FormatException {
    throw const PluginDocumentError('Booru 响应不是有效 JSON。');
  }
}

List<Object?>? _posts(CustomSourceType type, Object? decoded) {
  if (type == CustomSourceType.moebooru) {
    return decodeMoebooruPosts(decoded)?.posts;
  }
  if (type == CustomSourceType.danbooru) {
    return decoded is List ? decoded : null;
  }
  if (decoded is List) return decoded;
  if (decoded is! Map) return null;
  if (decoded['post'] is List) return decoded['post'] as List;
  if (decoded['@attributes'] case final Map info
      when decoded['post'] == null &&
          (info['count'] == 0 || info['count'] == '0')) {
    return const [];
  }
  return null;
}

Future<SourceManifest> probeBooruPlugin(
  String input, {
  required PluginCancellation token,
  PluginTransportFactory transport = PinnedPluginTransport.new,
}) async {
  final address = input.trim();
  final uri =
      pluginHttpsUri(address.contains('://') ? address : 'https://$address');
  if (uri == null || uri.hasQuery || (uri.path.isNotEmpty && uri.path != '/')) {
    throw const SourceManifestProblem('地址', '请输入站点根地址，仅支持公开 HTTPS。');
  }
  final preset = customSourcePresets
      .where((preset) => preset.host == uri.host)
      .firstOrNull;
  final types = preset == null ? CustomSourceType.values : [preset.type];
  final matches = <SourceManifest>[];
  var empty = false;
  var timeout = false;
  for (final type in types) {
    token.check();
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id':
          'local.site.${uri.host.split('.').reversed.map((part) => RegExp(r'^[a-z]').hasMatch(part) ? part : 'a$part').join('.')}',
      'name': preset?.name ?? uri.host,
      'version': '1.0.0',
      'type': 'booru',
      'template': type.name,
      'baseUrl': 'https://${uri.host}',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse', 'search', 'bookmark']
        },
      ],
    })));
    try {
      final response = await transport(manifest.descriptor).fetch(
        PluginRequest(
            buildCustomBooruRequest(host: uri.host, type: type, limit: 1),
            PluginRequestKind.document),
        token,
      );
      token.check();
      final rows = _posts(type, _booruJson(response));
      if (rows?.isEmpty == true) empty = true;
      final first = rows?.firstOrNull;
      bool has(String key) => first is Map && first[key] != null;
      final signature = switch (type) {
        CustomSourceType.moebooru => has('sample_url') && has('tags'),
        CustomSourceType.danbooru =>
          has('tag_string') && (has('file_url') || has('large_file_url')),
        CustomSourceType.gelbooru => has('tags') &&
            (has('file_url') || (has('directory') && has('image'))),
      };
      if (has('id') && has('rating') && signature) matches.add(manifest);
    } on FeedSourceException catch (error) {
      if (error.httpStatus == 401 ||
          error.httpStatus == 403 ||
          error.httpStatus == 429) {
        rethrow;
      }
      if (error.kind == FeedFailureKind.accessDenied &&
          error.httpStatus == null) {
        rethrow;
      }
      if (error.kind == FeedFailureKind.timeout) timeout = true;
    }
  }
  if (matches.length == 1) return matches.single;
  throw SourceManifestProblem(
    '地址',
    matches.isNotEmpty
        ? '多个协议结构吻合，请从文件明确指定模板。'
        : empty
            ? '站点返回空列表，无法验证协议。'
            : timeout
                ? '探测超时，未安装。可改用来源文件。'
                : '未识别支持的 Booru 协议，请提供 .hakosource 规则。',
  );
}
