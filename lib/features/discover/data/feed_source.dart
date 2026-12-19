import '../model/feed_item.dart';
import '../model/source_capabilities.dart';

/// Only reported by sources able to distinguish their upstream result from a
/// locally filtered page. Ordered from weakest to strongest evidence.
enum FeedAvailability { upstreamEmpty, candidates, incomplete }

/// 仅供安全复核：保留无可信媒体的记录和常规适配器无法表达的标签。
/// 不携带 URL、作者或媒体，也不代表可展示的来源归属。
class FeedSafetyEvidence {
  const FeedSafetyEvidence({
    required this.itemId,
    required this.tags,
    required this.rating,
    this.hasExplicitAdultRating = false,
  });

  final String itemId;
  final List<String> tags;
  final ContentRating rating;
  final bool hasExplicitAdultRating;
}

/// 一页结果。nextCursor 为空表示没有更多内容。
class FeedPage {
  const FeedPage({
    required this.items,
    this.nextCursor,
    this.availability,
    this.partialFailure,
    this.detachedEvidence = const [],
  });

  final List<FeedItem> items;
  final List<FeedSafetyEvidence> detachedEvidence;
  final String? nextCursor;
  final FeedAvailability? availability;

  /// 已核验结果可以显示，但必须停止自动翻页，等用户重试本次游标。
  final FeedSourceException? partialFailure;
}

/// 来源返回的错误：网络失败、接口返回异常，或者缺少配置。
class FeedSourceException implements Exception {
  const FeedSourceException(
    this.message, {
    this.notConfigured = false,
    this.httpStatus,
    this.failureKind,
    this.retryable,
  });

  final String message;
  final int? httpStatus;

  /// 为 true 表示缺少配置（例如没有 API 凭据或没有添加画师），界面应提示去配置，而不是报错。
  final bool notConfigured;

  /// 显式声明的失败分类；为空时由 [notConfigured] 与 [httpStatus] 推导。
  final FeedFailureKind? failureKind;

  /// 显式声明是否可重试；为空时由 [kind] 推导。
  final bool? retryable;

  FeedFailureKind get kind {
    if (failureKind != null) return failureKind!;
    if (notConfigured) return FeedFailureKind.notConfigured;
    final status = httpStatus;
    if (status == 401) return FeedFailureKind.authExpired;
    if (status == 403) return FeedFailureKind.accessDenied;
    if (status == 429) return FeedFailureKind.rateLimited;
    if (status == 408 || status == 504) return FeedFailureKind.timeout;
    if (status != null && status >= 500) return FeedFailureKind.serverError;
    return FeedFailureKind.unknown;
  }

  bool get isRetryable {
    if (retryable != null) return retryable!;
    return switch (kind) {
      FeedFailureKind.notConfigured || FeedFailureKind.authExpired => false,
      _ => true,
    };
  }

  SourceHealthStatus get healthStatus => switch (kind) {
        FeedFailureKind.notConfigured => SourceHealthStatus.unconfigured,
        FeedFailureKind.authExpired ||
        FeedFailureKind.accessDenied =>
          SourceHealthStatus.authRequired,
        _ => SourceHealthStatus.failing,
      };

  @override
  String toString() => message;
}

/// 每个来源实现一个适配器。界面只通过 [fetchPage] 取数据。
abstract class FeedSource {
  SourceId get id;

  /// 同一 [SourceId] 下可能有多个实例（多个自定义 Booru、多个 Pixiv 频道），
  /// [FeedController] 用这个 key 区分分页游标和错误。默认就是来源 id。
  String get key => id.name;

  /// Canonical request group, independent of query, subscription or channel.
  String get requestSiteKey {
    if (key.startsWith('pixiv:')) return 'pixiv.net';
    if (key.startsWith('x:')) return 'x.com';
    return switch (id) {
      SourceId.danbooru => 'danbooru.donmai.us',
      SourceId.sakugabooru => 'sakugabooru.com',
      SourceId.hanime || SourceId.hanimeBookmarks => 'hanime1.me',
      SourceId.deviantArt => 'deviantart.com',
      SourceId.bluesky => 'bsky.app',
      SourceId.browser || SourceId.custom => key,
    };
  }

  /// 来源的 8 维能力声明。默认由 [id] 推导，共享 [SourceId.custom] 的实例应显式覆写。
  SourceCapabilities get capabilities => defaultCapabilitiesFor(id);

  /// 来源的界面与日志显示名称。
  String get displayName => id.label;

  /// 拉取一页。cursor 为 null 表示第一页。
  Future<FeedPage> fetchPage({String? cursor});

  /// 取消当前正在进行的请求（如果有）。
  void cancelActiveRequests() {}

  /// 释放来源持有的资源与活跃请求，默认调用 [cancelActiveRequests]。
  void dispose() => cancelActiveRequests();

  /// 使来源内部缓存失效（如果有）。
  void invalidateCache() {}
}
