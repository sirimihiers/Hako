import 'package:flutter/foundation.dart' show immutable;

import 'feed_item.dart';

/// 身份认证方式（第 4 维：身份）。
enum SourceAuthKind {
  /// 无需登录或凭据即可匿名读取。
  none,

  /// 使用 OAuth2 Client Credentials（如 DeviantArt）。
  oauthClientCredentials,

  /// 使用内置网页同步的会话 Cookie（如 Pixiv）。
  inAppCookieSession,

  /// 优先使用会话 Cookie，支持镜像回退（如 X）。
  sessionOrMirror,
}

/// 分页机制（第 1 维：浏览）。
enum SourcePaginationMode {
  /// 单页加载，不支持继续翻页。
  none,

  /// 页码分页（如 page=1, 2... 或 pid=0, 1...）。
  pageNumber,

  /// 偏移量分页（offset）。
  offset,

  /// 游标或复合状态分页（如 Hanime1 联合浏览游标）。
  cursor,
}

/// 按来源实例判断署名展示，不从可编辑的自定义站名猜测。
enum SourcePresentation { social, aggregate, video, unknown }

/// 远端排序能力（第 3 维：筛选）。
enum SourceRemoteSortKind {
  /// 仅按默认顺序返回，无远端排序参数。
  none,

  /// Danbooru 原生站内排序（order:favcount 等）。
  danbooruTagOrder,

  /// Hanime1 站内排序与榜单（最新/日榜/周榜/月榜）。
  hanimeSortAndRank,

  /// Pixiv 排行榜周期（今日榜/本周榜）。
  pixivRankingMode,

  /// 单独的站方榜单实例，与普通标签检索的排序参数分开。
  booruRanking,
}

/// 来源运行健康状态（第 8 维：状态）。
enum SourceHealthStatus {
  /// 未发起过请求或尚无状态。
  idle,

  /// 正在请求中。
  loading,

  /// 请求成功并处于健康状态。
  healthy,

  /// 请求仅取得部分结果或存在部分失败（如 incomplete）。
  degraded,

  /// 缺少必要配置或登录态。
  unconfigured,

  /// 会话失效或鉴权被拒。
  authRequired,

  /// 请求失败。
  failing,
}

/// 统一的订阅源失败分类，用于控制器、状态展示、登录恢复与诊断记录。
enum FeedFailureKind {
  notConfigured,
  authExpired,
  accessDenied,
  rateLimited,
  timeout,
  network,
  parseError,
  serverError,
  cursorExpired,
  detailsUnavailable,
  unknown,
}

/// 单个订阅源在控制器中的统一运行状态快照（第 8 维：状态）。
@immutable
class SourceStatus {
  const SourceStatus({
    required this.sourceKey,
    required this.health,
    this.isLoading = false,
    this.hasMore = false,
    this.itemCount = 0,
    this.failureKind,
    this.httpStatus,
    this.errorMessage,
    this.retryable = true,
  });

  final String sourceKey;
  final SourceHealthStatus health;
  final bool isLoading;
  final bool hasMore;
  final int itemCount;
  final FeedFailureKind? failureKind;
  final int? httpStatus;
  final String? errorMessage;
  final bool retryable;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SourceStatus &&
        other.sourceKey == sourceKey &&
        other.health == health &&
        other.isLoading == isLoading &&
        other.hasMore == hasMore &&
        other.itemCount == itemCount &&
        other.failureKind == failureKind &&
        other.httpStatus == httpStatus &&
        other.errorMessage == errorMessage &&
        other.retryable == retryable;
  }

  @override
  int get hashCode => Object.hash(
        sourceKey,
        health,
        isLoading,
        hasMore,
        itemCount,
        failureKind,
        httpStatus,
        errorMessage,
        retryable,
      );
}

