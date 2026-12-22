import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../shared/bounded_http.dart';
import '../../../shared/media_headers.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'booru_metadata.dart';
import 'content_rules.dart';
import 'custom_booru_source.dart';
import 'danbooru_source.dart';
import 'feed_source.dart';
import 'metadata_url.dart';
import 'sakugabooru_source.dart';

/// recent 按收录时间滚动；其余是站方按发布时间划分的日历周期。
enum BooruRankingMode {
  recent('近24小时'),
  day('日榜'),
  week('周榜'),
  month('月榜');

  const BooruRankingMode(this.label);
  final String label;
}

/// 仅枚举已实测的站点与路径组合。运行时不按域名后缀或显示名推测能力。
final class BooruRanking {
  const BooruRanking._(this.sourceId, this.mode, this.host, this.siteLabel,
      [this._config]);

  final SourceId sourceId;
  final BooruRankingMode mode;
  final String host;
  final String siteLabel;
  final CustomSourceConfig? _config;

  String get parentKey =>
      _config == null ? sourceId.name : 'custom:${_config.id}';
  // 编辑自定义订阅会保留 id；旧的榜单选择不得在改站后自动生效。
  String get key => _config == null
      ? 'booru:rank:$parentKey:${mode.name}'
      : 'booru:rank:$parentKey:$host:${mode.name}';
  String get label => '$siteLabel · ${mode.label}';

  static Iterable<BooruRanking> available({
    required bool danbooru,
    required bool sakugabooru,
    required List<CustomSourceConfig> customSources,
  }) sync* {
    const calendar = [
      BooruRankingMode.day,
      BooruRankingMode.week,
      BooruRankingMode.month,
    ];
    const moebooru = [BooruRankingMode.recent, ...calendar];
    if (danbooru) {
      for (final mode in calendar) {
        yield BooruRanking._(
            SourceId.danbooru, mode, 'danbooru.donmai.us', 'Danbooru');
      }
    }
    if (sakugabooru) {
      for (final mode in moebooru) {
        yield BooruRanking._(
            SourceId.sakugabooru, mode, 'www.sakugabooru.com', 'Sakugabooru');
      }
    }
    final ids = <String>{};
    final duplicates = <String>{
      for (final c in customSources)
        if (!ids.add(c.id.trim())) c.id.trim(),
    };
    for (final config in customSources) {
      if (!config.enabled ||
          config.type != CustomSourceType.moebooru ||
          !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(config.id) ||
          duplicates.contains(config.id)) {
        continue;
      }
      final host = config.host.trim().toLowerCase();
      final name = switch (host) {
        'yande.re' => 'Yande.re',
        'konachan.net' => 'Konachan',
        _ => null,
      };
      if (name == null) continue;
      for (final mode in moebooru) {
        yield BooruRanking._(SourceId.custom, mode, host, name, config);
      }
    }
  }
}

/// 同站最新与榜单拥有各自的游标、错误与请求；作品 ID 沿用最新流。
class BooruRankingFeedSource extends FeedSource {
  BooruRankingFeedSource(
    this.ranking, {
    http.Client? client,
    this.limit = 25,
    this.requestTimeout = const Duration(seconds: 20),
  })  : assert(limit > 0 && limit <= 100),
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  final BooruRanking ranking;
  final int limit;
  final Duration requestTimeout;
  final http.Client _client;
  final bool _ownsClient;
  final _active = <Completer<void>>{};
  int _generation = 0;
  bool _disposed = false;

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  @override
  SourceId get id => ranking.sourceId;
  @override
  String get key => ranking.key;

  @override
  String get requestSiteKey =>
      Uri.tryParse('https://${ranking.host}')?.host.replaceFirst(RegExp(r'^www\.'), '') ??
      super.requestSiteKey;
  @override
  String get displayName => ranking.label;

  bool get _paged => id == SourceId.danbooru;

  @override
  SourceCapabilities get capabilities => SourceCapabilities(
        presentation: SourcePresentation.aggregate,
        requiresSourceOrder: true,
        paginationMode: _paged
            ? SourcePaginationMode.pageNumber
            : SourcePaginationMode.none,
        remoteSortKind: SourceRemoteSortKind.booruRanking,
        supportsVideoMedia: true,
      );

