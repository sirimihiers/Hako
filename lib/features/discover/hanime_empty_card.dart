import 'package:material_ui/material_ui.dart';

import '../../shared/states/channel_empty_state.dart';
import 'data/content_rules.dart';
import 'data/feed_source.dart';
import 'data/hanime_feed_failure.dart';
import 'feed_controller.dart';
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
  });

  final FeedController controller;
  final String sourceKey;
  final NsfwFilter? nsfwFilter;
  final VoidCallback? onShowNsfw;
  final VoidCallback? onResetFilters;
  final VoidCallback? onRefresh;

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
    final message = failed
        ? (error is HanimeFeedFailure
            ? 'Hanime1：${error.displayMessage}'
            : 'Hanime1 暂时无法读取或核验结果。可能是站点拒绝访问或请求失败，请稍后重试。')
        : hiddenBySfwFilter
            ? (more
                ? '已加载的 Hanime1 结果经内容核验及当前筛选后，没有可展示的作品。当前隐藏了成人内容，可在顶栏切换 NSFW 筛选查看，或继续查看后续页。'
                : 'Hanime1 返回了结果，但经内容核验及当前筛选后，没有可展示的作品。当前隐藏了成人内容，可在顶栏切换 NSFW 筛选查看。')
            : switch (availability) {
                FeedAvailability.upstreamEmpty => more
                    ? 'Hanime1 本页未返回作品，还可以继续查看后续页。'
                    : 'Hanime1 在当前搜索或分类下未返回作品。',
                FeedAvailability.candidates => more
                    ? '已加载的 Hanime1 结果经内容核验及当前筛选后，没有可展示的作品。还可以继续查看后续页。'
                    : 'Hanime1 返回了结果，但经内容核验及当前筛选后，没有可展示的作品。',
                FeedAvailability.incomplete =>
                  '部分 Hanime1 结果暂时无法核验，尚不能确认是否有可展示的作品。',
                null => '暂时没有可展示的 Hanime1 结果。',
              };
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
              onPressed: onShowNsfw,
              child: const Text('切换 NSFW 筛选'),
            ),
          FilledButton.tonal(
            onPressed: failed
                ? () => controller.retrySource(sourceKey)
                : uncertain || !more
                    ? (onRefresh ?? controller.refresh)
                    : controller.loadMore,
            child: Text(uncertain
                ? '重试'
                : more
                    ? '加载更多'
                    : '刷新'),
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