/// 订阅源 8 维不可变能力模型：覆盖浏览、搜索、筛选、身份、图片、视频、保存、状态。
@immutable
class SourceCapabilities {
  const SourceCapabilities({
    // 1. 浏览
    SourcePresentation? presentation,
    this.requiresSourceOrder = false,
    this.paginationMode = SourcePaginationMode.none,
    this.supportsIncrementalCache = false,
    // 2. 搜索
    this.supportsRemoteTagSearch = false,
    this.trustsRemoteTagAliases = false,
    this.supportsExcludeTags = false,
    // 3. 筛选
    this.remoteSortKind = SourceRemoteSortKind.none,
    this.supportsServerRating = true,
    this.supportsCategoryFilter = false,
    // 4. 身份
    this.authKind = SourceAuthKind.none,
    this.supportsInAppLoginRecovery = false,
    // 5. 图片
    this.supportsImageMedia = true,
    this.supportsLazyOriginalResolution = false,
    this.requiresMediaReferer = false,
    // 6. 视频
    this.supportsVideoMedia = false,
    this.usesHanimePlayer = false,
    // 7. 保存
    this.isOnlineOnly = false,
    this.supportsLocalSave = true,
    this.supportsOnlineBookmarks = false,
    // 8. 状态
    this.supportsDiagnostics = true,
    this.supportsPartialAvailability = false,
  }) : _presentation = presentation;

  // 1. 浏览
  final SourcePresentation? _presentation;
  SourcePresentation get presentation => _presentation ??
      (usesHanimePlayer ? SourcePresentation.video : SourcePresentation.unknown);

  /// 当前实例是否须保留站方顺序，而非仅仅支持切换远端排序。
  final bool requiresSourceOrder;
  final SourcePaginationMode paginationMode;
  final bool supportsIncrementalCache;

  // 2. 搜索
  final bool supportsRemoteTagSearch;
  final bool trustsRemoteTagAliases;
  final bool supportsExcludeTags;

  // 3. 筛选
  final SourceRemoteSortKind remoteSortKind;
  final bool supportsServerRating;
  final bool supportsCategoryFilter;

  // 4. 身份
  final SourceAuthKind authKind;
  final bool supportsInAppLoginRecovery;

  // 5. 图片
  final bool supportsImageMedia;
  final bool supportsLazyOriginalResolution;
  final bool requiresMediaReferer;

  // 6. 视频
  final bool supportsVideoMedia;
  final bool usesHanimePlayer;

  // 7. 保存
  final bool isOnlineOnly;
  final bool supportsLocalSave;
  final bool supportsOnlineBookmarks;

  // 8. 状态
  final bool supportsDiagnostics;
  final bool supportsPartialAvailability;

  bool get supportsPagination => paginationMode != SourcePaginationMode.none;
  bool get supportsRemoteSort => remoteSortKind != SourceRemoteSortKind.none;
  bool get requiresAuth => authKind != SourceAuthKind.none;
  bool get supportsBuiltInTagSearch => supportsRemoteTagSearch;
  bool get supportsOnlineBookmarkAction => supportsOnlineBookmarks;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SourceCapabilities &&
        other.presentation == presentation &&
        other.requiresSourceOrder == requiresSourceOrder &&
        other.paginationMode == paginationMode &&
        other.supportsIncrementalCache == supportsIncrementalCache &&
        other.supportsRemoteTagSearch == supportsRemoteTagSearch &&
        other.trustsRemoteTagAliases == trustsRemoteTagAliases &&
        other.supportsExcludeTags == supportsExcludeTags &&
        other.remoteSortKind == remoteSortKind &&
        other.supportsServerRating == supportsServerRating &&
        other.supportsCategoryFilter == supportsCategoryFilter &&
        other.authKind == authKind &&
        other.supportsInAppLoginRecovery == supportsInAppLoginRecovery &&
        other.supportsImageMedia == supportsImageMedia &&
        other.supportsLazyOriginalResolution ==
            supportsLazyOriginalResolution &&
        other.requiresMediaReferer == requiresMediaReferer &&
        other.supportsVideoMedia == supportsVideoMedia &&
        other.usesHanimePlayer == usesHanimePlayer &&
        other.isOnlineOnly == isOnlineOnly &&
        other.supportsLocalSave == supportsLocalSave &&
        other.supportsOnlineBookmarks == supportsOnlineBookmarks &&
        other.supportsDiagnostics == supportsDiagnostics &&
        other.supportsPartialAvailability == supportsPartialAvailability;
  }

  @override
  int get hashCode => Object.hashAll([
        presentation,
        requiresSourceOrder,
        paginationMode,
        supportsIncrementalCache,
        supportsRemoteTagSearch,
        trustsRemoteTagAliases,
        supportsExcludeTags,
        remoteSortKind,
        supportsServerRating,
        supportsCategoryFilter,
        authKind,
        supportsInAppLoginRecovery,
        supportsImageMedia,
        supportsLazyOriginalResolution,
        requiresMediaReferer,
        supportsVideoMedia,
        usesHanimePlayer,
        isOnlineOnly,
        supportsLocalSave,
        supportsOnlineBookmarks,
        supportsDiagnostics,
        supportsPartialAvailability,
      ]);
}

