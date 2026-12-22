import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'plugin_work_access.dart';

/// 发现页的统一条目格式。每个来源的适配器都把自己的返回值转成这个结构，界面只认它。
enum SourceId {
  bluesky('Bluesky'),
  deviantArt('DeviantArt'),
  danbooru('Danbooru'),
  sakugabooru('Sakugabooru'),
  hanime('Hanime1'),
  hanimeBookmarks('Hanime1 · 在线书签'),
  browser('网页'),
  custom('自定义');

  const SourceId(this.label);

  /// 界面上显示的来源名称。
  final String label;
}

enum MediaKind { image, video }

/// 安全分级：全年龄、敏感、成人。默认隐藏成人，敏感缩略图默认模糊。
enum ContentRating { general, sensitive, adult }

/// 署名的依据。上传者和站点名不是作品署名。
enum FeedAuthorRole { author, artist, circle, unknown }

class FeedItem {
  const FeedItem({
    required this.id,
    required this.source,
    required this.kind,
    required this.rating,
    required this.mediaUrl,
    required this.pageUrl,
    required this.authorName,
    required this.tags,
    required this.publishedAt,
    this.authorId,
    this.authorAvatarUrl,
    this.originSourceUrl,
    FeedAuthorRole? authorRole,
    this.title,
    this.rawTitle,
    this.description,
    this.localizedTitle,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.sourceLabelOverride,
    this.pixivXRestrict,
    this.pixivPageCount,
    this.durationSeconds,
    this.hasVerifiedPublishedAt = false,
    this.publishedAtDateOnly = false,
    this.hasExplicitAdultRating = false,
    this.hasVerifiedOriginal = true,
    this.pluginAccess,
  }) : _authorRole = authorRole;

  /// 全局唯一的 id，格式为“来源:原始标识”，用于去重。
  final String id;
  final SourceId source;
  final MediaKind kind;
  final ContentRating rating;
  final PluginWorkAccess? pluginAccess;

  bool get isPluginWork => id.startsWith('plugin:');

  FeedItem copyWithMediaUrl(String value, {String? page, List<String>? tags}) =>
      _copy(
        rating: rating,
        pixivXRestrict: pixivXRestrict,
        hasExplicitAdultRating: hasExplicitAdultRating,
        nextMediaUrl: value,
        nextPageUrl: page,
        mergedTags: tags,
      );

  /// 图片是原图地址；视频是播放地址。Hanime1 仅保存 pageUrl，点击播放时才解析，此处为空。
  final String mediaUrl;

  /// 原帖或原作品的网页地址，用于在原站打开，也用于记录来源。
  final String pageUrl;

  /// 可选外部原作，仅用于展示与复制，不替代作品页、鉴权或去重依据。
  final String? originSourceUrl;
  final String authorName;

  /// 仅从来源确认的稳定身份（Pixiv UID 或 Bluesky DID），不从显示名推断。
  final String? authorId;
  final FeedAuthorRole? _authorRole;

  FeedAuthorRole get authorRole {
    final name = authorName.trim();
    if (name.isEmpty) return FeedAuthorRole.unknown;
    if (_authorRole != null) return _authorRole;
    // 兼容旧缓存和网页导入的缺省文案，不改变原有存储值。
    if ((source == SourceId.browser && name == '未知作者') ||
        ((source == SourceId.hanime || source == SourceId.hanimeBookmarks) &&
            name == 'Hanime1')) {
      return FeedAuthorRole.unknown;
    }
    return FeedAuthorRole.author;
  }

  String get displayAuthorName =>
      authorRole == FeedAuthorRole.unknown ? '' : authorName.trim();

  final String? authorAvatarUrl;
  final List<String> tags;
  final DateTime publishedAt;
  final String? title;

  /// 源站返回的原始标题，供标题展示模板按原样输出或二次清理。
  final String? rawTitle;

  /// 站方提供的作品说明原文，与标题和标签独立。
  final String? description;

  /// 已确认或本地化后的优先标题（如中文译名）。
  final String? localizedTitle;
  final String? thumbnailUrl;
  final int? width;
  final int? height;

