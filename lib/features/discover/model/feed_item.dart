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
    this.authorAvatarUrl,
    this.originSourceUrl,
    FeedAuthorRole? authorRole,
    this.title,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.sourceLabelOverride,
    this.pixivXRestrict,
    this.pixivPageCount,
    this.durationSeconds,
    this.hasExplicitAdultRating = false,
  }) : _authorRole = authorRole;

  /// 全局唯一的 id，格式为“来源:原始标识”，用于去重。
  final String id;
  final SourceId source;
  final MediaKind kind;
  final ContentRating rating;

  /// 图片是原图地址；视频是播放地址。Hanime1 仅保存 pageUrl，点击播放时才解析，此处为空。
  final String mediaUrl;

  /// 原帖或原作品的网页地址，用于在原站打开，也用于记录来源。
  final String pageUrl;

  /// 可选外部原作，仅用于展示与复制，不替代作品页、鉴权或去重依据。
  final String? originSourceUrl;
  final String authorName;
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

  /// 来源对单条作品给出的明确成人分级。请求成人榜、启发式风险分数
  /// 和通用的「隐藏」标签能保守地隐藏条目，但不证明它属于仅 R-18。
  final bool hasExplicitAdultRating;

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
  FeedItem fillMissingMetadata(FeedItem other) {
    if (identical(this, other) ||
        id != other.id ||
        kind != other.kind ||
        source != other.source ||
        pageUrl.isEmpty ||
        pageUrl != other.pageUrl) {
      return this;
    }
    final takeAuthor = authorRole == FeedAuthorRole.unknown &&
        other.authorRole != FeedAuthorRole.unknown;
    final compatibleAuthor = takeAuthor ||
        (authorRole != FeedAuthorRole.unknown &&
            authorRole == other.authorRole &&
            displayAuthorName == other.displayAuthorName);
    final avatar = takeAuthor
        ? other.authorAvatarUrl
        : authorAvatarUrl ?? (compatibleAuthor ? other.authorAvatarUrl : null);
    final workTitle = title?.trim().isNotEmpty == true ? title : other.title;
    final origin = originSourceUrl ?? other.originSourceUrl;
    final pages = pixivPageCount ?? other.pixivPageCount;
    final duration = durationSeconds ?? other.durationSeconds;
    if (!takeAuthor &&
        avatar == authorAvatarUrl &&
        workTitle == title &&
        origin == originSourceUrl &&
        pages == pixivPageCount &&
        duration == durationSeconds) {
      return this;
    }
    return _copy(
      rating: rating,
      pixivXRestrict: pixivXRestrict,
      hasExplicitAdultRating: hasExplicitAdultRating,
      newAuthor: takeAuthor ? other : null,
      avatar: avatar,
      workTitle: workTitle,
      origin: origin,
      pages: pages,
      duration: duration,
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
    return fillMissingMetadata(other)._copy(
      rating: restrict == 2 ? ContentRating.adult : stricter,
      pixivXRestrict: restrict,
      hasExplicitAdultRating:
          hasExplicitAdultRating || other.hasExplicitAdultRating,
      mergedTags: List.unmodifiable({...tags, ...other.tags}),
    );
  }

  FeedItem _copy({
    required ContentRating rating,
    required int? pixivXRestrict,
    required bool hasExplicitAdultRating,
    FeedItem? newAuthor,
    String? avatar,
    String? workTitle,
    String? origin,
    int? pages,
    int? duration,
    List<String>? mergedTags,
  }) {
    return FeedItem(
      id: id,
      source: source,
      kind: kind,
      rating: rating,
      mediaUrl: mediaUrl,
      pageUrl: pageUrl,
      authorName: newAuthor?.authorName ?? authorName,
      authorRole: newAuthor?.authorRole ?? authorRole,
      originSourceUrl: origin ?? originSourceUrl,
      tags: mergedTags ?? tags,
      publishedAt: publishedAt,
      authorAvatarUrl: newAuthor != null ? avatar : avatar ?? authorAvatarUrl,
      title: workTitle ?? title,
      thumbnailUrl: thumbnailUrl,
      width: width,
      height: height,
      sourceLabelOverride: sourceLabelOverride,
      pixivXRestrict: pixivXRestrict,
      pixivPageCount: pages ?? pixivPageCount,
      durationSeconds: duration ?? durationSeconds,
      hasExplicitAdultRating: hasExplicitAdultRating,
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

/// 将秒数格式化为 `MM:SS` 或 `H:MM:SS`（>= 3600s）；无效或非正数返回 `null`。
String? formatMediaDuration(int? seconds) {
  if (seconds == null || seconds <= 0) return null;
  String two(int value) => value.toString().padLeft(2, '0');
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return '$hours:${two(minutes)}:${two(secs)}';
  }
  return '${two(minutes)}:${two(secs)}';
}
