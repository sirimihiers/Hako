import 'package:material_ui/material_ui.dart';

import '../../design_system/primitives/hako_button.dart';
import '../../shared/states/channel_empty_state.dart';
import 'data/content_rules.dart';
import 'data/feed_source.dart';
import 'data/hanime_feed_failure.dart';
import 'feed_controller.dart';
import 'hanime_verification_page.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';

String? singleHanimeSourceKey(FeedController controller) {
  final sources = controller.sources;
  if (sources.length != 1) return null;
  final capabilities = sources.single.capabilities;
  if (!capabilities.usesHanimePlayer ||
      capabilities.remoteSortKind != SourceRemoteSortKind.hanimeSortAndRank) {
    return null;
  }
  return sources.single.key;
}

/// Empty presentation for a single Hanime results view. It never exposes
/// withheld work metadata and can only change ordinary browse filters.
class HanimeEmptyCard extends StatelessWidget {
  const HanimeEmptyCard({
    super.key,
    required this.controller,
    required this.sourceKey,
    this.nsfwFilter,
    this.onShowNsfw,
    this.onResetFilters,
    this.onRefresh,
    this.onVerify,
    this.postVerificationFailed = false,
  });

  final FeedController controller;
  final String sourceKey;
  final NsfwFilter? nsfwFilter;
  final VoidCallback? onShowNsfw;
  final VoidCallback? onResetFilters;
  final VoidCallback? onRefresh;
  final VoidCallback? onVerify;
  final bool postVerificationFailed;

  @override
  Widget build(BuildContext context) {
    final error = controller.errors[sourceKey];
    final failed = error != null;
    final availability = controller.availabilityForSource(sourceKey);
    final uncertain = failed || availability == FeedAvailability.incomplete;
    final more = controller.hasMore;
    final hiddenBySfwFilter = !failed &&
        nsfwFilter == NsfwFilter.sfwOnly &&
        controller
            .itemsFor(NsfwFilter.includeNsfw)
            .any((item) => item.rating == ContentRating.adult);
    final hanimeError = error is HanimeFeedFailure ? error : null;
    final showPostVerificationRefusal = postVerificationFailed &&
        hanimeError != null &&
        (hanimeError.needsVerification ||
            (hanimeError.hanimeKind == HanimeFeedFailureKind.accessDenied &&
                hanimeError.httpStatus == 403));
    final message = failed
        ? (hanimeError != null
            ? (showPostVerificationRefusal
                ? 'Hanime1：$postVerificationRefusalMessage'
                : 'Hanime1：${hanimeError.displayMessage}')
            : 'Hanime1 暂时无法读取或核验结果。可能是站点拒绝访问或请求失败，请稍后重试。')
        : hiddenBySfwFilter
            ? (more ? '成人内容已隐藏；切换 NSFW 或加载更多。' : '当前隐藏了成人内容；切换 NSFW 查看。')
            : switch (availability) {
                FeedAvailability.upstreamEmpty =>
                  more ? '本页暂无结果；可加载更多。' : '当前分类暂无结果。',
                FeedAvailability.candidates =>
                  more ? '当前筛选无可展示作品；可加载更多。' : '当前筛选无可展示作品。',
                FeedAvailability.incomplete => '部分结果无法核验，暂不可展示。',
                null => '暂无可展示结果。',
              };
    final String primaryLabel;
    final VoidCallback? primaryAction;
    if (failed) {
      if (hanimeError != null && hanimeError.needsVerification) {
        primaryLabel = '前往验证';
        primaryAction = onVerify ?? () => controller.retrySource(sourceKey);
      } else if (hanimeError != null &&
          hanimeError.hanimeKind == HanimeFeedFailureKind.accessDenied &&
          hanimeError.httpStatus == 403) {
        primaryLabel = hanimeError.stage == HanimeFeedStage.listing
            ? '稍后重试当前列表'
            : '重新核验当前作品';
        primaryAction = () => controller.retrySource(sourceKey);
      } else if (hanimeError != null &&
          hanimeError.hanimeKind == HanimeFeedFailureKind.rateLimited) {
        primaryLabel = '暂停自动请求，稍后重试';
        primaryAction = () => controller.retrySource(sourceKey);
      } else {
        primaryLabel = '重试';
        primaryAction = () => controller.retrySource(sourceKey);
      }
    } else {
      primaryLabel = uncertain
          ? '重试'
          : more
              ? '加载更多'
              : '刷新';
      primaryAction = uncertain || !more
          ? (onRefresh ?? controller.refresh)
          : controller.loadMore;
    }
    return ChannelEmptyCard(
      code: uncertain ? 'Hanime1 // RETRY' : 'Hanime1 // EMPTY',
      message: message,
      action: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (hiddenBySfwFilter && onShowNsfw != null)
            FilledButton.tonal(
              style: channelTonalButtonStyle(context),
              onPressed: onShowNsfw,
              child: const Text('切换 NSFW 筛选'),
            ),
          FilledButton.tonal(
            style: channelTonalButtonStyle(context),
            onPressed: primaryAction,
            child: Text(primaryLabel),
          ),
          if (uncertain && more)
            OutlinedButton(
              onPressed: controller.loadMore,
              child: const Text('加载更多'),
            ),
          if (onResetFilters case final reset?)
            OutlinedButton(
              onPressed: reset,
              child: const Text('重置浏览筛选'),
            ),
        ],
      ),
    );
  }
}