  /// 自定义订阅源用于覆写界面显示的来源名称（例如 Yande.re、Safebooru）。
  final String? sourceLabelOverride;

  /// Pixiv 原始作品限制级别；2 表示 R-18G。
  final int? pixivXRestrict;

  /// Confirmed total from Pixiv feed metadata, when present.
  final int? pixivPageCount;

  /// 视频时长（秒），仅在来源接口真实返回时填充。
  final int? durationSeconds;

  /// [publishedAt] 是否来自源站明确返回的发布时间（而非回退或占位时间）。
  final bool hasVerifiedPublishedAt;

  /// [publishedAt] 是否仅为日期粒度（不含时刻/时区），格式化时固定按 UTC 日历日期输出。
  final bool publishedAtDateOnly;

  /// 来源对单条作品给出的明确成人分级。请求成人榜、启发式风险分数
  /// 和通用的「隐藏」标签能保守地隐藏条目，但不证明它属于仅 R-18。
  final bool hasExplicitAdultRating;

  /// 主媒体地址是否为来源已确认且允许下载的原图；为 `false` 时仅可浏览预览。
  final bool hasVerifiedOriginal;

  /// 保留该频道的展示信息，应用跨频道确认的作品分级。
  FeedItem withRatingEvidence({
    required ContentRating rating,
    required int? pixivXRestrict,
    required bool hasExplicitAdultRating,
  }) {
    if (rating == this.rating &&
        pixivXRestrict == this.pixivXRestrict &&
        hasExplicitAdultRating == this.hasExplicitAdultRating) {
      return this;
    }
    return _copy(
      rating: rating,
      pixivXRestrict: pixivXRestrict,
      hasExplicitAdultRating: hasExplicitAdultRating,
    );
  }

  /// 只补同一作品缺失的展示字段。同名 ID 不能跨站借用署名；
  /// 分级、标签与各频道的媒体、来源、顺序仍由原有路径决定。
  FeedItem fillMissingMetadata(FeedItem? other) {
    if (other == null ||
        identical(this, other) ||
        id != other.id ||
        kind != other.kind ||
        source != other.source ||
        pageUrl.isEmpty ||
        pageUrl != other.pageUrl) {
      return this;
    }
    final matchingIds = authorId == null ||
        other.authorId == null ||
        authorId == other.authorId;
    final takeAuthor = matchingIds &&
        authorRole == FeedAuthorRole.unknown &&
        other.authorRole != FeedAuthorRole.unknown;
    final compatibleAuthor = takeAuthor ||
        (matchingIds &&
            authorRole != FeedAuthorRole.unknown &&
            authorRole == other.authorRole &&
            displayAuthorName == other.displayAuthorName);
    final workAuthorId = authorId ?? (compatibleAuthor ? other.authorId : null);
    final workDescription = description ?? other.description;
    final avatar = takeAuthor
        ? other.authorAvatarUrl
        : authorAvatarUrl ?? (compatibleAuthor ? other.authorAvatarUrl : null);
    final workTitle = title?.trim().isNotEmpty == true ? title : other.title;
    final workRawTitle = rawTitle?.trim().isNotEmpty == true
        ? rawTitle
        : (other.rawTitle?.trim().isNotEmpty == true
            ? other.rawTitle
            : rawTitle);
    final workLocalizedTitle = localizedTitle?.trim().isNotEmpty == true
        ? localizedTitle
        : (other.localizedTitle?.trim().isNotEmpty == true
            ? other.localizedTitle
            : localizedTitle);
    final origin = originSourceUrl ?? other.originSourceUrl;
    final pages = pixivPageCount ?? other.pixivPageCount;
    final duration = (durationSeconds != null && durationSeconds! > 0)
        ? durationSeconds
        : (other.durationSeconds != null && other.durationSeconds! > 0)
            ? other.durationSeconds
            : durationSeconds;
    final takePublishedAt =
        !hasVerifiedPublishedAt && other.hasVerifiedPublishedAt;
    if (!takeAuthor &&
        workAuthorId == authorId &&
        workDescription == description &&
        avatar == authorAvatarUrl &&
        workTitle == title &&
        workRawTitle == rawTitle &&
        workLocalizedTitle == localizedTitle &&
        origin == originSourceUrl &&
        pages == pixivPageCount &&
        duration == durationSeconds &&
        !takePublishedAt) {
      return this;
    }
    return _copy(
      rating: rating,
      pixivXRestrict: pixivXRestrict,
      hasExplicitAdultRating: hasExplicitAdultRating,
      newAuthor: takeAuthor ? other : null,
      workAuthorId: workAuthorId,
      workDescription: workDescription,
      avatar: avatar,
      workTitle: workTitle,
      workRawTitle: workRawTitle,
      workLocalizedTitle: workLocalizedTitle,
      origin: origin,
      pages: pages,
      duration: duration,
      nextPublishedAt: takePublishedAt ? other.publishedAt : null,
      nextHasVerifiedPublishedAt: takePublishedAt ? true : null,
      nextPublishedAtDateOnly:
          takePublishedAt ? other.publishedAtDateOnly : null,
    );
  }

