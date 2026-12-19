import '../model/source_capabilities.dart';
import 'feed_source.dart';

enum HanimeFeedFailureKind {
  verificationRequired,
  accessDenied,
  rateLimited,
  timeout,
  /// The device has no usable network (for example Cronet's
  /// `ERROR_INTERNET_DISCONNECTED`).
  offline,
  /// The request reached the transport layer but failed before an HTTP
  /// response (for example TLS, proxy, or another Cronet transport error).
  transport,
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
        HanimeFeedFailureKind.verificationRequired =>
          FeedFailureKind.accessDenied,
        HanimeFeedFailureKind.accessDenied => httpStatus == 401
            ? FeedFailureKind.authExpired
            : FeedFailureKind.accessDenied,
        HanimeFeedFailureKind.rateLimited => FeedFailureKind.rateLimited,
        HanimeFeedFailureKind.timeout => FeedFailureKind.timeout,
        HanimeFeedFailureKind.offline => FeedFailureKind.network,
        HanimeFeedFailureKind.transport => FeedFailureKind.network,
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

  String get phase => stage == HanimeFeedStage.listing ? '列表' : '作品详情';

  bool get needsVerification =>
      hanimeKind == HanimeFeedFailureKind.verificationRequired;

  @override
  String get message => 'Hanime1 $displayMessage';

  String get displayMessage {
    return switch (hanimeKind) {
      HanimeFeedFailureKind.verificationRequired => '站点需要你手动完成验证',
      HanimeFeedFailureKind.accessDenied when httpStatus == 403 =>
        '$phase访问被拒（HTTP 403）',
      HanimeFeedFailureKind.accessDenied => '$phase访问受限或需要网页验证，请稍后重试。',
      HanimeFeedFailureKind.rateLimited => '请求过于频繁',
      HanimeFeedFailureKind.timeout => '$phase读取超时，请稍后重试。',
      HanimeFeedFailureKind.offline => '设备当前离线，请检查网络连接。',
      HanimeFeedFailureKind.transport => 'TLS/代理/传输失败，请稍后重试。',
      HanimeFeedFailureKind.connection => '无法连接站点，请检查网络。',
      HanimeFeedFailureKind.pageFormat => '无法识别$phase格式，请稍后重试。',
      HanimeFeedFailureKind.pageUnavailable => '站点暂时无法返回$phase，请稍后重试。',
      HanimeFeedFailureKind.detailsUnavailable => '作品详情暂时无法核验，请稍后重试。',
      HanimeFeedFailureKind.cursorExpired => '浏览位置已过期，请刷新。',
    };
  }
}
