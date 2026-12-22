import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../shared/incognito_preference.dart';
import '../../discover/data/content_rules.dart';
import '../../discover/model/feed_item.dart';

/// 一条浏览记录：只保留列表展示需要的公开信息。
///
/// 不保存直链、请求头或登录凭据；缩略图只接受 http(s) 地址。
@immutable
class BrowseHistoryEntry {
  const BrowseHistoryEntry({
    required this.id,
    required this.itemId,
    required this.kind,
    required this.source,
    required this.title,
    required this.authorName,
    required this.pageUrl,
    required this.rating,
    required this.tags,
    required this.viewedAt,
    this.hasExplicitAdultRating,
    this.pixivXRestrict,
    this.thumbnailUrl,
    this.videoPositionSeconds,
    this.videoDurationSeconds,
  });

  /// 历史记录自身的身份；同一条作品再次出现时沿用旧记录的 id。
  final String id;

  /// 作品身份，用于去重（[FeedItem.id]）。
  final String itemId;
  final MediaKind kind;
  final SourceId source;
  final String title;
  final String authorName;
  final String? thumbnailUrl;
  final String pageUrl;
  final ContentRating rating;
  final bool? hasExplicitAdultRating;
  final int? pixivXRestrict;
  final List<String> tags;
  final DateTime viewedAt;
  final int? videoPositionSeconds;
  final int? videoDurationSeconds;

