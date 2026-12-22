import 'dart:convert';
import 'dart:io';

import 'package:hako/features/discover/data/content_policy.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';
import 'package:hako/features/discover/data/plugins/plugin_feed_source.dart';
import 'package:hako/features/discover/source_request_queue.dart';

import 'parsers.dart';
import 'workspace.dart';

/// No network fallback, including on missing fixture or unexpected detail lookup.
final class _Replay implements PluginTransport {
  _Replay(Site site, Json spec, File? input)
      : body = readBounded(
            input ?? site.fixture(spec['file']), pluginDocumentLimit),
        detail = spec.containsKey('detailFile')
            ? readBounded(site.fixture(spec['detailFile']), pluginDocumentLimit)
            : null;

  final List<int> body;
  final List<int>? detail;
  final requests = <Uri>[];

  @override
  Future<PluginResponse> fetch(
      PluginRequest request, PluginCancellation token) async {
    token.check();
    if (request.kind != PluginRequestKind.document || requests.length > 1) {
      throw StateError('出现未声明的请求。');
    }
    requests.add(request.uri);
    final data = requests.length == 1 ? body : detail;
    if (data == null) throw StateError('没有对应的详情样本。');
    return PluginResponse(request.uri, 200, data);
  }

  void verify(Uri base, Json spec) {
    for (final (i, field) in ['request', 'detailRequest'].indexed) {
      final path = spec[field] as String?;
      if (path != null &&
          (i >= requests.length || requests[i] != base.resolve(path))) {
        throw KitProblem('$field 与实际请求不符。');
      }
    }
  }
}

Future<Json> replay(Site site, Json spec, {File? input}) async {
  try {
    final manifest = site.manifest;
    if (manifest == null) {
      final uri = Uri.https('fixture.example', '/')
          .resolve(spec['request'] as String? ?? '/');
      final parser = parsers[site.parser]!;
      final data =
          readBounded(input ?? site.fixture(spec['file']), pluginDocumentLimit);
      final result = parser(PluginResponse(uri, 200, data));
      return {
        'items': [
          for (final row in result.rows)
            if (_allowed(row)) {'media': null, ...row.values},
        ],
        'next': result.next,
      };
    }
    final channels = manifest.descriptor.channels;
    final name = spec['channel'] ?? channels.singleOrNull?.id;
    final channel = channels.where((entry) => entry.id == name).firstOrNull;
    if (channel == null) throw const KitProblem('请指定清单中的 channel。');
    final transport = _Replay(site, spec, input);
    final runtime =
        PluginRuntime(manifest, SourceRequestQueue(), (_) => transport);
    final query = spec['query'] as String? ?? '';
    final source =
        PluginFeedSource(runtime, channel, PluginQuery(remote: query));
    try {
      if (query.isNotEmpty && !source.capabilities.supportsRemoteTagSearch) {
        throw const KitProblem('当前频道未启用搜索。');
      }
      final page = await source.fetchPage(cursor: spec['cursor'] as String?);
      final detail = spec.containsKey('detailFile');
      if (detail && page.items.length != 1) {
        throw const KitProblem('详情用例的列表应当只返回一件作品。');
      }
      final rows = <Json>[];
      for (final item in page.items) {
        final access = item.pluginAccess!;
        List<String>? images;
        if (detail) {
          if (source.capabilities.supportsVideoMedia) {
            await access.verifyVideoDownload();
          } else {
            images = [
              for (final handle in await access.gallery(() => true))
                access.originalImageUrl(handle)!,
            ];
          }
        }
        rows.add({
          'id': utf8.decode(
              base64Url.decode(base64Url.normalize(item.id.split(':').last))),
          'title': item.title,
          'creator': item.authorName,
          'tags': item.tags,
          'rating': item.rating.name,
          'kind': item.kind.name,
          'page': item.pageUrl,
          'media': access.reusableMediaUrl,
          'preview': access.reusablePreviewUrl,
          'width': item.width,
          'height': item.height,
          'publishedAt': item.hasVerifiedPublishedAt
              ? item.publishedAt.toIso8601String()
              : null,
          'save': access.canSaveLocally,
          if (images != null) 'images': images,
          if (detail) 'detailTags': access.detailTags,
        });
      }
      if ((detail || spec.containsKey('detailRequest')) &&
          transport.requests.length != 2) {
        throw const KitProblem('未触发预期的详情请求，请检查 detail 能力。');
      }
      return {
        'items': rows,
        'next': page.nextCursor,
        'incomplete': page.availability == FeedAvailability.incomplete ||
            page.partialFailure != null,
      };
    } finally {
      source.dispose();
      runtime.dispose();
      transport.verify(manifest.base, spec);
    }
  } on FeedSourceException catch (e) {
    return {'failure': e.kind.name};
  } on FormatException {
    return {'failure': 'parseError'};
  }
}

bool _allowed(PluginRow row) {
  final tags = pluginTags(row.values['tags']);
  if (tags == null ||
      pluginText(row.values['id']) == null ||
      pluginRating(row.values['rating']) == null) {
    throw const PluginDocumentError('解析器缺少身份、原始标签或分级。');
  }
  return !tags.any((tag) =>
      ContentRules.isBlockedTag(tag) ||
      ContentRules.isBlockedTag(ContentRules.normalizeBlockTag(tag)));
}

/// Only print the mismatch location. Never echo captured text, URLs or tags.
void compareReplay(Json expected, Json actual) {
  if (actual.containsKey('failure') &&
      expected['failure'] != actual['failure']) {
    throw KitProblem('意外失败 ${actual["failure"]}。');
  }
  if (actual['incomplete'] == true && expected['incomplete'] != true) {
    throw const KitProblem('部分条目未通过检查，请核对 ID、分级、标签和媒体域。');
  }
  void compare(Object? want, Object? got, String path) {
    if (want is Map && got is Map) {
      for (final key in want.keys) {
        if (!got.containsKey(key)) throw KitProblem('$path 中有未返回的字段。');
        compare(want[key], got[key], '$path.$key');
      }
    } else if (want is List && got is List) {
      if (want.length != got.length) {
        throw KitProblem('$path 预期 ${want.length} 项，实际 ${got.length} 项。');
      }
      for (var i = 0; i < want.length; i++) {
        compare(want[i], got[i], '$path[$i]');
      }
    } else if (want != got) {
      throw KitProblem('$path 不匹配。');
    }
  }

  compare(expected, actual, 'expect');
}