  /// 控制器跨页或跨频道合并同 ID 作品时，补全缺失元数据并同步收紧下载/收藏许可。
  FeedItem mergeDuplicateMetadataAndAccess(FeedItem other) {
    if (id != other.id || identical(this, other)) return this;
    final mergedVerifiedOriginal =
        hasVerifiedOriginal && other.hasVerifiedOriginal;
    final mergedPluginAccess = tightenPluginAccess(
      pluginAccess,
      other.pluginAccess,
      allowSave: mergedVerifiedOriginal,
      allowBookmark: rating == ContentRating.general &&
          other.rating == ContentRating.general,
    );
    final withMeta = fillMissingMetadata(other);
    if (mergedVerifiedOriginal == withMeta.hasVerifiedOriginal &&
        identical(mergedPluginAccess, withMeta.pluginAccess)) {
      return withMeta;
    }
    return withMeta._copy(
      rating: rating,
      pixivXRestrict: pixivXRestrict,
      hasExplicitAdultRating: hasExplicitAdultRating,
      hasVerifiedOriginal: mergedVerifiedOriginal,
      nextPluginAccess: mergedPluginAccess,
    );
  }

  /// 仅收紧原图与插件下载/收藏许可；许可未变化时返回自身以保留对象身份。
  FeedItem withRestrictedAccess({
    required bool hasVerifiedOriginal,
    required PluginWorkAccess? pluginAccess,
  }) {
    if (hasVerifiedOriginal == this.hasVerifiedOriginal &&
        identical(pluginAccess, this.pluginAccess)) {
      return this;
    }
    return _copy(
      rating: rating,
      pixivXRestrict: pixivXRestrict,
      hasExplicitAdultRating: hasExplicitAdultRating,
      hasVerifiedOriginal: hasVerifiedOriginal,
      nextPluginAccess: pluginAccess,
    );
  }

  /// 同一适配器在进入控制器前去重时，保留后到条目的更严分级与屏蔽依据。
  /// 不改变首条媒体、顺序，也不把频道模式当作单条明确的成人标记。
  FeedItem mergeSourceDuplicate(FeedItem other) {
    if (id != other.id || source != other.source) return this;
    final previous = pixivXRestrict;
    final next = other.pixivXRestrict;
    final restrict = next != null && next > (previous ?? -1) ? next : previous;
    final stricter = other.rating.index > rating.index ? other.rating : rating;
    final mergedRating = restrict == 2 ? ContentRating.adult : stricter;
    final mergedVerifiedOriginal =
        hasVerifiedOriginal && other.hasVerifiedOriginal;
    final mergedPluginAccess = tightenPluginAccess(
      pluginAccess,
      other.pluginAccess,
      allowSave: mergedVerifiedOriginal,
      allowBookmark: mergedRating == ContentRating.general,
    );
    return fillMissingMetadata(other)._copy(
      rating: mergedRating,
      pixivXRestrict: restrict,
      hasExplicitAdultRating:
          hasExplicitAdultRating || other.hasExplicitAdultRating,
      hasVerifiedOriginal: mergedVerifiedOriginal,
      nextPluginAccess: mergedPluginAccess,
      mergedTags: List.unmodifiable({...tags, ...other.tags}),
    );
  }

