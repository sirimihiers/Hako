import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../../shared/reusable_links.dart';
import '../../model/feed_item.dart';
import '../../model/plugin_work_access.dart';
import '../../model/source_capabilities.dart';
import '../../source_request_queue.dart';
import '../booru_refresh_pager.dart';
import '../content_policy.dart';
import '../custom_booru_source.dart';
import '../feed_source.dart';
import 'contracts/source_contract.dart';
import 'html/html_rules.dart';
import 'json/json_rules.dart';
import 'manifest/source_manifest.dart';
import 'network/plugin_transport.dart';
import 'normalize/plugin_row.dart';
import 'templates/booru_template.dart';

/// One live lease per enabled manifest. Disable/upgrade/uninstall revokes
/// all page, detail and media work for this exact installation generation.
final class PluginRuntime {
  PluginRuntime(this.manifest, this.queue, PluginTransportFactory transport,
      {this.detailTagsAllowed})
      : _transport = transport(manifest.descriptor);

  final SourceManifest manifest;
  final SourceRequestQueue queue;
  final PluginTransport _transport;
  final bool Function(Iterable<String>)? detailTagsAllowed;
  final _active = <PluginCancellation>{};
  bool _enabled = true;
  bool get enabled => _enabled;
  String get siteKey => manifest.base.host.replaceFirst(RegExp(r'^www\.'), '');

  void dispose() {
    _enabled = false;
    for (final token in _active.toList()) {
      token.cancel();
    }
  }

  Future<PluginResponse> fetch(
      PluginRequest request, PluginCancellation token) async {
    if (!_enabled) throw const PluginCancelled();
    token.check();
    final hosts = request.kind == PluginRequestKind.image
        ? manifest.descriptor.mediaHosts
        : manifest.descriptor.requestHosts;
    if (pluginLink(request.uri.toString(), manifest.base, hosts) == null) {
      throw const PluginDocumentError('来源地址超出允许范围。');
    }
    _active.add(token);
    try {
      final response = await _transport.fetch(request, token);
      token.check();
      if (!_enabled ||
          pluginLink(response.uri.toString(), manifest.base, hosts) == null) {
        throw const PluginDocumentError('来源响应地址超出允许范围。');
      }
      if (response.status != 200) {
        throw FeedSourceException('来源返回 HTTP ${response.status}。',
            httpStatus: response.status);
      }
      return response;
    } finally {
      _active.remove(token);
    }
  }

  Future<PluginResponse> secondary(
      PluginRequest request, bool Function() needed) async {
    if (!_enabled || !needed()) throw const PluginCancelled();
    final token = PluginCancellation();
    final job = queue.schedule(
      siteKey,
      () {
        if (!needed()) throw const PluginCancelled();
        return fetch(request, token);
      },
      abort: token.cancel,
    );
    final abort = job.cancel;
    // Covers queued work as well as requests which are already in transport.
    final lease = PluginCancellation()..addAbort(abort);
    _active.add(lease);
    try {
      final response = await job.result;
      if (!_enabled || !needed()) throw const PluginCancelled();
      return response;
    } finally {
      _active.remove(lease);
    }
  }

  SourceCapabilities capabilitiesFor(SourceChannel channel) =>
      pluginCapabilities(
        channel: channel,
        mediaKind: manifest.mediaKind,
        pagination:
            manifest.rules?.pagination.mode ?? SourcePaginationMode.pageNumber,
        implementsSearch:
            manifest.template != null || manifest.rules?.search != null,
        implementsDetail: manifest.rules?.detail != null,
        // A reference-only bookmark is possible for fixed Booru decoding; a
        // user supplied mapping cannot certify that it reads all safety tags.
        allowsBookmark: manifest.template != null,
      );
}

