import '../model/source_capabilities.dart';
import 'feed_source.dart';

enum HanimeFeedFailureKind {
  accessDenied,
  rateLimited,
  timeout,
  connection,
  pageFormat,
  pageUnavailable,
  detailsUnavailable,
  cursorExpired,
}

enum HanimeFeedStage { listing, details }

/// Closed-set messages for Hanime feed diagnostics. No response body, URL or
/// transport exception is stored here or used to generate the displayed text.
class HanimeFeedFailure extends FeedSourceException {
  const HanimeFeedFailure(
    this.hanimeKind, {
    this.stage = HanimeFeedStage.listing,
    super.httpStatus,
  }) : super('Hanime1 读取失败。');

  final HanimeFeedFailureKind hanimeKind;
  final HanimeFeedStage stage;

  @override
  FeedFailureKind get kind => switch (hanimeKind) {
        HanimeFeedFailureKind.accessDenied => httpStatus == 401
            ? FeedFailureKind.authExpired
            : FeedFailureKind.accessDenied,
        HanimeFeedFailureKind.rateLimited => FeedFailureKind.rateLimited,
        HanimeFeedFailureKind.timeout => FeedFailureKind.timeout,
        HanimeFeedFailureKind.connection => FeedFailureKind.network,
        HanimeFeedFailureKind.pageFormat => FeedFailureKind.parseError,
        HanimeFeedFailureKind.pageUnavailable => FeedFailureKind.serverError,
        HanimeFeedFailureKind.detailsUnavailable =>
          FeedFailureKind.detailsUnavailable,
        HanimeFeedFailureKind.cursorExpired => FeedFailureKind.cursorExpired,
      };

  HanimeFeedFailure atDetails() => HanimeFeedFailure(
        hanimeKind,
        stage: HanimeFeedStage.details,
        httpStatus: httpStatus,
      );

  String get displayMessage {
    final phase = stage == HanimeFeedStage.listing ? '列表' : '作品详情';
    return switch (hanimeKind) {
      HanimeFeedFailureKind.accessDenied => '站点拒绝访问或需要网页验证。',
      HanimeFeedFailureKind.rateLimited => '请求过于频繁，请稍后重试。',
      HanimeFeedFailureKind.timeout => '$phase读取超时，请稍后重试。',
      HanimeFeedFailureKind.connection => '无法连接站点，请检查网络。',
      HanimeFeedFailureKind.pageFormat => '无法识别$phase格式，请稍后重试。',
      HanimeFeedFailureKind.pageUnavailable => '站点暂时无法返回$phase，请稍后重试。',
      HanimeFeedFailureKind.detailsUnavailable => '作品详情暂时无法核验，请稍后重试。',
      HanimeFeedFailureKind.cursorExpired => '浏览位置已过期，请刷新。',
    };
  }
}