  BrowseHistoryEntry copyWith({
    DateTime? viewedAt,
    int? videoPositionSeconds,
    int? videoDurationSeconds,
  }) {
    return BrowseHistoryEntry(
      id: id,
      itemId: itemId,
      kind: kind,
      source: source,
      title: title,
      authorName: authorName,
      thumbnailUrl: thumbnailUrl,
      pageUrl: pageUrl,
      rating: rating,
      hasExplicitAdultRating: hasExplicitAdultRating,
      pixivXRestrict: pixivXRestrict,
      tags: tags,
      viewedAt: viewedAt ?? this.viewedAt,
      videoPositionSeconds: videoPositionSeconds ?? this.videoPositionSeconds,
      videoDurationSeconds: videoDurationSeconds ?? this.videoDurationSeconds,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'itemId': itemId,
        'kind': kind.name,
        'source': source.name,
        'title': title,
        'authorName': authorName,
        'thumbnailUrl': thumbnailUrl,
        'pageUrl': pageUrl,
        'rating': rating.name,
        if (hasExplicitAdultRating != null)
          'hasExplicitAdultRating': hasExplicitAdultRating,
        if (pixivXRestrict != null) 'pixivXRestrict': pixivXRestrict,
        'tags': tags,
        'viewedAt': viewedAt.toIso8601String(),
        'videoPositionSeconds': videoPositionSeconds,
        'videoDurationSeconds': videoDurationSeconds,
      };

  /// 解析一条持久化记录；字段缺失或类型异常时返回 `null`，由调用方跳过。
  static BrowseHistoryEntry? fromJson(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final id = data['id'];
    final itemId = data['itemId'];
    final kind = _enumByName(MediaKind.values, data['kind']);
    final source = _enumByName(SourceId.values, data['source']);
    final rating = _enumByName(ContentRating.values, data['rating']);
    final viewedAt = DateTime.tryParse('${data['viewedAt']}');
    final title = data['title'];
    final authorName = data['authorName'];
    final pageUrl = data['pageUrl'];
    if (id is! String ||
        id.isEmpty ||
        itemId is! String ||
        itemId.isEmpty ||
        kind == null ||
        source == null ||
        rating == null ||
        viewedAt == null ||
        title is! String ||
        authorName is! String ||
        pageUrl is! String) {
      return null;
    }
    final rawTags = data['tags'];
    return BrowseHistoryEntry(
      id: id,
      itemId: itemId,
      kind: kind,
      source: source,
      title: title,
      authorName: authorName,
      thumbnailUrl: _networkUrl(data['thumbnailUrl']),
      pageUrl: pageUrl,
      rating: rating,
      hasExplicitAdultRating: data['hasExplicitAdultRating'] is bool
          ? data['hasExplicitAdultRating'] as bool
          : null,
      pixivXRestrict:
          data['pixivXRestrict'] is int ? data['pixivXRestrict'] as int : null,
      tags: rawTags is List
          ? [
              for (final tag in rawTags)
                if (tag is String && tag.isNotEmpty) tag,
            ]
          : const [],
      viewedAt: viewedAt,
      videoPositionSeconds: _nonNegativeInt(data['videoPositionSeconds']),
      videoDurationSeconds: _nonNegativeInt(data['videoDurationSeconds']),
    );
  }

  static T? _enumByName<T extends Enum>(List<T> values, Object? name) {
    if (name is! String) return null;
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static String? _networkUrl(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return value;
  }

  static int? _nonNegativeInt(Object? value) =>
      value is int && value >= 0 ? value : null;
}

/// 图片浏览与视频观看的统一历史，和本地收藏库、图片缓存完全独立。
///
/// - 按 [BrowseHistoryEntry.itemId] 去重，再次查看会刷新时间并置顶；
/// - 最多保留 [maxEntries] 条，超出后淘汰最旧记录；
/// - JSON 先写临时文件再重命名，异常退出不会留下半个文件；
/// - [recordingEnabled] 为 false 时既不写盘也不追加到内存；
/// - 无痕浏览开启时同样跳过记录，已有记录保持不变。
class BrowseHistoryStore extends ChangeNotifier {
  BrowseHistoryStore({
    Future<File?> Function()? resolveFile,
    DateTime Function()? clock,
    bool Function()? isIncognito,
  })  : _resolveFile = resolveFile,
        _clock = clock ?? DateTime.now,
        _isIncognito = isIncognito ?? (() => IncognitoPreference.shared.enabled);

  /// app 全局实例；测试环境默认只留在内存，不触碰磁盘。
  static final shared = BrowseHistoryStore(
    resolveFile: defaultBrowseHistoryFile,
  );

  static const int maxEntries = 500;
  static const String fileName = 'browse_history.json';

  final Future<File?> Function()? _resolveFile;
  final DateTime Function() _clock;
  final bool Function() _isIncognito;
  final List<BrowseHistoryEntry> _entries = [];
  Future<void>? _loadFuture;
  Future<void>? _writes;
  bool _recordingEnabled = true;
  int _sequence = 0;

  bool get recordingEnabled => _recordingEnabled;

  /// 最新的记录在前。
  List<BrowseHistoryEntry> get entries => List.unmodifiable(_entries);

  int get length => _entries.length;

  Future<void> load() => _loadFuture ??= _load();

  Future<void> _load() async {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return;
    try {
      final file = await resolveFile();
      if (file == null || !await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) return;
      _recordingEnabled = data['recordingEnabled'] != false;
      final rawEntries = data['entries'];
      if (rawEntries is! List) return;
      for (final raw in rawEntries) {
        final entry = BrowseHistoryEntry.fromJson(raw);
        if (entry == null) continue;
        if (_entries.any((existing) => existing.itemId == entry.itemId)) {
          continue;
        }
        _entries.add(entry);
        if (_entries.length >= maxEntries) break;
      }
    } on Exception {
      // 文件缺失或损坏时按空历史启动，不影响本次会话。
    }
  }

  /// 记录一次图片查看或视频播放。命中黑名单的内容不会进入历史。
  Future<void> record(
    FeedItem item, {
    ContentRules rules = const ContentRules(),
    Iterable<String>? tags,
    Duration? videoPosition,
    Duration? videoDuration,
  }) async {
    if (!_recordingEnabled || _isIncognito()) return;
    final checkedTags = tags == null
        ? List<String>.of(item.tags, growable: false)
        : List<String>.of(tags, growable: false);
    if (checkedTags.any(rules.isBlocked)) return;
    await recordEntry(
      BrowseHistoryEntry(
        id: _nextId(),
        itemId: item.id,
        kind: item.kind,
        source: item.source,
        title: item.title?.trim() ?? '',
        authorName: item.authorName.trim(),
        thumbnailUrl: BrowseHistoryEntry._networkUrl(item.thumbnailUrl),
        pageUrl: item.pageUrl,
        rating: item.rating,
        hasExplicitAdultRating: item.hasExplicitAdultRating,
        pixivXRestrict: item.pixivXRestrict,
        tags: checkedTags,
        viewedAt: _clock(),
        videoPositionSeconds: _seconds(videoPosition),
        videoDurationSeconds: _seconds(videoDuration),
      ),
    );
  }

  /// 直接写入一条记录；收藏库里的本地视频没有 [FeedItem] 时使用。
  Future<void> recordEntry(BrowseHistoryEntry entry) async {
    if (!_recordingEnabled || _isIncognito()) return;
    await load();
    if (!_recordingEnabled || _isIncognito()) return;
    _entries.removeWhere((existing) => existing.itemId == entry.itemId);
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    notifyListeners();
    await _persist();
  }

  List<BrowseHistoryEntry> search({
    String query = '',
    MediaKind? kind,
    SourceId? source,
  }) {
    final keyword = query.trim().toLowerCase();
    return [
      for (final entry in _entries)
        if ((kind == null || entry.kind == kind) &&
            (source == null || entry.source == source) &&
            (keyword.isEmpty ||
                entry.title.toLowerCase().contains(keyword) ||
                entry.authorName.toLowerCase().contains(keyword) ||
                entry.itemId.toLowerCase().contains(keyword) ||
                entry.tags.any((tag) => tag.toLowerCase().contains(keyword))))
          entry,
    ];
  }

  /// 按记录 id 批量删除。
  Future<void> removeIds(Set<String> ids) async {
    if (ids.isEmpty) return;
    await load();
    final before = _entries.length;
    _entries.removeWhere((entry) => ids.contains(entry.id));
    if (_entries.length == before) return;
    notifyListeners();
    await _persist();
  }

  Future<void> clear() async {
    await load();
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
    await _persist();
  }

  /// 关闭后不落盘也不追加；已有记录保留，方便用户之后手动清理。
  Future<bool> setRecordingEnabled(bool enabled) async {
    await load();
    if (_recordingEnabled == enabled) return true;
    _recordingEnabled = enabled;
    notifyListeners();
    return _persist();
  }

  String _nextId() => 'h${_clock().microsecondsSinceEpoch}-${_sequence++}';

  static int? _seconds(Duration? duration) =>
      duration == null || duration.isNegative ? null : duration.inSeconds;

  Future<bool> _persist() {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return Future.value(true);
    final previous = _writes ?? Future<void>.value();
    final write = previous.then((_) async {
      try {
        final file = await resolveFile();
        if (file == null) return true;
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        final json = jsonEncode({
          'recordingEnabled': _recordingEnabled,
          'entries': [for (final entry in _entries) entry.toJson()],
        });
        await temporary.writeAsString(json, flush: true);
        await temporary.rename(file.path);
        return true;
      } on Exception {
        return false;
      }
    });
    _writes = write.then((_) {});
    return write;
  }
}

/// 默认历史文件；测试环境和无法取得目录时退回内存模式。
Future<File?> defaultBrowseHistoryFile() async {
  if (kIsWeb) return null;
  if (_isFlutterTest) return null;
  try {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, BrowseHistoryStore.fileName));
  } on Exception {
    return null;
  }
}

bool get _isFlutterTest {
  try {
    return Platform.environment['FLUTTER_TEST'] == 'true';
  } on Object {
    return false;
  }
}