final class PluginFeedSource extends FeedSource {
  PluginFeedSource(
    this.runtime,
    this.channel,
    this.query, {
    bool rotatePageOnRefresh = false,
    DateTime Function()? clock,
  }) : _refreshPager = _buildRefreshPager(
          runtime.manifest,
          rotatePageOnRefresh: rotatePageOnRefresh,
          clock: clock,
        );

  final PluginRuntime runtime;
  final SourceChannel channel;
  final PluginQuery query;
  final BooruRefreshPager? _refreshPager;
  final _active = <PluginCancellation>{};
  final _visited = <String>{};
  int _consecutiveIncompleteEmptyPages = 0;
  bool _disposed = false;

  static BooruRefreshPager? _buildRefreshPager(
    SourceManifest manifest, {
    required bool rotatePageOnRefresh,
    DateTime Function()? clock,
  }) {
    if (!rotatePageOnRefresh) return null;
    final template = manifest.template;
    if (template != null) {
      return BooruRefreshPager(
        startPage: template == CustomSourceType.gelbooru ? 0 : 1,
        clock: clock,
      );
    }
    if (manifest.rules?.pagination == RulePagination.page) {
      return BooruRefreshPager(startPage: 1, clock: clock);
    }
    return null;
  }

  /// 整页全部残缺且没有有效作品时，最多继续一页，避免无限请求空页。
  static const _maxConsecutiveIncompleteEmptyPages = 1;

  SourceManifest get manifest => runtime.manifest;
  SourceDescriptor get descriptor => manifest.descriptor;

