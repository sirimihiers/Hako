import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/channel/channel_media_filter_bar.dart';
import '../../shared/channel/channel_scaffold.dart';
import '../../shared/channel_filter_popup.dart';
import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/media/media_masonry_grid.dart';
import '../../shared/media/sensitive_reveal.dart';
import '../saved/data/saved_repository.dart';
import '../video/video_progress_store.dart';
import 'actions/online_media_actions.dart';
import 'channel_source_menu.dart';
import 'continue_watching_rail.dart';
import 'data/content_rules.dart';
import 'data/hanime_browse_options.dart';
import 'data/hanime_browse_presets.dart';
import 'data/hanime_parser.dart';
import 'discover_tag_query.dart';
import 'feed_channel_card.dart';
import 'feed_controller.dart';
import 'feed_item_access_guard.dart';
import 'feed_source_failures.dart';
import 'hanime_browse_presets_bar.dart';
import 'hanime_empty_card.dart';
import 'hanime_rank_category_strip.dart';
import 'hanime_verification_page.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';
import 'source_filter.dart';
import 'sources_store.dart';
import 'state/discover_browse_state.dart';
import 'state/discover_feed_coordinator.dart';
import 'widgets/discover_status_banners.dart';
import 'widgets/discover_tag_bar.dart';

export 'discover_tag_query.dart';

