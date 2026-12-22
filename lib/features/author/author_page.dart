import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/media/media_masonry_grid.dart';
import '../../shared/media/sensitive_reveal.dart';
import '../discover/actions/online_media_actions.dart';
import '../discover/data/content_rules.dart';
import '../discover/data/feed_source.dart';
import '../discover/feed_channel_card.dart';
import '../discover/feed_controller.dart';
import '../discover/feed_item_access_guard.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../discover/sources_store.dart';
import '../saved/data/browse_history_store.dart';
import '../saved/data/saved_repository.dart';
import '../video/video_progress_store.dart';
import 'author_source.dart';

/// 从打开详情时的订阅范围派生独立作者页，不让旧详情跨会话发起请求。
class AuthorAccess {
  AuthorAccess(this.author, this.store, this.origin, this.canAccess)
      : _cookie = author.isPixiv ? store?.prefs.pixivCookie ?? '' : '',
        _generation = store?.sessionClearGeneration(SourceSessionSite.pixiv),
        _sources = _keys(author, store?.prefs);

  final AuthorIdentity author;
  final SourcesStore? store;
  final FeedControllerReference origin;
  final bool Function() canAccess;
  final String _cookie;
  final int? _generation;
  final Set<String> _sources;

  static Set<String> _keys(AuthorIdentity author, SourcesPreferences? prefs) {
    if (prefs == null) return {};
    final platform =
        author.isPixiv ? ArtistPlatform.pixiv : ArtistPlatform.bluesky;
    return {
      if (author.isPixiv) ...[
        if (prefs.enablePixivFollowLatest) 'follow',
        if (prefs.enablePixivTop) 'top',
        if (prefs.enablePixivRanking) 'ranking',
        if (prefs.enablePixivRankingR18) 'ranking-adult',
      ] else
        ...prefs.blueskyHandles,
      for (final a in prefs.followedArtists)
        if (a.enabled && a.platform == platform) a.id,
    };
  }

  bool get current =>
      canAccess() &&
      (!author.isPixiv ||
          (_cookie == (store?.prefs.pixivCookie ?? '') &&
              _generation ==
                  store?.sessionClearGeneration(SourceSessionSite.pixiv))) &&
      setEquals(_sources, _keys(author, store?.prefs));

  Widget? get status => author.isPixiv && store?.prefs.hasPixivSession == true
      ? PixivFollowStatus(access: this)
      : null;

  void open(
    BuildContext context, {
    required NsfwFilter filter,
    required CustomBlockedTagsStore? blockedTags,
    required Future<SavedRepository> Function() repository,
    VideoProgressStore? progress,
    BrowseHistoryStore? history,
  }) {
    if (!context.mounted || !current) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AuthorPage(
          access: this,
          filter: filter,
          blockedTags: blockedTags,
          repository: repository,
          progress: progress,
          history: history),
    ));
  }
}

class PixivFollowStatus extends StatefulWidget {
  const PixivFollowStatus({super.key, required this.access, this.read});

  final AuthorAccess access;
  final Future<bool?> Function()? read;

  @override
  State<PixivFollowStatus> createState() => _PixivFollowStatusState();
}

class _PixivFollowStatusState extends State<PixivFollowStatus> {
  bool? _followed;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    widget.access.store?.addListener(_invalidate);
    widget.access.origin.addListener(_invalidate);
    unawaited(_read());
  }

  bool get _active => mounted && !_expired && widget.access.current;

  void _invalidate() {
    if (!_expired && !widget.access.current) {
      setState(() {
        _expired = true;
        _followed = null;
      });
    }
  }

  Future<void> _read() async {
    final access = widget.access;
    if (!_active || access.store?.prefs.hasPixivSession != true) return;
    try {
      final state = await (widget.read?.call() ??
          access.author.readPixivFollow(
            pixivCookie: access._cookie,
            isCurrent: () => _active,
          ));
      if (_active && state != null) setState(() => _followed = state);
    } on Exception {
      // 无法确认站内关系时不显示肯定或否定状态。
    }
  }

  @override
  void dispose() {
    widget.access.store?.removeListener(_invalidate);
    widget.access.origin.removeListener(_invalidate);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _followed == null
      ? const SizedBox.shrink()
      : Text(_followed! ? 'Pixiv 已关注' : 'Pixiv 未关注',
          style: Theme.of(context).textTheme.bodySmall);
}

class AuthorPage extends StatefulWidget {
  const AuthorPage(
      {super.key,
      required this.access,
      required this.filter,
      this.blockedTags,
      this.repository = defaultSavedRepository,
      this.progress,
      this.history,
      this.source});

  final AuthorAccess access;
  final NsfwFilter filter;
  final CustomBlockedTagsStore? blockedTags;
  final Future<SavedRepository> Function() repository;
  final VideoProgressStore? progress;
  final BrowseHistoryStore? history;
  final FeedSource? source;

  @override
  State<AuthorPage> createState() => _AuthorPageState();
}