  static PluginWorkAccess? tightenPluginAccess(
    PluginWorkAccess? current,
    PluginWorkAccess? other, {
    required bool allowSave,
    required bool allowBookmark,
  }) {
    if (current == null) return null;
    final nextSave =
        allowSave && current.canSaveLocally && (other?.canSaveLocally ?? true);
    final nextBookmark =
        allowBookmark && current.canBookmark && (other?.canBookmark ?? true);
    if ((current.canSaveLocally && !nextSave) ||
        (current.canBookmark && !nextBookmark)) {
      return _MergedRestrictedPluginAccess(
        current,
        allowSave: nextSave,
        allowBookmark: nextBookmark,
      );
    }
    return current;
  }

  FeedItem _copy({
    required ContentRating rating,
    required int? pixivXRestrict,
    required bool hasExplicitAdultRating,
    FeedItem? newAuthor,
    String? workAuthorId,
    String? workDescription,
    String? avatar,
    String? workTitle,
    String? workRawTitle,
    String? workLocalizedTitle,
    String? origin,
    int? pages,
    int? duration,
    DateTime? nextPublishedAt,
    bool? nextHasVerifiedPublishedAt,
    bool? nextPublishedAtDateOnly,
    bool? hasVerifiedOriginal,
    PluginWorkAccess? nextPluginAccess,
    List<String>? mergedTags,
    String? nextMediaUrl,
    String? nextPageUrl,
  }) {
    return FeedItem(
      id: id,
      pluginAccess: nextPluginAccess ?? pluginAccess,
      source: source,
      kind: kind,
      rating: rating,
      mediaUrl: nextMediaUrl ?? mediaUrl,
      pageUrl: nextPageUrl ?? pageUrl,
      authorName: newAuthor?.authorName ?? authorName,
      authorId: workAuthorId ?? authorId,
      authorRole: newAuthor?.authorRole ?? authorRole,
      originSourceUrl: origin ?? originSourceUrl,
      tags: mergedTags ?? tags,
      publishedAt: nextPublishedAt ?? publishedAt,
      authorAvatarUrl: newAuthor != null ? avatar : avatar ?? authorAvatarUrl,
      title: workTitle ?? title,
      rawTitle: workRawTitle ?? rawTitle,
      description: workDescription ?? description,
      localizedTitle: workLocalizedTitle ?? localizedTitle,
      thumbnailUrl: thumbnailUrl,
      width: width,
      height: height,
      sourceLabelOverride: sourceLabelOverride,
      pixivXRestrict: pixivXRestrict,
      pixivPageCount: pages ?? pixivPageCount,
      durationSeconds: duration ?? durationSeconds,
      hasVerifiedPublishedAt:
          nextHasVerifiedPublishedAt ?? hasVerifiedPublishedAt,
      publishedAtDateOnly: nextPublishedAtDateOnly ?? publishedAtDateOnly,
      hasExplicitAdultRating: hasExplicitAdultRating,
      hasVerifiedOriginal: hasVerifiedOriginal ?? this.hasVerifiedOriginal,
    );
  }

  /// 界面上显示的来源名称；优先展示自定义覆写名称。
  String get displaySourceLabel {
    final override = sourceLabelOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return source.label;
  }

  /// 宽高比；没有尺寸信息时按 1 处理。
  double get aspectRatio {
    final w = width;
    final h = height;
    if (w == null || h == null || w <= 0 || h <= 0) return 1;
    return w / h;
  }
}

final class _MergedRestrictedPluginAccess implements PluginWorkAccess {
  _MergedRestrictedPluginAccess(
    this._inner, {
    required this.allowSave,
    required this.allowBookmark,
  });

  final PluginWorkAccess _inner;
  final bool allowSave;
  final bool allowBookmark;

  @override
  bool get active => _inner.active;

  @override
  String get workId => _inner.workId;