  @override
  SourceId get id => SourceId.custom;
  @override
  String get key => descriptor.channelKey(pluginSubscriptionId, channel.id);
  @override
  String get requestSiteKey => runtime.siteKey;
  @override
  String get displayName => manifest.descriptor.channels.length == 1
      ? manifest.name
      : '${manifest.name} · ${channel.id}';
  @override
  SourceCapabilities get capabilities => runtime.capabilitiesFor(channel);

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (_disposed || !runtime.enabled) throw const PluginCancelled();
    final pager = _refreshPager;
    final pageNumber = pager?.resolvePage(cursor);
    final effectiveCursor =
        cursor ?? (pageNumber != null ? '$pageNumber' : null);
    final first = await _fetchSinglePage(
      cursor: effectiveCursor,
      resetVisited: cursor == null,
    );
    if (cursor == null &&
        pager != null &&
        pageNumber != null &&
        pageNumber > pager.startPage &&
        first.items.isEmpty &&
        first.partialFailure == null) {
      final fallback = await _fetchSinglePage(
        cursor: '${pager.startPage}',
        resetVisited: true,
      );
      pager.recordPage(
        pager.startPage,
        hasNextPage: fallback.nextCursor != null,
      );
      return fallback;
    }
    if (pager != null && pageNumber != null) {
      pager.recordPage(pageNumber, hasNextPage: first.nextCursor != null);
    }
    return first;
  }

  Future<FeedPage> _fetchSinglePage({
    required String? cursor,
    required bool resetVisited,
  }) async {
    final token = PluginCancellation();
    _active.add(token);
    try {
      final request = _request(cursor);
      final response = await runtime.fetch(
        PluginRequest(request, PluginRequestKind.document),
        token,
      );
      final rules = manifest.rules;
      final result = switch (descriptor.protocol) {
        SourcePluginProtocol.booru =>
          parseBooruPlugin(manifest, response, cursor),
        SourcePluginProtocol.json => parseJsonRules(rules!, response),
        SourcePluginProtocol.html => parseHtmlRules(rules!, response),
        _ => throw const PluginDocumentError('协议不受支持。'),
      };
      token.check();

      if (resetVisited) {
        _visited.clear();
        _consecutiveIncompleteEmptyPages = 0;
      }
      var cursorNext =
          rules == null ? result.next : _next(result, response.uri, cursor);
      var repeats = false;
      if (cursorNext != null) {
        if (cursorNext == cursor || _visited.contains(cursorNext)) {
          repeats = true;
        } else if (cursor != null) {
          // 只记录已成功读取的当前游标；页面被接受前不把下一页游标记为已消费。
          _visited.add(cursor);
          if (_visited.length > 512) repeats = true;
        }
      }
      if (repeats) cursorNext = null;
      final rows = <String, FeedItem>{};
      final evidence = <FeedSafetyEvidence>[];
      var incompleteRows = 0;
      for (final row in result.rows) {
        final normalized = _normalize(row, response.uri);
        if (normalized.incomplete) incompleteRows++;
        if (normalized.item case final item?) {
          final old = rows[item.id];
          rows[item.id] = old?.mergeSourceDuplicate(item) ?? item;
        }
        if (normalized.evidence case final info?) evidence.add(info);
      }
      final allRowsIncomplete =
          result.rows.isNotEmpty && incompleteRows == result.rows.length;
      if (allRowsIncomplete) {
        _consecutiveIncompleteEmptyPages++;
        if (_consecutiveIncompleteEmptyPages >
            _maxConsecutiveIncompleteEmptyPages) {
          cursorNext = null;
        }
      } else {
        _consecutiveIncompleteEmptyPages = 0;
      }
      return PluginPage(
        items: rows.values,
        detachedEvidence: evidence,
        cursor: cursorNext,
        incomplete: incompleteRows > 0,
        failure: repeats ? const PluginDocumentError('分页游标重复或超过上限。') : null,
      ).toFeedPage();
    } on PluginCancelled {
      rethrow;
    } on FeedSourceException {
      rethrow;
    } on Exception {
      throw const PluginDocumentError('无法读取来源规则或响应。');
    } finally {
      _active.remove(token);
    }
  }

  Uri _request(String? cursor) {
    final remote = capabilities.supportsRemoteTagSearch ? query.remote : '';
    final template = manifest.template;
    if (template != null) {
      return buildCustomBooruRequest(
          host: manifest.base.host,
          type: template,
          limit: pluginPageSize,
          tags: remote,
          cursor: cursor);
    }
    final rules = manifest.rules!;
    if (rules.pagination == RulePagination.link && cursor != null) {
      final link = pluginLink(cursor, manifest.base, descriptor.requestHosts);
      if (link == null) throw const PluginDocumentError('分页链接超出站点范围。');
      return link;
    }
    final path =
        remote.isNotEmpty ? rules.search ?? rules.browse : rules.browse;
    return ruleEndpoint(manifest, path, {
      'query': remote,
      'page': cursor ?? '1',
      'offset': cursor ?? '0',
      'cursor': cursor ?? '',
      'limit': '$pluginPageSize',
    });
  }

  String? _next(RuleResult result, Uri response, String? cursor) {
    if (result.rows.isEmpty) return null;
    final rules = manifest.rules!;
    switch (rules.pagination) {
      case RulePagination.none:
        return null;
      case RulePagination.cursor:
        final next = result.next;
        if (next != null && next.length > 512) {
          throw const PluginDocumentError('分页游标过长。');
        }
        return next;
      case RulePagination.link:
        final next = result.next;
        if (next == null) return null;
        final link = pluginLink(next, response, descriptor.requestHosts);
        if (link == null) throw const PluginDocumentError('分页链接超出站点范围。');
        return link.toString();
      case RulePagination.page:
      case RulePagination.offset:
        if (result.rows.length < pluginPageSize && result.next == null) {
          return null;
        }
        return rules.pagination == RulePagination.page
            ? '${(int.tryParse(cursor ?? '') ?? 1) + 1}'
            : '${(int.tryParse(cursor ?? '') ?? 0) + result.rows.length}';
    }
  }

  ({FeedItem? item, FeedSafetyEvidence? evidence, bool incomplete}) _normalize(
    PluginRow row,
    Uri base,
  ) {
    final raw = row.values;
    final remoteId = pluginText(raw['id'], max: 128);
    if (remoteId == null) return (item: null, evidence: null, incomplete: true);
    final id = descriptor.workId(remoteId);
    final parsedTags = parsePluginTags(raw['tags']);
    final tags = parsedTags.tags;
    final blockedTags = {
      ...row.blockedTagEvidence,
      ...parsedTags.blockedEvidence,
    };
    final declared = pluginRating(raw['rating']);
    final rating = row.trustedBooruRating ??
        (declared == ContentRating.adult
            ? ContentRating.adult
            : ContentRating.sensitive);
    final evidenceTags = List<String>.unmodifiable({
      ...?tags,
      ...blockedTags,
    });
    final evidence = FeedSafetyEvidence(
      itemId: id,
      tags: evidenceTags,
      rating: rating,
      hasExplicitAdultRating: declared == ContentRating.adult,
    );
    if (tags == null || declared == null) {
      return (item: null, evidence: evidence, incomplete: true);
    }
    if (evidenceTags.any(ContentRules.isBlockedTag)) {
      return (item: null, evidence: evidence, incomplete: false);
    }
    final media = _mediaUris(raw, base, descriptor.mediaHosts);
    if (media == null || media.isEmpty) {
      return (item: null, evidence: evidence, incomplete: true);
    }
    final preview = pluginLink(raw['preview'], base, descriptor.mediaHosts);
    if (raw['preview'] != null && preview == null) {
      return (item: null, evidence: evidence, incomplete: true);
    }
    final page = pluginLink(raw['page'], base, descriptor.requestHosts);
    if (raw['page'] != null && page == null) {
      return (item: null, evidence: evidence, incomplete: true);
    }
    final timestamp = pluginText(raw['publishedAt']);
    final date =
        timestamp == null ? null : DateTime.tryParse(timestamp)?.toUtc();
    final kind = manifest.mediaKind == SourcePluginMediaKind.video
        ? MediaKind.video
        : MediaKind.image;
    if (kind == MediaKind.video && media.any((uri) => uri.hasQuery)) {
      return (item: null, evidence: evidence, incomplete: true);
    }
    final isBooruTemplate = manifest.template != null;
    final hasVerifiedDownloadLink = media.length == 1 &&
        row.downloadLinks.any((link) =>
            pluginLink(link, base, descriptor.mediaHosts) == media.single);
    final hasVerifiedOriginal = kind == MediaKind.image
        ? (!isBooruTemplate ||
            (row.hasVerifiedOriginal && hasVerifiedDownloadLink))
        : hasVerifiedDownloadLink;
    final gallery = _PluginWork(
      runtime: runtime,
      remoteId: remoteId,
      identity: id,
      rating: rating,
      original: media,
      preview: preview,
      opaqueHandles: kind == MediaKind.image,
      allowDownload: capabilities.supportsLocalSave &&
          (kind == MediaKind.image
              ? hasVerifiedOriginal
              : (media.length == 1 &&
                  reusableOnlineImageLink(media.single.toString()) != null &&
                  RegExp(r'\.(mp4|webm)$', caseSensitive: false)
                      .hasMatch(media.single.path) &&
                  hasVerifiedDownloadLink)),
      needsDetail: capabilities.supportsLazyOriginalResolution ||
          (kind == MediaKind.video && manifest.rules?.detail != null),
      bookmark: capabilities.supportsOnlineBookmarks &&
          kind == MediaKind.image &&
          rating == ContentRating.general &&
          page != null &&
          !page.hasFragment,
    );
    return (
      item: FeedItem(
        id: id,
        source: SourceId.custom,
        sourceLabelOverride: displayName,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: declared == ContentRating.adult,
        hasVerifiedOriginal: hasVerifiedOriginal,
        mediaUrl:
            kind == MediaKind.image ? gallery.cover : gallery.reusableMediaUrl!,
        thumbnailUrl: gallery.preview,
        pageUrl: reusableOnlineWorkPage(page?.toString()) ?? '',
        authorName: pluginText(raw['creator']) ?? '',
        authorRole: pluginText(raw['creator']) == null
            ? FeedAuthorRole.unknown
            : FeedAuthorRole.artist,
        title: pluginText(raw['title']),
        tags: tags,
        publishedAt:
            date ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        hasVerifiedPublishedAt: date != null,
        publishedAtDateOnly: date != null && timestamp?.length == 10,
        width: _size(raw['width']),
        height: _size(raw['height']),
        pluginAccess: gallery,
      ),
      evidence: evidence,
      incomplete: false,
    );
  }

  @override
  void cancelActiveRequests() {
    for (final token in _active.toList()) {
      token.cancel();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    cancelActiveRequests();
  }
}