/// 发现页：二次元图片信息流，标注来源和作者。Bluesky 和 DeviantArt 默认关闭，见 sources_config.dart。
///
/// 敏感与成人内容的缩略图默认模糊，点一下才显示；默认隐藏成人内容，可通过顶栏 NSFW 开关切换。
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.controller,
    this.initialNsfwFilter,
    this.sourcesStore,
    this.customBlockedTagsStore,
    this.hanimeBrowsePresets,
    this.filterCriteria,
    this.onOpenBrowser,
    this.onOpenPixivLogin,
    this.onOpenSources,
    this.onPlayVideo,
    this.videoProgressStore,
    this.onSaveImage,
    this.onExportToLocal,
    this.onVerifyHanime,
  });

  /// 测试或以后替换数据源时传入；不传则使用 [sourcesStore] 或 sources_config.dart 里的来源。
  final FeedController? controller;

  /// Cold-start filter chosen during first-run setup; omitted keeps the safe default.
  final NsfwFilter? initialNsfwFilter;

  /// 可选的持久化订阅源配置；变更时发现页会自动重建来源并刷新。
  final SourcesStore? sourcesStore;

  final CustomBlockedTagsStore? customBlockedTagsStore;
  final HanimeBrowsePresets? hanimeBrowsePresets;

  /// 可选的外部精细筛选条件（由「筛选」页同步驱动发现页）。
  final ValueNotifier<DiscoverFilterCriteria>? filterCriteria;

  /// 没有启用任何来源时，空状态里的「打开网页」按钮会调用它。
  final VoidCallback? onOpenBrowser;

  /// Pixiv 返回 401/403 时，失败横幅里的「去登录」按钮会调用它。
  final VoidCallback? onOpenPixivLogin;

  /// 没有启用任何来源时，空状态里的「配置订阅源」按钮会调用它。
  final VoidCallback? onOpenSources;

  /// 点详情里的「播放」时调用。不传则打开内置的视频播放页。
  /// 测试里传入它，就不会启动原生播放器。
  final void Function(FeedItem item)? onPlayVideo;

  final VideoProgressStore? videoProgressStore;

  /// 点图片详情里的「收藏图片」时调用；不传则只将在线引用写入收藏库。
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;

  /// 点图片详情或大图页里的「下到本地」时调用；不传则通过 `LocalMediaExporter` 写入系统相册。
  final Future<String?> Function(FeedItem item)? onExportToLocal;

  /// Hanime1 遇到验证页时打开手动验证页的回调；不传则默认使用 [openHanimeVerification]。
  final HanimeVerificationRunner? onVerifyHanime;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  late final DiscoverFeedCoordinator _coordinator;
  final ScrollController _scroll = NotifyingScrollController();
  final GlobalKey _filterBarKey = GlobalKey();
  final TextEditingController _tagController = TextEditingController();
  final HanimeVerificationTracker _hanimeVerification =
      HanimeVerificationTracker();
  String _lastSyncedTagQuery = '';
  Object? _returningToTop;
  bool _hadMoreBeforeRefresh = false;

  FeedController get _controller => _coordinator.controller;
  FeedControllerReference get _controllerRef => _coordinator.controllerRef;
  DiscoverBrowseState get _state => _coordinator.browseState;

  bool get _atTop =>
      !_scroll.hasClients ||
      _scroll.position.pixels <= _scroll.position.minScrollExtent + 1;

  @override
  void initState() {
    super.initState();
    _coordinator = DiscoverFeedCoordinator(
      controller: widget.controller,
      sourcesStore: widget.sourcesStore,
      customBlockedTagsStore: widget.customBlockedTagsStore,
      initialNsfwFilter: widget.initialNsfwFilter,
      filterCriteria: widget.filterCriteria,
      onResetScroll: _resetScrollToTop,
    );
    _lastSyncedTagQuery = _state.activeTagQuery;
    if (_lastSyncedTagQuery.isNotEmpty) {
      _tagController.value = TextEditingValue(
        text: _lastSyncedTagQuery,
        selection: TextSelection.collapsed(offset: _lastSyncedTagQuery.length),
      );
    }
    _coordinator.addListener(_onCoordinatorChanged);
    _scroll.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(DiscoverPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterCriteria != widget.filterCriteria) {
      _coordinator.updateFilterCriteria(widget.filterCriteria);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScrollChanged);
    _coordinator.removeListener(_onCoordinatorChanged);
    _coordinator.dispose();
    _tagController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onCoordinatorChanged() {
    _hanimeVerification.prune(_controller);
    final nextTag = _state.activeTagQuery;
    if (nextTag != _lastSyncedTagQuery) {
      _lastSyncedTagQuery = nextTag;
      if (_tagController.text != nextTag) {
        _tagController.value = TextEditingValue(
          text: nextTag,
          selection: TextSelection.collapsed(offset: nextTag.length),
        );
      }
    }
  }

  void _onScrollChanged() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    _coordinator.handleScrollMetrics(
      isAtTop: _atTop,
      extentAfter: _scroll.position.extentAfter,
      allowPagination: _returningToTop == null && !_atTop,
    );
  }

  void _resetScrollToTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _requestRefresh() async {
    if (!_controller.hasStagedRefresh) {
      _hadMoreBeforeRefresh = _controller.hasMore;
    }
    final outcome = await _coordinator.requestRefresh(
      isAtTop: () => mounted && _atTop,
    );
    if (!mounted || outcome != DiscoverRefreshOutcome.discardedIncomplete) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: const Text('刷新未完成，保留当前内容。'),
        action: SnackBarAction(label: '重试', onPressed: _requestRefresh),
      ),
    );
  }

  Future<void> _scrollToTop() async {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions ||
        position.pixels <= position.minScrollExtent) {
      return;
    }
    // 双击只回到顶部。即使起点靠近列表末尾，也不要顺手触发续页。
    final motion = _returningToTop = Object();
    try {
      final top = position.minScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(top);
      } else {
        await position.animateTo(
          top,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      if (identical(motion, _returningToTop)) _returningToTop = null;
    }
  }

  void _applyTagQuery(String raw) {
    final normalized = DiscoverTagQuery.parse(raw).normalized;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_tagController.text != normalized) {
      _tagController.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
    }
    _lastSyncedTagQuery = normalized;
    _coordinator.applyTagQuery(raw);
  }

  Future<void> _openSourcePickerSheet(BuildContext anchorContext) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final options = collectDiscoverSourceOptions(
      includeBooruRankings: true,
      prefs: widget.sourcesStore?.prefs,
      activeSources: _controller.sources,
      loadedItems: _controller.allAllowedItems,
    );
    if (!_coordinator.ownsController) {
      // 外部注入的控制器无法按选择新建适配器，不提供点了也不会工作的榜单。
      options.removeWhere((option) =>
          option.booruRanking != null &&
          !_controller.sources.any(option.matchesFeedSource));
    }
    final draft = Set<DiscoverSourceOption>.of(_state.selectedSources);
    var hasOtherSourceFilter = _state.sourceFilter.isNotEmpty;
    var hanimeDraft = _state.hanimeOptions;
    final result = await showChannelFilterPopup<
        ({Set<DiscoverSourceOption> sources, HanimeBrowseOptions hanime})>(
      context: context,
      anchorContext: anchorContext,
      maxWidth: 280,
      builder: (popupContext) => StatefulBuilder(
        builder: (context, updateMenu) => ChannelFilterPanel(
          title: '浏览范围',
          body: ChannelSourceMenu(
            options: options,
            selectedKeys: draft.map((option) => option.key).toSet(),
            hasOtherSourceFilter: hasOtherSourceFilter,
            hanimeOptions: hanimeDraft,
            hanimeHasKeyword: _state.activeQuery.includeQuery.isNotEmpty,
            onHanimeChanged: _coordinator.ownsController &&
                    widget.sourcesStore?.prefs.enableHanime == true
                ? (value) => updateMenu(() => hanimeDraft = value)
                : null,
            onToggle: (option) => updateMenu(() {
              option.toggleIn(draft);
              hasOtherSourceFilter = false;
            }),
            onClear: () => updateMenu(() {
              draft.clear();
              hasOtherSourceFilter = false;
            }),
          ),
          footer: Row(
            children: [
              Expanded(
                child: Text(
                  hasOtherSourceFilter
                      ? _state.sourceSummary
                      : draft.isEmpty
                          ? '全部'
                          : '已选 ${draft.length} 项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: channelMono(context),
                ),
              ),
              FilledButton(
                onPressed: () => Navigator.of(popupContext).pop(
                  hasOtherSourceFilter
                      ? null
                      : (
                          sources:
                              Set<DiscoverSourceOption>.unmodifiable(draft),
                          hanime: hanimeDraft,
                        ),
                ),
                child: const Text('完成'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    _coordinator.applySourcePickerSelection(
      sources: result.sources,
      hanimeOptions: result.hanime,
    );
  }

  Future<void> _openDisplayFilters(BuildContext anchorContext) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final initial = _state;
    final allowSort = _coordinator.allowLocalSort;
    var aspect = initial.aspectFilter;
    var sort = initial.sortOrder;
    final result = await showChannelFilterPopup<
        ({AspectRatioFilter aspect, FeedSortOrder sort})>(
      context: context,
      anchorContext: anchorContext,
      builder: (popup) => StatefulBuilder(
        builder: (context, update) {
          final canReset = aspect != AspectRatioFilter.all ||
              (allowSort && sort != FeedSortOrder.newest);
          return ChannelFilterPanel(
            title: allowSort ? '画幅与排序' : '画幅',
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (allowSort)
                  Text('画幅', style: Theme.of(context).textTheme.labelMedium),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final value in AspectRatioFilter.values)
                      _filterChoice(
                        context,
                        label: value.label,
                        selected: aspect == value,
                        onTap: () => update(() => aspect = value),
                      ),
                  ],
                ),
                if (allowSort) ...[
                  const SizedBox(height: 10),
                  Text('排序 · 已加载作品',
                      style: Theme.of(context).textTheme.labelMedium),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final value in FeedSortOrder.values)
                        _filterChoice(
                          context,
                          label: value.label,
                          selected: sort == value,
                          onTap: () => update(() => sort = value),
                        ),
                    ],
                  ),
                ],
              ],
            ),
            footer: Row(
              children: [
                OutlinedButton(
                  style: channelSecondaryButtonStyle(context),
                  onPressed: !canReset
                      ? null
                      : () => update(() {
                            aspect = AspectRatioFilter.all;
                            if (allowSort) sort = FeedSortOrder.newest;
                          }),
                  child: const Text('重置'),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      foregroundColor: channelBackground(Brightness.dark),
                    ),
                    onPressed: () =>
                        Navigator.pop(popup, (aspect: aspect, sort: sort)),
                    child: const Text('完成'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    // 面板打开期间若外部筛选已变化，旧草稿不应覆盖新范围。
    if (!mounted || result == null || !identical(initial, _state)) return;
    _coordinator.applyDisplayFilters(aspect: result.aspect, sort: result.sort);
  }

  Widget _filterChoice(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) =>
      ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: channelAccent.withValues(alpha: 0.18),
        // 浅色选中面不能沿用全局实色芯片的白字；只在此面板覆盖。
        labelStyle: Theme.of(context).chipTheme.labelStyle?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                ) ??
            TextStyle(color: Theme.of(context).colorScheme.onSurface),
        checkmarkColor: Theme.of(context).colorScheme.onSurface,
        shape: const StadiumBorder(),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        onSelected: (_) => onTap(),
      );

  void _applyHanimePreset(HanimeBrowseOptions preset) {
    FocusManager.instance.primaryFocus?.unfocus();
    _coordinator.applyHanimePreset(preset);
  }

  Future<void> _verifyHanime({Set<String>? sourceKeys}) =>
      _hanimeVerification.verify(
        context: context,
        controller: _controller,
        currentController: () => _controller,
        isMounted: () => mounted,
        onStateChanged: () => setState(() {}),
        runner: widget.onVerifyHanime,
        sourceKeys: sourceKeys,
      );

  /// 在线媒体的详情、大图、播放、收藏与导出动作；按当前 widget 参数即时构造，
  /// 保证回调与订阅源配置始终是最新的。
  OnlineMediaActions get _actions => OnlineMediaActions(
        controllerRef: _controllerRef,
        nsfwFilter: () => _state.nsfwFilter,
        sourcesStore: widget.sourcesStore,
        customBlockedTagsStore: widget.customBlockedTagsStore,
        videoProgressStore: widget.videoProgressStore,
        onVerifyHanime: widget.onVerifyHanime,
        onPlayVideo: widget.onPlayVideo,
        onSaveImage: widget.onSaveImage,
        onExportToLocal: widget.onExportToLocal,
        onTapTag: _applyTagQuery,
      );

  bool _canContinueWatching(FeedItem item) {
    final id = hanimeVideoId(Uri.tryParse(item.pageUrl));
    return _coordinator.showHanimeBrowse &&
        _state.mediaKind != MediaKind.image &&
        item.source.usesHanimePlayer &&
        item.kind == MediaKind.video &&
        id != null &&
        item.id == 'hanime:$id' &&
        eligibleHanimeTags(item.tags) &&
        _controller.sourceKeysForItem(item.id).isNotEmpty &&
        _controller.canDisplayItem(item, _state.nsfwFilter);
  }

  void _continueWatching(FeedItem item) => _actions.continueWatching(
        context,
        item,
        canResume: () => _canContinueWatching(item),
      );

  Future<void> _showDetail(
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) =>
      _actions.showDetail(
        context,
        item,
        gridImage: gridImage,
        originalUrl: originalUrl,
        motionTag: motionTag,
      );

  void _onTapItem(
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) {
    if (_controller.sourceKeysForItem(item.id).isEmpty ||
        !_controller.canDisplayItem(item, _state.nsfwFilter)) {
      return;
    }
    final rated = _controller.itemWithCurrentRating(item);
    final blurred =
        ratingRequiresBlur(rated.rating) && !_coordinator.isRevealed(item.id);
    if (blurred) {
      _coordinator.revealItem(item.id);
    } else {
      _showDetail(rated, gridImage, originalUrl, motionTag);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChannelScaffold(
      title: topBarTitle('发现', _scroll),
      onTopBarDoubleTap: _scrollToTop,
      actions: [
        ListenableBuilder(
          listenable: _coordinator,
          builder: (context, _) {
            final filter = nsfwTopBarAction(
              filter: _state.nsfwFilter,
              onChanged: _coordinator.changeNsfwFilter,
            );
            if (_coordinator.refreshPending) {
              // 只替换已不可用的刷新动作；不在列表上方插入或底部增高。
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  filter,
                  _PendingRefreshAction(
                    hasNewItems: _coordinator.stagedContainsNewItem(),
                    onApply: _coordinator.applyPendingRefresh,
                  ),
                ],
              );
            }
            return TopBarActionGroup(
              actions: [
                filter,
                TopBarAction(
                  tooltip: '刷新',
                  icon: Icons.refresh,
                  symbol: 'arrow.clockwise',
                  onPressed: _coordinator.refreshBusy ? null : _requestRefresh,
                ),
              ],
            );
          },
        ),
      ],
      body: ListenableBuilder(
        listenable: Listenable.merge([_coordinator, widget.sourcesStore]),
        builder: (context, _) => _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final controller = _controller;
    final state = _state;
    final allAllowed = controller.allAllowedItems;
    final unconfigured =
        controller.sources.isEmpty || controller.needsConfiguration;
    if (allAllowed.isEmpty &&
        state.activeQuery.isEmpty &&
        state.selectedSources.isEmpty &&
        !state.hasFineCriteriaActive &&
        unconfigured) {
      if (controller.isLoading && controller.errors.isEmpty) {
        return Padding(
          padding: EdgeInsets.only(top: channelTopInset(context)),
          child: const Center(child: CircularProgressIndicator.adaptive()),
        );
      }
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(top: channelTopInset(context)),
          child: Center(
            child: SingleChildScrollView(
              child: DiscoverEmptyState(
                controller: controller,
                prefs: widget.sourcesStore?.prefs,
                onOpenBrowser: widget.onOpenBrowser,
                onOpenPixivLogin:
                    widget.onOpenPixivLogin ?? widget.onOpenBrowser,
                onOpenSources: widget.onOpenSources,
              ),
            ),
          ),
        ),
      );
    }

    final projection = _coordinator.buildProjection();
    final items = projection.items;
    final hanimeEmptyKey =
        items.isEmpty ? singleHanimeSourceKey(controller) : null;
    final failures = controller.errors;
    final showFailures = failures.isNotEmpty && hanimeEmptyKey == null;
    final failedWithoutResults = showFailures &&
        items.isEmpty &&
        controller.sources.every((s) => failures.containsKey(s.key));
    final allowSort = _coordinator.allowLocalSort;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final filter = state.mediaKind;
    final showHanimeBrowse = _coordinator.showHanimeBrowse;

    String emptyMessage() {
      if (controller.sources.isEmpty &&
          state.selectedSources.isNotEmpty &&
          !state.selectedSources.any(
              (option) => option.kind == DiscoverSourceKind.pixivTagSearch)) {
        return '所选来源当前不可用，请重新选择浏览范围。';
      }
      if (state.activeQuery.isEmpty) {
        if (controller.hasMore && state.hasAnyFilter) {
          return '当前页没有符合筛选的内容，可加载更多。';
        }
        return state.hasAnyFilter ? '当前筛选下没有内容。' : '暂时没有内容，可切换标签筛查或下拉刷新。';
      }
      if (_coordinator.onlyRankings) {
        return controller.hasMore
            ? '已加载的榜单中没有匹配作品。可加载更多或更换标签。'
            : '当前榜单中没有匹配作品，请更换标签。';
      }
      if (state.selectedSources.isNotEmpty &&
          state.selectedSources
              .every((option) => !option.isRemoteTagSearchChannel)) {
        return '当前频道已加载作品中没有匹配「${state.activeTagQuery}」的内容。可以加载更多或更换标签。';
      }
      return '筛查条件「${state.activeTagQuery}」下没有内容。';
    }

    // 空列表或失败卡自己提供反馈；待应用时不再显示一次无效的刷新。
    Widget withRefresh({required Widget child}) =>
        items.isEmpty || showFailures || _coordinator.refreshPending
            ? RefreshIndicator.noSpinner(
                onRefresh: _requestRefresh,
                child: child,
              )
            : RefreshIndicator(
                edgeOffset: channelTopInset(context),
                onRefresh: _requestRefresh,
                child: child,
              );

    final scrollView = withRefresh(
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (useGlassTopBar)
            LargeTitleSliver(title: '发现', controller: _scroll)
          else
            SliverToBoxAdapter(
              child: SizedBox(height: channelTopInset(context)),
            ),
          ChannelMediaFilterSliver(
            child: ChannelMediaFilterBar(
              key: _filterBarKey,
              leading: ChannelSourceSummary(
                label: state.sourceSummary,
                tooltip: state.selectedSources.isEmpty
                    ? '选择来源'
                    : '选择来源，当前：${state.sourceSummary}',
                onPressed: _openSourcePickerSheet,
              ),
              selected: filter,
              onChanged: (value) {
                FocusManager.instance.primaryFocus?.unfocus();
                _coordinator.setMediaKind(value);
              },
            ),
          ),
          SliverToBoxAdapter(
            child: DiscoverTagBar(
              controller: _tagController,
              activeQuery: state.activeQuery,
              selectedSources: state.selectedSources,
              onRemoveSource: _coordinator.toggleSelectedSource,
              filterActive: state.panelActive(allowLocalSort: allowSort),
              allowLocalSort: allowSort,
              popularTags: projection.popularTags,
              onFilter: _openDisplayFilters,
              onClearSource: _coordinator.clearTagAndSourceSelection,
              onSubmit: _applyTagQuery,
              onTapChip: _coordinator.toggleTagChip,
              onLongPressChip: _coordinator.toggleExcludeChip,
              onRemoveInclude: _coordinator.removeIncludeTag,
              onRemoveExclude: _coordinator.removeExcludeTag,
              onClear: () => _applyTagQuery(''),
            ),
          ),
          if (_coordinator.ownsController && showHanimeBrowse)
            SliverToBoxAdapter(
              child: HanimeBrowsePresetsBar(
                active: state.activeHanimePreset,
                onApply: _applyHanimePreset,
                store: widget.hanimeBrowsePresets ?? HanimeBrowsePresets.shared,
              ),
            ),
          if (_coordinator.showHanimeRankTabs)
            SliverToBoxAdapter(
              child: HanimeRankCategoryStrip(
                showSourceName: !state.selectedOnlyHanime,
                options: state.hanimeOptions,
                active:
                    state.hanimeOptions.activeRankGenre(state.activeRankGenre),
                onSelect: _coordinator.selectHanimeRankGenre,
              ),
            ),
          if (hanimeEmptyKey == null && _coordinator.hasIncompletePartialSource)
            SliverToBoxAdapter(
              child: HanimeUnionIncompleteNotice(
                isUnion: state.hanimeOptions.isUnion,
                onRefresh: _coordinator.refreshBusy ? null : _requestRefresh,
              ),
            ),
          if (projection.fineSummaries.isNotEmpty)
            SliverToBoxAdapter(
              child: DiscoverCriteriaBanner(
                summaries: projection.fineSummaries,
                onClear: _coordinator.clearAllFilters,
              ),
            ),
          if (showFailures)
            SliverToBoxAdapter(
              child: FeedSourceFailures(
                key: ObjectKey(controller),
                summarize: true,
                controller: controller,
                prefs: widget.sourcesStore?.prefs,
                onOpenPixivLogin:
                    widget.onOpenPixivLogin ?? widget.onOpenBrowser,
                onVerifyHanime: () => _verifyHanime(),
                postVerificationFailedKeys:
                    _hanimeVerification.activeFailedKeys(controller),
              ),
            ),
          if (state.nsfwFilter != NsfwFilter.sfwOnly)
            SliverToBoxAdapter(
              child: ChannelNsfwBanner(
                filter: state.nsfwFilter,
                onReset: () =>
                    _coordinator.changeNsfwFilter(NsfwFilter.sfwOnly),
              ),
            ),
          if (showHanimeBrowse && filter != MediaKind.image && items.isNotEmpty)
            SliverToBoxAdapter(
              child: ContinueWatchingRail(
                progressStore:
                    widget.videoProgressStore ?? VideoProgressStore.instance,
                candidates: items.where(_canContinueWatching),
                onResume: _continueWatching,
              ),
            ),
          // 恢复卡已说明失败原因和进度，不再叠加空态或第二个加载圈。
          if (controller.isLoading && items.isEmpty && !failedWithoutResults)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator.adaptive(),
                    const SizedBox(height: 10),
                    Text(
                      '正在加载${state.selectedSources.length == 1 ? state.selectedSources.single.selectionLabel : (state.selectedSources.isEmpty && state.sourceFilter.isEmpty ? '全部来源' : '所选来源')}…',
                    ),
                  ],
                ),
              ),
            )
          else if (hanimeEmptyKey != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: HanimeEmptyCard(
                controller: controller,
                sourceKey: hanimeEmptyKey,
                nsfwFilter: state.nsfwFilter,
                onShowNsfw: () =>
                    _coordinator.changeNsfwFilter(NsfwFilter.includeNsfw),
                onRefresh: _requestRefresh,
                onResetFilters: state.hasHanimeBrowseFilters
                    ? _coordinator.resetHanimeBrowseFilters
                    : null,
                onVerify: () => _verifyHanime(sourceKeys: {hanimeEmptyKey}),
                postVerificationFailed: _hanimeVerification
                    .isPostVerificationFailed(controller, hanimeEmptyKey),
              ),
            )
          else if (items.isEmpty && !failedWithoutResults)
            SliverFillRemaining(
              hasScrollBody: false,
              child: ChannelEmptyCard(
                code: filter == MediaKind.video
                    ? 'Vid. // EMPTY'
                    : 'Channel // EMPTY',
                message: emptyMessage(),
                action: controller.hasMore
                    ? Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.tonal(
                            style: channelTonalButtonStyle(context),
                            onPressed: controller.isLoading
                                ? null
                                : () => unawaited(controller.loadMore()),
                            child: const Text('加载更多'),
                          ),
                          if (state.hasAnyFilter)
                            OutlinedButton(
                              style: channelSecondaryButtonStyle(context),
                              onPressed: _coordinator.clearAllFilters,
                              child: const Text('重置筛选'),
                            ),
                        ],
                      )
                    : state.hasAnyFilter
                        ? FilledButton.tonal(
                            style: channelTonalButtonStyle(context),
                            onPressed: _coordinator.clearAllFilters,
                            child: const Text('重置筛选'),
                          )
                        : FilledButton.tonal(
                            style: channelTonalButtonStyle(context),
                            onPressed: _coordinator.refreshBusy
                                ? null
                                : _requestRefresh,
                            child: const Text('刷新'),
                          ),
              ),
            )
          else if (items.isNotEmpty)
            MediaMasonryGrid<FeedItem>(
              items: items,
              estimatedHeight: feedMediaCardHeight,
              topPadding: 8,
              itemBuilder: (context, item) => SensitiveRevealBuilder<String>(
                key: ValueKey(item.id),
                reveal: _coordinator.revealedListenable,
                itemId: item.id,
                builder: (context, revealed) => FeedChannelCard(
                  key: ValueKey(item.id),
                  item: item,
                  showVideoPlayBadge: false,
                  revealed: revealed,
                  resolveOriginal: widget.sourcesStore?.resolvePixivOriginal,
                  onTap: (gridImage, originalUrl, motionTag) {
                    if (identical(_controller, controller)) {
                      _onTapItem(item, gridImage, originalUrl, motionTag);
                    }
                  },
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: hanimeEmptyKey != null
                  ? const SizedBox(height: 16)
                  : _buildFooter(hasVisibleItems: items.isNotEmpty),
            ),
          ),
        ],
      ),
    );

    final scrollWithBubble = ChannelFilterBubbleOverlay(
      controller: _scroll,
      filterBarKey: _filterBarKey,
      selected: filter,
      bottomPadding: bottomInset,
      onChanged: (value) {
        FocusManager.instance.primaryFocus?.unfocus();
        _coordinator.setMediaKind(value);
      },
      child: scrollView,
    );

    return TopScrollEdge(
      controller: _scroll,
      showAfter: largeTitleHeight,
      child: ChannelMediaViewport(child: scrollWithBubble),
    );
  }

  Widget _buildFooter({required bool hasVisibleItems}) {
    final staged = _controller.hasStagedRefresh;
    final retrying = _controller.errors.keys.any(_controller.isSourceLoading);
    final hasPaginationErrors =
        hasVisibleItems && !staged && _controller.errors.isNotEmpty;
    final hasMore = staged ? _hadMoreBeforeRefresh : _controller.hasMore;
    final failureBar = hasPaginationErrors
        ? FeedPaginationFailureBar(
            controller: _controller,
            prefs: widget.sourcesStore?.prefs,
            onVerifyHanime: () => _verifyHanime(),
            postVerificationFailedKeys:
                _hanimeVerification.activeFailedKeys(_controller),
          )
        : null;
    if (!staged && !retrying && _controller.isLoading) {
      if (!hasVisibleItems) return const SizedBox(height: 16);
      const spinner = Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
      return failureBar == null
          ? spinner
          : Column(
              mainAxisSize: MainAxisSize.min, children: [failureBar, spinner]);
    }
    if (!hasMore) {
      return failureBar ?? const SizedBox(height: 16);
    }
    final loadMoreButton = Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        // 暂存刷新锁住游标时，不改变原有末行高度，也不留下不可用的操作。
        child: Visibility(
          visible: !staged && !retrying,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          child: OutlinedButton(
            onPressed: _controller.loadMore,
            child: const Text('加载更多'),
          ),
        ),
      ),
    );
    return failureBar == null
        ? loadMoreButton
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [failureBar, loadMoreButton],
          );
  }
}