/// 按 [SourceId] 返回默认能力声明；共享 [SourceId.custom] 的实例应在适配器上显式覆写。
SourceCapabilities defaultCapabilitiesFor(SourceId id) => switch (id) {
      SourceId.danbooru => const SourceCapabilities(
          presentation: SourcePresentation.aggregate,
          paginationMode: SourcePaginationMode.pageNumber,
          supportsRemoteTagSearch: true,
          trustsRemoteTagAliases: true,
          supportsExcludeTags: true,
          remoteSortKind: SourceRemoteSortKind.danbooruTagOrder,
          supportsVideoMedia: true,
        ),
      SourceId.sakugabooru => const SourceCapabilities(
          presentation: SourcePresentation.aggregate,
          paginationMode: SourcePaginationMode.pageNumber,
          supportsRemoteTagSearch: true,
          trustsRemoteTagAliases: true,
          supportsExcludeTags: true,
          supportsVideoMedia: true,
        ),
      SourceId.hanime => const SourceCapabilities(
          paginationMode: SourcePaginationMode.cursor,
          supportsIncrementalCache: true,
          supportsRemoteTagSearch: true,
          trustsRemoteTagAliases: true,
          remoteSortKind: SourceRemoteSortKind.hanimeSortAndRank,
          supportsCategoryFilter: true,
          supportsImageMedia: false,
          supportsVideoMedia: true,
          usesHanimePlayer: true,
          isOnlineOnly: true,
          supportsLocalSave: false,
          supportsOnlineBookmarks: true,
          supportsPartialAvailability: true,
        ),
      SourceId.hanimeBookmarks => const SourceCapabilities(
          paginationMode: SourcePaginationMode.pageNumber,
          supportsIncrementalCache: true,
          supportsImageMedia: false,
          supportsVideoMedia: true,
          usesHanimePlayer: true,
          isOnlineOnly: true,
          supportsLocalSave: false,
        ),
      SourceId.bluesky => const SourceCapabilities(
          presentation: SourcePresentation.social,
          supportsVideoMedia: true,
        ),
      SourceId.deviantArt => const SourceCapabilities(
          presentation: SourcePresentation.social,
          paginationMode: SourcePaginationMode.offset,
          authKind: SourceAuthKind.oauthClientCredentials,
        ),
      SourceId.browser || SourceId.custom => const SourceCapabilities(),
    };

/// 以 [SourceId] 标识的向后兼容能力查询。共享 [SourceId.custom] 的频道由实际适配器或订阅决定。
extension SourceIdCapabilities on SourceId {
  bool get supportsBuiltInTagSearch =>
      defaultCapabilitiesFor(this).supportsRemoteTagSearch;

  bool get usesHanimePlayer => defaultCapabilitiesFor(this).usesHanimePlayer;

  /// 条目只支持在线播放。下载入口仍需独立检查 URL 和内容规则。
  bool get isOnlineOnly => defaultCapabilitiesFor(this).isOnlineOnly;

  bool get supportsOnlineBookmarkAction =>
      defaultCapabilitiesFor(this).supportsOnlineBookmarks;
}