class _AuthorPageState extends State<AuthorPage> {
  final _scroll = ScrollController();
  final _revealed = MediaRevealController<String>();
  final _ratings = <String, ContentRating>{};
  late final FeedControllerReference _ref;
  late final OnlineMediaActions _actions;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    final access = widget.access;
    _expired = !access.current;
    _ref = FeedControllerReference(FeedController(
      sources: [
        if (!_expired)
          widget.source ??
              access.author.createSource(pixivCookie: access._cookie)
      ],
      preserveSingleSourceOrder: true,
      customBlockedTagsStore: widget.blockedTags,
    ));
    _actions = OnlineMediaActions(
        controllerRef: _ref,
        nsfwFilter: () => widget.filter,
        sourcesStore: access.store,
        customBlockedTagsStore: widget.blockedTags,
        repository: widget.repository,
        videoProgressStore: widget.progress,
        browseHistoryStore: widget.history);
    access.origin.addListener(_checkAccess);
    access.store?.addListener(_checkAccess);
    _scroll.addListener(_nextPage);
    if (!_expired) unawaited(_ref.value.refresh());
  }

  void _checkAccess() {
    if (_expired || widget.access.current) return;
    _expired = true;
    final previous = _ref.value;
    // 同步使已打开的详情、原图和播放器失去访问资格。
    _ref.value = FeedController(sources: const []);
    previous.dispose();
  }

  void _nextPage() {
    final controller = _ref.value;
    if (!_expired &&
        controller.hasMore &&
        !controller.isLoading &&
        _scroll.position.extentAfter < 360 &&
        _scroll.position.pixels > 0) {
      unawaited(controller.loadMore());
    }
  }

  @override
  void dispose() {
    widget.access.origin.removeListener(_checkAccess);
    widget.access.store?.removeListener(_checkAccess);
    _scroll.dispose();
    _revealed.dispose();
    final controller = _ref.value;
    _ref.dispose();
    controller.dispose();
    super.dispose();
  }

  Widget _card(BuildContext context, FeedItem item) =>
      SensitiveRevealBuilder<String>(
        key: ValueKey(item.id),
        reveal: _revealed,
        itemId: item.id,
        builder: (_, revealed) => FeedChannelCard(
          item: item,
          revealed: revealed,
          resolveOriginal: widget.access.store?.resolvePixivOriginal,
          onTap: (image, original, tag) {
            final controller = _ref.value;
            if (_expired ||
                !widget.access.current ||
                !controller.canDisplayItem(item, widget.filter)) {
              return;
            }
            final rated = controller.itemWithCurrentRating(item);
            if (ratingRequiresBlur(rated.rating) && _revealed.reveal(item.id)) {
              return;
            }
            unawaited(_actions.showDetail(this.context, rated,
                gridImage: image, originalUrl: original, motionTag: tag));
          },
        ),
      );

  Widget _footer(FeedController controller, bool empty) {
    if (_expired) {
      return const ChannelEmptyCard(
          code: '作者作品', message: '来源或会话已变更，请返回列表重新打开。');
    }
    if (controller.isLoading) {
      return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator.adaptive()));
    }
    final failure = controller.errors.entries.firstOrNull;
    if (failure != null) {
      final error = failure.value;
      final message = switch (error.kind) {
        FeedFailureKind.authExpired ||
        FeedFailureKind.notConfigured =>
          '请在内置网页重新登录 Pixiv 并同步会话。',
        FeedFailureKind.accessDenied => '站点拒绝读取作者作品。',
        FeedFailureKind.rateLimited => '请求过于频繁，请稍后再试。',
        FeedFailureKind.timeout => '读取作者作品超时。',
        FeedFailureKind.parseError => '暂时无法识别作者作品列表。',
        _ => '暂时无法读取作者作品。',
      };
      return ChannelEmptyCard(
          code: '作者作品',
          message: message,
          action: error.isRetryable
              ? FilledButton.tonal(
                  style: channelTonalButtonStyle(context),
                  onPressed: () => controller.retrySource(failure.key),
                  child: const Text('重试'))
              : null);
    }
    if (controller.hasMore) {
      return Center(
          child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              onPressed: controller.loadMore,
              child: const Text('加载更多')));
    }
    return empty
        ? const ChannelEmptyCard(code: '作者作品', message: '当前没有可显示的作品。')
        : const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: glassAwareAppBar(context,
            level: ChannelBarLevel.secondary,
            title: Text(widget.access.author.name,
                maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: Stack(children: [
          const Positioned.fill(child: ChannelBackdrop()),
          ListenableBuilder(
              listenable: _ref,
              builder: (context, _) {
                final controller = _ref.value;
                final items = controller.itemsFor(widget.filter);
                for (final item in items) {
                  final old = _ratings[item.id];
                  if (old != null && item.rating.index > old.index) {
                    _revealed.revokeSilently(item.id);
                  }
                  _ratings[item.id] = item.rating;
                }
                return CustomScrollView(controller: _scroll, slivers: [
                  SliverToBoxAdapter(
                      child: SizedBox(height: channelTopInset(context))),
                  if (items.isNotEmpty)
                    MediaMasonryGrid<FeedItem>(
                        items: items,
                        estimatedHeight: feedMediaCardHeight,
                        itemBuilder: _card),
                  SliverToBoxAdapter(
                      child: Padding(
                          padding: EdgeInsets.only(
                              bottom:
                                  MediaQuery.paddingOf(context).bottom + 16),
                          child: _footer(controller, items.isEmpty))),
                ]);
              }),
        ]),
      );
}