  @override
  void cancelActiveRequests() {
    _generation++;
    for (final abort in _active.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
    _active.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelActiveRequests();
    if (_ownsClient) _client.close();
  }

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (_disposed) return const FeedPage(items: []);
    // 三个 Moebooru 站点均为固定榜，满 40 条也没有第二页。
    if (!_paged && cursor != null) return const FeedPage(items: []);
    final generation = _generation;
    final mode = ranking.mode;
    final snapshot = cursor == null ? null : _readCursor(cursor, mode);
    final page = snapshot?.page ?? 1;
    final uri = _paged
        ? Uri.https(ranking.host, '/explore/posts/popular.json', {
            'scale': mode.name,
            'page': '$page',
            'limit': '$limit',
            if (snapshot != null) 'date': snapshot.date,
          })
        : mode == BooruRankingMode.recent
            ? Uri.https(
                ranking.host, '/post/popular_recent.json', {'period': '1d'})
            : Uri.https(ranking.host, '/post/popular_by_${mode.name}.json');

    final requestedAt = DateTime.now().toUtc();
    final response = await _fetch(uri, generation);
    if (response == null || !_isCurrent(generation)) {
      return const FeedPage(items: []);
    }
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (_paged && data is! List) throw const FormatException();
      final decoded = decodeMoebooruPosts(data);
      if (decoded == null) throw const FormatException();
      final raw = decoded.posts;
      final grouped = <int, List<Map<String, dynamic>>>{};
      for (final row in raw.whereType<Map<String, dynamic>>()) {
        final value = row['id'];
        final postId = value is int
            ? value
            : value is String && RegExp(r'^[0-9]+$').hasMatch(value)
                ? int.tryParse(value)
                : null;
        if (postId != null && postId > 0) {
          (grouped[postId] ??= []).add(row);
        }
      }
      if (raw.isNotEmpty && grouped.isEmpty) throw const FormatException();
      final detached = <FeedSafetyEvidence>[];
      final items = <FeedItem>[
        for (final group in grouped.entries)
          if (_parseGroup(group.key, group.value, decoded.tagTypes, detached)
              case final item?)
            item,
      ];
      String? next;
      if (_paged && raw.length >= limit) {
        // 只携带有序 ID 摘要；若上游忽略 page，重复的整页不再无限续翻。
        final digest = sha256
            .convert(utf8.encode(grouped.keys.join(',')))
            .toString()
            .substring(0, 16);
        // 日期属于此轮加载，不能放在实例上：待应用刷新的首屏可与旧游标共存。
        final day = snapshot?.date ??
            _easternDate(response.headers['date'], requestedAt);
        if (snapshot?.digest != digest) {
          next = '${mode.name}:$day:${page + 1}:$digest';
        }
      }
      return FeedPage(
        items: items,
        detachedEvidence: List.unmodifiable(detached),
        nextCursor: next,
        availability: raw.isEmpty
            ? FeedAvailability.upstreamEmpty
            : FeedAvailability.candidates,
      );
    } catch (_) {
      throw FeedSourceException('$displayName 返回格式异常',
          failureKind: FeedFailureKind.parseError);
    }
  }

  /// 未能展示的重复行也可能携带永久屏蔽标签或更严格分级。
  /// 先合并本页同一 ID 的原始证据，再按站方顺序选首个有效媒体。
  /// 没有有效媒体也保留独立证据供后续页及暂存刷新复核，不生成伪卡。
  FeedItem? _parseGroup(int postId, List<Map<String, dynamic>> rows,
      Map<String, String> tagTypes, List<FeedSafetyEvidence> detached) {
    final tags = <String>{};
    final phrases = <String>{};
    var rating = _paged ? 'g' : 's';
    void collect(Object? field) {
      if (field is String && field.trim().isNotEmpty) {
        final tokens = field.trim().split(RegExp(r'\s+'));
        tags.addAll(tokens);
        if (tokens.length > 1 && ContentRules.isBlockedTag(field)) {
          phrases.add(ContentRules.normalizeTag(field));
        }
      } else if (field is List) {
        for (final tag in field.whereType<String>()) {
          // 数组中的一项可能本身就是多词屏蔽标签，不能仅按空格拆分。
          final atom = tag.trim().replaceAll(RegExp(r'\s+'), ' ');
          if (atom.contains(' ')) phrases.add(atom.toLowerCase());
          collect(tag);
        }
      }
    }

    for (final row in rows) {
      collect(row['tags']);
      collect(row['tag_string']);
      for (final key in row.keys.where((k) => k.startsWith('tag_string_'))) {
        collect(row[key]);
      }
      final value = row['rating']?.toString().trim().toLowerCase();
      if (value == 'e' || value == 'explicit' || value == 'adult') {
        rating = 'e';
      } else if (rating != 'e' &&
          value != (_paged ? 'g' : 's') &&
          !(id == SourceId.custom &&
              const {'g', 'safe', 'general'}.contains(value))) {
        rating = 'q';
      }
    }
    final allTags = tags.join(' ');
    for (final row in rows) {
      if (tags.isEmpty || phrases.any(ContentRules.isBlockedTag)) break;
      final candidate = <String, dynamic>{
        ...row,
        'id': postId,
        'rating': rating,
        _paged ? 'tag_string' : 'tags': allTags,
        for (final field in const [
          'file_url',
          'large_file_url',
          'preview_file_url',
          'sample_url',
          'jpeg_url',
          'preview_url'
        ])
          if (row.containsKey(field)) field: _initialAsset(row[field]),
      };
      final asset = row['media_asset'];
      if (_paged && asset is Map && asset['variants'] is List) {
        candidate['media_asset'] = {
          'variants': [
            for (final v in (asset['variants'] as List)
                .whereType<Map<String, dynamic>>())
              if (_initialAsset(v['url']) case final url?) {...v, 'url': url},
          ],
        };
      }
      final parsed = _paged
          ? parseDanbooruPosts([candidate], host: ranking.host)
          : id == SourceId.sakugabooru
              ? parseSakugabooruPosts([candidate],
                  host: ranking.host, tagTypes: tagTypes)
              : parseCustomMoebooruPosts([candidate],
                  config: ranking._config!,
                  host: ranking.host,
                  tagTypes: tagTypes);
      if (parsed.isNotEmpty) {
        final item = parsed.first;
        // 通用解析器只接收空格分隔的文本；补齐原子标签供自定义屏蔽复核。
        if (phrases.isNotEmpty) {
          detached.add(FeedSafetyEvidence(
            itemId: item.id,
            tags: List.unmodifiable(phrases),
            rating: item.rating,
          ));
        }
        return item;
      }
    }
    detached.add(FeedSafetyEvidence(
      itemId: '${ranking.parentKey}:$postId',
      tags: List.unmodifiable(
          {...tags.map((tag) => tag.toLowerCase()), ...phrases}),
      rating: switch (rating) {
        'e' => ContentRating.adult,
        'q' => ContentRating.sensitive,
        _ => ContentRating.general,
      },
      hasExplicitAdultRating: rating == 'e',
    ));
    return null;
  }

  // 只限制初始媒体和缩略图 URI；不替底层播放器声明后续跳转行为。
  String? _initialAsset(Object? raw) {
    final url = publicMetadataUrl(
        raw is String && raw.startsWith('//') ? 'https:$raw' : raw);
    if (url == null) return null;
    final uri = Uri.parse(url);
    if (uri.path.endsWith('/')) return null;
    final allowed = switch (ranking.host) {
      'danbooru.donmai.us' => uri.host == 'cdn.donmai.us',
      'yande.re' =>
        uri.host == 'assets.yande.re' || uri.host == 'files.yande.re',
      'konachan.net' || 'www.sakugabooru.com' => uri.host == ranking.host,
      _ => false,
    };
    return allowed ? url : null;
  }

  Future<http.Response?> _fetch(Uri uri, int generation) async {
    final abort = Completer<void>();
    _active.add(abort);
    var timedOut = false;
    // 覆盖响应头与完整正文读取的总时限，防止慢速滴流长期占用请求槽。
    final deadline = Timer(requestTimeout, () {
      timedOut = true;
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final request = http.AbortableRequest('GET', uri,
          abortTrigger: abort.future)
        ..followRedirects = false
        ..headers.addAll(
            const {'Accept': 'application/json', 'User-Agent': hakoUserAgent});
      final streamed = await sendWithTimeout(
        _client,
        request,
        timeout: requestTimeout,
      );
      if (timedOut && _isCurrent(generation)) {
        discardHttpResponse(streamed);
        throw FeedSourceException('$displayName 连接超时',
            failureKind: FeedFailureKind.timeout);
      }
      if (!_isCurrent(generation)) {
        if (!abort.isCompleted) abort.complete();
        discardHttpResponse(streamed);
        return null;
      }
      if (streamed.statusCode != 200) {
        discardHttpResponse(streamed);
        throw FeedSourceException('$displayName 返回 HTTP ${streamed.statusCode}',
            httpStatus: streamed.statusCode);
      }
      // 对实际解压后的输入限长，不依赖可能缺失或错误的 Content-Length。
      const maxBytes = 8 * 1024 * 1024;
      final bytes = await readBoundedHttpBytes(
        streamed,
        maxBytes: maxBytes,
        chunkTimeout: requestTimeout,
        cancelTrigger: abort.future,
      );
      if (timedOut && _isCurrent(generation)) {
        throw FeedSourceException('$displayName 连接超时',
            failureKind: FeedFailureKind.timeout);
      }
      if (!_isCurrent(generation)) return null;
      return http.Response.bytes(bytes, streamed.statusCode,
          headers: streamed.headers);
    } on http.RequestAbortedException {
      if (timedOut && _isCurrent(generation)) {
        throw FeedSourceException('$displayName 连接超时',
            failureKind: FeedFailureKind.timeout);
      }
      return null;
    } on HttpBodyTooLargeException {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      throw FeedSourceException('$displayName 返回数据过大',
          failureKind: FeedFailureKind.parseError);
    } on FeedSourceException {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      rethrow;
    } on TimeoutException {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      throw FeedSourceException('$displayName 连接超时',
          failureKind: FeedFailureKind.timeout);
    } catch (_) {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      throw FeedSourceException('$displayName 连接失败',
          failureKind: FeedFailureKind.network);
    } finally {
      deadline.cancel();
      _active.remove(abort);
    }
  }
}