/// 只在顶栏的操作区内淡入。窄屏 / 大字优先保留标题、回顶手势和 44dp 热区。
class _PendingRefreshAction extends StatelessWidget {
  const _PendingRefreshAction(
      {required this.hasNewItems, required this.onApply});

  final bool hasNewItems;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = hasNewItems ? '有新内容' : '刷新结果待应用';
    final hint = '$label，应用并回到顶部';
    final width = MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final room = width / 2 - 70;
    final textWidth = MediaQuery.textScalerOf(context).scale(13) * label.length;
    final showLabel = textWidth + 24 <= room;
    final showArrow = !showLabel || textWidth + 46 <= room;
    return Semantics(
      button: true,
      liveRegion: true,
      label: hint,
      onTap: onApply,
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, value, child) =>
            Opacity(opacity: value, child: child),
        child: Tooltip(
          message: hint,
          child: TextButton(
            key: const ValueKey('discover-pending-refresh'),
            onPressed: onApply,
            style: TextButton.styleFrom(
              backgroundColor: colors.onSurface,
              foregroundColor: colors.surface,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(HakoInteraction.minTapTarget, 34),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showArrow) const Icon(Icons.arrow_upward, size: 16),
                if (showArrow && showLabel) const SizedBox(width: 4),
                if (showLabel)
                  Text(label,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