  @override
  List<String> get detailTags => _inner.detailTags;

  @override
  String? originalImageUrl(String handle) => _inner.originalImageUrl(handle);

  @override
  Future<void> verifyVideoDownload() => allowSave
      ? _inner.verifyVideoDownload()
      : Future<void>.error(
          StateError('Plugin download disabled after duplicate merge.'),
        );

  @override
  http.Client openVideoClient() => allowSave
      ? _inner.openVideoClient()
      : throw StateError('Plugin download disabled after duplicate merge.');

  @override
  bool get canBookmark => allowBookmark && _inner.canBookmark;

  @override
  bool get canSaveLocally => allowSave && _inner.canSaveLocally;

  @override
  String? get reusableMediaUrl => _inner.reusableMediaUrl;

  @override
  String? get reusablePreviewUrl => _inner.reusablePreviewUrl;

  @override
  Object get cacheScope => _inner.cacheScope;

  @override
  bool get hasGallery => _inner.hasGallery;

  @override
  Future<Uint8List> readImage(String handle, bool Function() stillNeeded) =>
      _inner.readImage(handle, stillNeeded);

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) =>
      _inner.gallery(stillNeeded);
}

/// 将秒数格式化为 `MM:SS` 或 `H:MM:SS`（>= 3600s）；无效或非正数返回 `null`。
String? formatMediaDuration(int? seconds) {
  if (seconds == null || seconds <= 0 || seconds > _maxDurationSeconds) {
    return null;
  }
  String two(int value) => value.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return '$hours:${two(minutes)}:${two(secs)}';
  }
  return '${two(minutes)}:${two(secs)}';
}

const int _maxDateTimeMilliseconds = 8640000000000000;
const int _maxDurationSeconds = 1 << 30;

final _integerStringRegex = RegExp(r'^\d+$');
final _dashDateOnlyRegex = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$');
final _slashDateOnlyRegex = RegExp(r'^(\d{4})/(\d{1,2})/(\d{1,2})$');
final _cjkDateOnlyRegex = RegExp(r'^(\d{4})年(\d{1,2})月(\d{1,2})日$');
// DateTime.tryParse 会把越界时刻自动进位，先限制时分秒和偏移量。
final _isoDateTimeRegex = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[T ](?:[01]\d|2[0-3]):[0-5]\d'
  r'(?::[0-5]\d(?:[.,]\d+)?)?(?: ?(?:[Zz]|[+-](?:[01]\d|2[0-3])(?::?[0-5]\d)?))?$',
);
final _twitterDateRegex = RegExp(
  r'^(?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s+)?(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})\s+([+-]\d{2}:?\d{2}|GMT|UTC|UT|Z)\s+(\d{4})$',
  caseSensitive: false,
);
final _rfc2822DateRegex = RegExp(
  r'^(?:(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),?\s+)?(\d{1,2})\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{4})\s+(\d{2}):(\d{2})(?::(\d{2}))?\s+([+-]\d{2}:?\d{2}|GMT|UTC|UT|Z|[ECMP][SD]T)$',
  caseSensitive: false,
);
const Map<String, int> _monthByName = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

final _numericDurationRegex = RegExp(r'^[-+]?\d+(?:\.\d+)?$');
final _mmSsDurationRegex = RegExp(r'^(\d+):(\d{2})$');
final _hhMmSsDurationRegex = RegExp(r'^(\d+):(\d{2}):(\d{2})$');
final _isoDurationRegex = RegExp(
  r'^P(?:(\d+)D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$',
  caseSensitive: false,
);

bool _isValidPublishedYear(int year) =>
    year >= 1990 && year <= DateTime.now().year + 2;

bool _isValidCalendarDate(int year, int month, int day) {
  if (!_isValidPublishedYear(year) ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > 31) {
    return false;
  }
  final check = DateTime.utc(year, month, day);
  return check.year == year && check.month == month && check.day == day;
}