int? _size(Object? value) {
  final parsed = int.tryParse(value?.toString() ?? '');
  return parsed != null && parsed > 0 && parsed <= 65536 ? parsed : null;
}

List<Uri>? _mediaUris(
    Map<String, Object?> values, Uri base, Set<String> allowed) {
  final list = values['images'];
  final items = list is List && list.isNotEmpty ? list : [values['media']];
  if (items.length > 24) return null;
  final links = items.map((value) => pluginLink(value, base, allowed)).toList();
  if (links.contains(null)) return null;
  return links.whereType<Uri>().toSet().toList(growable: false);
}

final class _PluginWork implements PluginWorkAccess {
  _PluginWork({
    required this.runtime,
    required this.remoteId,
    required String identity,
    required this.rating,
    required List<Uri> original,
    required Uri? preview,
    required this.opaqueHandles,
    required this.allowDownload,
    required this.needsDetail,
    required bool bookmark,
  })  : _identity = identity,
        _defaultBookmark = bookmark {
    _original = [
      for (final uri in original)
        opaqueHandles ? _remember(uri) : uri.toString(),
    ];
    _cover = preview == null ? null : _remember(preview);
  }

  final PluginRuntime runtime;
  final String remoteId;
  final String _identity;
  final ContentRating rating;
  final bool opaqueHandles;
  final bool allowDownload;
  @override
  String get workId => _identity;
  List<String> _detailTags = const [];
  @override
  List<String> get detailTags => _detailTags;
  final bool needsDetail;
  final bool _defaultBookmark;
  final _byKey = <String, Uri>{};
  late final List<String> _original;
  late final String? _cover;
  bool _blocked = false;
  List<String>? _verifiedDetail;
  Future<List<String>>? _pendingDetail;