({int page, String date, String digest}) _readCursor(
    String cursor, BooruRankingMode mode) {
  final match =
      RegExp(r'^([a-z]+):(\d{4}-\d{2}-\d{2}):([1-9]\d{0,8}):([0-9a-f]{16})$')
          .firstMatch(cursor);
  if (match != null && match[1] == mode.name) {
    final date = match[2]!;
    final page = int.parse(match[3]!);
    if (page > 1 &&
        DateTime.tryParse('${date}T00:00:00Z')
                ?.toIso8601String()
                .startsWith(date) ==
            true) {
      return (page: page, date: date, digest: match[4]!);
    }
  }
  throw const FeedSourceException('榜单已过期，请刷新',
      failureKind: FeedFailureKind.cursorExpired, retryable: false);
}

/// 上游 Danbooru 默认时区为美国东部。按美国 2007 年起夏令时规则：
/// 三月第二个周日 07:00 UTC 到十一月第一个周日 06:00 UTC；规则变化时需同步。
String _easternDate(String? header, DateTime requestedAt) {
  var utc = requestedAt;
  if (header != null) {
    try {
      utc = HttpDate.parse(header).toUtc();
    } on HttpException {
      // 部分客户端不会返回有效 Date，回退到请求时刻。
    }
  }
  DateTime sunday(int month, int day, int hour) {
    final from = DateTime.utc(utc.year, month, day, hour);
    return from.add(Duration(days: DateTime.sunday - from.weekday));
  }

  final dst = !utc.isBefore(sunday(3, 8, 7)) && utc.isBefore(sunday(11, 1, 6));
  return utc
      .subtract(Duration(hours: dst ? 4 : 5))
      .toIso8601String()
      .substring(0, 10);
}