int? _parseTimezoneOffsetMinutes(String raw) {
  final tz = raw.toUpperCase();
  switch (tz) {
    case 'GMT':
    case 'UTC':
    case 'UT':
    case 'Z':
      return 0;
    case 'EDT':
      return -4 * 60;
    case 'EST':
    case 'CDT':
      return -5 * 60;
    case 'CST':
    case 'MDT':
      return -6 * 60;
    case 'MST':
    case 'PDT':
      return -7 * 60;
    case 'PST':
      return -8 * 60;
  }
  if (!tz.startsWith('+') && !tz.startsWith('-')) return null;
  final sign = tz.startsWith('-') ? -1 : 1;
  final digits = tz.substring(1).replaceAll(':', '');
  if (digits.length != 4) return null;
  final hours = int.tryParse(digits.substring(0, 2));
  final minutes = int.tryParse(digits.substring(2, 4));
  if (hours == null || minutes == null || hours > 23 || minutes > 59) {
    return null;
  }
  return sign * (hours * 60 + minutes);
}

({DateTime? date, bool dateOnly}) _buildRfcUtcDate({
  required int year,
  required int month,
  required int day,
  required int hour,
  required int minute,
  required int second,
  required String tzRaw,
}) {
  if (!_isValidCalendarDate(year, month, day) ||
      hour < 0 ||
      hour > 23 ||
      minute < 0 ||
      minute > 59 ||
      second < 0 ||
      second > 59) {
    return (date: null, dateOnly: false);
  }
  final offsetMinutes = _parseTimezoneOffsetMinutes(tzRaw);
  if (offsetMinutes == null) return (date: null, dateOnly: false);
  final utc = DateTime.utc(year, month, day, hour, minute, second)
      .subtract(Duration(minutes: offsetMinutes));
  if (!_isValidPublishedYear(utc.year)) {
    return (date: null, dateOnly: false);
  }
  return (date: utc, dateOnly: false);
}

/// 宽松解析各站返回的发布时间，并区分纯日期（[dateOnly] = true）与带时刻时间戳。
/// 无法确认、年份越界或 epoch-0 输入均返回 `(date: null, dateOnly: false)`。
({DateTime? date, bool dateOnly}) parseFlexiblePublishedDate(Object? raw) {
  if (raw == null) return (date: null, dateOnly: false);
  if (raw is num) {
    if (!raw.isFinite || raw <= 0) return (date: null, dateOnly: false);
    final msDouble = raw >= 1000000000000 ? raw : raw * 1000;
    if (msDouble < 0 || msDouble > _maxDateTimeMilliseconds) {
      return (date: null, dateOnly: false);
    }
    final dt = DateTime.fromMillisecondsSinceEpoch(
      msDouble.round(),
      isUtc: true,
    );
    if (!_isValidPublishedYear(dt.year)) return (date: null, dateOnly: false);
    return (date: dt, dateOnly: false);
  }
  if (raw is! String) return (date: null, dateOnly: false);
  final text = raw.trim();
  if (text.isEmpty) return (date: null, dateOnly: false);

  if (_integerStringRegex.hasMatch(text)) {
    final numeric = int.tryParse(text);
    if (numeric == null || numeric <= 0) return (date: null, dateOnly: false);
    final ms = numeric >= 1000000000000 ? numeric : numeric * 1000;
    if (ms > _maxDateTimeMilliseconds) return (date: null, dateOnly: false);
    final dt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    if (!_isValidPublishedYear(dt.year)) return (date: null, dateOnly: false);
    return (date: dt, dateOnly: false);
  }

  final dateMatch = _dashDateOnlyRegex.firstMatch(text) ??
      _slashDateOnlyRegex.firstMatch(text) ??
      _cjkDateOnlyRegex.firstMatch(text);
  if (dateMatch != null) {
    final year = int.parse(dateMatch.group(1)!);
    final month = int.parse(dateMatch.group(2)!);
    final day = int.parse(dateMatch.group(3)!);
    if (!_isValidCalendarDate(year, month, day)) {
      return (date: null, dateOnly: false);
    }
    return (date: DateTime.utc(year, month, day), dateOnly: true);
  }

  final twitterMatch = _twitterDateRegex.firstMatch(text);
  if (twitterMatch != null) {
    final month = _monthByName[twitterMatch.group(1)!.toLowerCase()];
    if (month == null) return (date: null, dateOnly: false);
    return _buildRfcUtcDate(
      year: int.parse(twitterMatch.group(7)!),
      month: month,
      day: int.parse(twitterMatch.group(2)!),
      hour: int.parse(twitterMatch.group(3)!),
      minute: int.parse(twitterMatch.group(4)!),
      second: int.parse(twitterMatch.group(5)!),
      tzRaw: twitterMatch.group(6)!,
    );
  }

  final rfcMatch = _rfc2822DateRegex.firstMatch(text);
  if (rfcMatch != null) {
    final month = _monthByName[rfcMatch.group(2)!.toLowerCase()];
    if (month == null) return (date: null, dateOnly: false);
    final secondRaw = rfcMatch.group(6);
    return _buildRfcUtcDate(
      year: int.parse(rfcMatch.group(3)!),
      month: month,
      day: int.parse(rfcMatch.group(1)!),
      hour: int.parse(rfcMatch.group(4)!),
      minute: int.parse(rfcMatch.group(5)!),
      second: secondRaw == null ? 0 : int.parse(secondRaw),
      tzRaw: rfcMatch.group(7)!,
    );
  }

  final isoMatch = _isoDateTimeRegex.firstMatch(text);
  if (isoMatch != null &&
      _isValidCalendarDate(
        int.parse(isoMatch.group(1)!),
        int.parse(isoMatch.group(2)!),
        int.parse(isoMatch.group(3)!),
      )) {
    final iso = DateTime.tryParse(text);
    if (iso != null) {
      final utc = iso.toUtc();
      if (_isValidPublishedYear(utc.year)) {
        return (date: utc, dateOnly: false);
      }
    }
  }

  return (date: null, dateOnly: false);
}