  String _remember(Uri uri) {
    final key =
        'hako-plugin-image:${sha256.convert('$_identity\n$uri'.codeUnits)}';
    _byKey[key] = uri;
    return key;
  }

  String get cover => _original.first;
  String? get preview => _cover;

  @override
  bool get active =>
      runtime.enabled &&
      !_blocked &&
      (_detailTags.isEmpty ||
          runtime.detailTagsAllowed?.call(_detailTags) != false);
  @override
  bool get hasGallery => opaqueHandles && (needsDetail || _original.length > 1);
  @override
  bool get canBookmark => active && _defaultBookmark;
  @override
  bool get canSaveLocally =>
      active && allowDownload && rating != ContentRating.adult;

  @override
  String? originalImageUrl(String handle) {
    final pages = _verifiedDetail ?? _original;
    return opaqueHandles && pages.contains(handle)
        ? _byKey[handle]?.toString()
        : null;
  }

  @override
  String? get reusableMediaUrl => opaqueHandles
      ? (_original.firstOrNull == null
          ? null
          : _byKey[_original.firstOrNull!]?.toString())
      : _original.firstOrNull;
  @override
  String? get reusablePreviewUrl =>
      _cover == null ? null : _byKey[_cover]?.toString();
  @override
  Object get cacheScope => runtime;

  @override
  Future<void> verifyVideoDownload() async {
    if (!canSaveLocally || opaqueHandles) {
      throw const PluginDocumentError('无法确认视频下载许可。');
    }
    if (needsDetail) await _resolveDetail(() => canSaveLocally);
  }

  @override
  http.Client openVideoClient() {
    final transport = runtime._transport;
    if (!canSaveLocally ||
        opaqueHandles ||
        transport is! PluginVideoTransport) {
      throw const PluginDocumentError('无法确认视频下载许可。');
    }
    return (transport as PluginVideoTransport)
        .videoClient(Uri.parse(_original.single));
  }

  @override
  Future<Uint8List> readImage(
      String handle, bool Function() stillNeeded) async {
    if (!opaqueHandles && handle != _cover) {
      throw const PluginDocumentError('该插件媒体不是图片。');
    }
    bool ready() => active && stillNeeded();
    if (!ready()) throw const PluginCancelled();
    if (opaqueHandles && needsDetail && (handle != _cover || handle == cover)) {
      final verified = await gallery(ready);
      if (!verified.contains(handle) && handle != cover) {
        throw const PluginDocumentError('详情未确认该原图。');
      }
      // The first detail page is authoritative if its URL changed.
      if (handle == cover && !verified.contains(handle)) {
        handle = verified.first;
      }
    }
    final uri = _byKey[handle];
    if (uri == null) throw const PluginDocumentError('该媒体不属于此作品。');
    final response = await runtime.secondary(
      PluginRequest(uri, PluginRequestKind.image),
      ready,
    );
    return response.bytes;
  }

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) {
    if (!opaqueHandles || !active || !stillNeeded()) {
      return Future.error(const PluginCancelled());
    }
    if (!needsDetail) return Future.value(List.unmodifiable(_original));
    if (_verifiedDetail case final pages?) return Future.value(pages);
    return _pendingDetail ??=
        _resolveDetail(stillNeeded).whenComplete(() => _pendingDetail = null);
  }

  Future<List<String>> _resolveDetail(bool Function() stillNeeded) async {
    bool ready() => active && stillNeeded();
    final manifest = runtime.manifest;
    final rules = manifest.rules!;
    final uri = ruleEndpoint(manifest, rules.detail!, {'id': remoteId});
    final response = await runtime.secondary(
        PluginRequest(uri, PluginRequestKind.document), ready);
    final detail = manifest.descriptor.protocol == SourcePluginProtocol.html
        ? parseHtmlDetail(rules, response)
        : parseJsonDetail(rules, response);
    final parsedTags = parsePluginTags(detail.values['tags']);
    final tags = parsedTags.tags;
    final newRating = pluginRating(detail.values['rating']);
    if (pluginText(detail.values['id'], max: 128) != remoteId ||
        tags == null ||
        detail.blockedTagEvidence.isNotEmpty ||
        parsedTags.blockedEvidence.isNotEmpty ||
        newRating == null ||
        newRating.index > rating.index ||
        tags.any((tag) =>
            ContentRules.isBlockedTag(tag) ||
            runtime.detailTagsAllowed?.call([tag]) == false)) {
      _blocked = true;
      throw const PluginDocumentError('详情身份或内容规则复核失败。');
    }
    final urls =
        _mediaUris(detail.values, response.uri, manifest.descriptor.mediaHosts);
    if (urls == null || urls.isEmpty || !ready()) {
      throw const PluginDocumentError('详情没有可用媒体。');
    }
    if (!opaqueHandles) {
      if (urls.length != 1 ||
          urls.single.toString() != _original.single ||
          !detail.downloadLinks.any((link) =>
              pluginLink(link, response.uri, manifest.descriptor.mediaHosts) ==
              urls.single)) {
        throw const PluginDocumentError('详情未确认同一视频的下载链接。');
      }
      _detailTags = List.unmodifiable({..._detailTags, ...tags});
      return _original;
    }
    _detailTags = tags;
    return _verifiedDetail = List.unmodifiable(urls.map(_remember));
  }
}