/// 仅当条目的发布时间已经源站核验且有效时返回 `YYYY-MM-DD`；否则返回 `null`。
String? formatVerifiedPublishedDate(FeedItem item) {
  if (!item.hasVerifiedPublishedAt ||
      item.publishedAt.millisecondsSinceEpoch <= 0) {
    return null;
  }
  final d = item.publishedAtDateOnly
      ? item.publishedAt.toUtc()
      : item.publishedAt.toLocal();
  final year = d.year.toString().padLeft(4, '0');
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

int? _positiveDuration(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return null;
  if (seconds > _maxDurationSeconds) return null;
  final rounded = seconds.round();
  return rounded < 1 ? 1 : rounded;
}

/// 解析数值秒数、`MM:SS`、`HH:MM:SS` 或 ISO 8601（如 `PT12M3S`）时长文本。
/// 非正数或格式异常一律返回 `null`。
int? parseDurationSecondsText(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    return _positiveDuration(raw.toDouble());
  }
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;

  if (_numericDurationRegex.hasMatch(text)) {
    final parsed = double.tryParse(text);
    if (parsed == null) return null;
    return _positiveDuration(parsed);
  }

  final hhMmSs = _hhMmSsDurationRegex.firstMatch(text);
  if (hhMmSs != null) {
    final hours = double.parse(hhMmSs.group(1)!);
    final minutes = int.parse(hhMmSs.group(2)!);
    final seconds = int.parse(hhMmSs.group(3)!);
    if (minutes >= 60 || seconds >= 60) return null;
    return _positiveDuration(hours * 3600 + minutes * 60 + seconds);
  }

  final mmSs = _mmSsDurationRegex.firstMatch(text);
  if (mmSs != null) {
    final minutes = double.parse(mmSs.group(1)!);
    final seconds = int.parse(mmSs.group(2)!);
    if (seconds >= 60) return null;
    return _positiveDuration(minutes * 60 + seconds);
  }

  final iso = _isoDurationRegex.firstMatch(text);
  if (iso != null && !text.toUpperCase().endsWith('T')) {
    double part(int index) => double.parse(iso.group(index) ?? '0');
    return _positiveDuration(
      part(1) * 86400 + part(2) * 3600 + part(3) * 60 + part(4),
    );
  }

  return null;
}
