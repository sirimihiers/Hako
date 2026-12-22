import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../shared/channel/glass_top_bar.dart';
import '../../shared/channel_style.dart';
import '../../shared/media_headers.dart';
import '../discover/data/content_rules.dart';
import '../discover/data/hanime_parser.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../discover/sources_store.dart';
import '../settings/widgets/settings_components.dart';
import '../video/embed_player_page.dart';
import '../video/online_video.dart';
import '../video/video_link.dart';
import 'data/browse_history_store.dart';
import 'data/saved_database.dart';
import 'data/saved_rating_filter.dart';
import 'data/saved_repository.dart';
import 'data/saved_source_label.dart';
import 'saved_media_detail.dart';

/// 统一浏览历史：图片查看与视频播放共用一份记录。
///
/// 支持关键词搜索、媒体类型与来源筛选、NSFW 三态过滤、屏蔽规则实时过滤、
/// 多选批量删除与清空全部，以及安全回访；敏感 / NSFW 条目的缩略图默认模糊。
class BrowseHistoryPage extends StatefulWidget {
  const BrowseHistoryPage({
    super.key,
    this.store,
    this.customSourceNames = const {},
    this.customBlockedTagsStore,
    this.sourcesStore,
    this.repository,
    this.initialNsfwFilter = NsfwFilter.sfwOnly,
    this.onOpenEntry,
    this.onPlayVideo,
    this.onExportToLocal,
  });

  final Map<String, String> customSourceNames;

  /// 测试时传入；不传则使用全局共享实例。
  final BrowseHistoryStore? store;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final SourcesStore? sourcesStore;
  final SavedRepository? repository;
  final NsfwFilter initialNsfwFilter;
  final ValueChanged<BrowseHistoryEntry>? onOpenEntry;
  final void Function(SavedItem item, String path)? onPlayVideo;
  final Future<String?> Function(SavedItem item, String path)? onExportToLocal;

  @override
  State<BrowseHistoryPage> createState() => _BrowseHistoryPageState();
}

class _BrowseHistoryPageState extends State<BrowseHistoryPage> {
  late final BrowseHistoryStore _store =
      widget.store ?? BrowseHistoryStore.shared;
  final TextEditingController _queryController = TextEditingController();
  late NsfwFilter _nsfwFilter = widget.initialNsfwFilter;
  MediaKind? _kindFilter;
  SourceId? _sourceFilter;
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
    final blockedStore = widget.customBlockedTagsStore;
    if (blockedStore != null && !blockedStore.loaded) {
      unawaited(blockedStore.load());
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  ContentRules get _rules =>
      widget.customBlockedTagsStore?.toRules() ?? const ContentRules();

  bool _isEntryVisibleInCurrentMode(BrowseHistoryEntry entry) {
    if (widget.customBlockedTagsStore?.loaded == false) return false;
    if (entry.tags.any(_rules.isBlocked)) return false;
    if (_nsfwFilter == NsfwFilter.sfwOnly && entry.source.usesHanimePlayer) {
      return false;
    }
    final strictMatch = _nsfwFilter.matchesVerifiedRating(
      entry.rating,
      confirmedAdult:
          entry.hasExplicitAdultRating == true && entry.pixivXRestrict != 2,
      tags: entry.tags,
    );
    if (_nsfwFilter != NsfwFilter.nsfwOnly || !entry.source.usesHanimePlayer) {
      return strictMatch;
    }
    if (entry.kind != MediaKind.video ||
        !eligibleHanimeTags(entry.tags) ||
        entry.tags.any(ContentRules.isR18GTag)) {
      return false;
    }
    if (strictMatch) return true;
    final page = Uri.tryParse(entry.pageUrl);
    final id = hanimeVideoId(page);
    if (id == null ||
        page != hanimeWatchUri(id) ||
        entry.itemId != 'hanime:$id') {
      return false;
    }
    return entry.rating == ContentRating.adult && entry.pixivXRestrict != 2;
  }

  List<BrowseHistoryEntry> _eligibleEntries() => [
        for (final entry in _store.entries)
          if (_isEntryVisibleInCurrentMode(entry)) entry,
      ];

  List<BrowseHistoryEntry> _visibleEntries(
    List<BrowseHistoryEntry> eligible,
    SourceId? effectiveSource,
  ) {
    final keyword = _queryController.text.trim().toLowerCase();
    return [
      for (final entry in eligible)
        if ((_kindFilter == null || entry.kind == _kindFilter) &&
            (effectiveSource == null || entry.source == effectiveSource) &&
            (keyword.isEmpty ||
                entry.title.toLowerCase().contains(keyword) ||
                entry.authorName.toLowerCase().contains(keyword) ||
                entry.itemId.toLowerCase().contains(keyword) ||
                entry.tags.any((tag) => tag.toLowerCase().contains(keyword))))
          entry,
    ];
  }

  List<SourceId> _availableSourcesFor(List<BrowseHistoryEntry> eligible) {
    final seen = <SourceId>{for (final entry in eligible) entry.source};
    return [
      for (final source in SourceId.values)
        if (seen.contains(source)) source,
    ];
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _startSelection(String id) {
    setState(() {
      _selecting = true;
      _selected.add(id);
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _selectAllVisible(List<BrowseHistoryEntry> visible) {
    setState(() {
      _selected.addAll(visible.map((entry) => entry.id));
    });
  }

  Future<void> _deleteSelected(List<BrowseHistoryEntry> visible) async {
    final visibleIds = {for (final entry in visible) entry.id};
    final ids = _selected.intersection(visibleIds);
    if (ids.isEmpty) return;
    _exitSelection();
    await _store.removeIds(ids);
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<({SavedItem? item, bool ambiguous})> _findSavedMatch(
    SavedRepository repo,
    BrowseHistoryEntry entry,
  ) async {
    try {
      final active = await repo.database.watchActive().first;
      if (entry.itemId.startsWith('saved:')) {
        final sha = entry.itemId.substring('saved:'.length);
        if (sha.isEmpty) return (item: null, ambiguous: false);
        for (final item in active) {
          if (item.sha256 != sha) continue;
          if (!matchesSavedRating(
            item,
            _nsfwFilter,
            blockedTagsStore: widget.customBlockedTagsStore,
          )) {
            return (item: null, ambiguous: false);
          }
          return (item: item, ambiguous: false);
        }
        return (item: null, ambiguous: false);
      }

      final pageUrl = entry.pageUrl.trim();
      if (pageUrl.isEmpty) return (item: null, ambiguous: false);
      final matches = <SavedItem>[];
      for (final item in active) {
        if (item.pageUrl != pageUrl ||
            item.source != entry.source.name ||
            item.kind != entry.kind.name) {
          continue;
        }
        matches.add(item);
      }
      if (matches.length > 1) return (item: null, ambiguous: true);
      if (matches.isEmpty) return (item: null, ambiguous: false);
      final match = matches.single;
      if (!matchesSavedRating(
        match,
        _nsfwFilter,
        blockedTagsStore: widget.customBlockedTagsStore,
      )) {
        return (item: null, ambiguous: false);
      }
      return (item: match, ambiguous: false);
    } on Exception {
      return (item: null, ambiguous: false);
    }
  }

  Future<void> _openEntry(BrowseHistoryEntry entry) async {
    if (!_isEntryVisibleInCurrentMode(entry)) {
      _showNotice('这条记录不符合当前显示或屏蔽规则，无法打开。');
      return;
    }
    final customHandler = widget.onOpenEntry;
    if (customHandler != null) {
      customHandler(entry);
      return;
    }

    final repo = widget.repository;
    if (repo != null) {
      final matched = await _findSavedMatch(repo, entry);
      if (!mounted) return;
      if (!_isEntryVisibleInCurrentMode(entry)) {
        _showNotice('这条记录不符合当前显示或屏蔽规则，无法打开。');
        return;
      }
      if (matched.ambiguous) {
        _showNotice('该作品页对应多项已保存内容，请到收藏库中选择打开。');
        return;
      }
      final saved = matched.item;
      if (saved != null) {
        final detail = buildSavedMediaDetail(
          context,
          repository: repo,
          item: saved,
          onPlayVideo: widget.onPlayVideo,
          onExportToLocal: widget.onExportToLocal,
          sourcesStore: widget.sourcesStore,
          customBlockedTagsStore: widget.customBlockedTagsStore,
        );
        if (detail != null) {
          showChannelMediaDetail(context, detail);
          return;
        }
      }
      if (entry.itemId.startsWith('saved:')) {
        _showNotice('这条本地记录已不在收藏库中，无法打开。');
        return;
      }
    }

    final pageUri = Uri.tryParse(entry.pageUrl.trim());
    final embed = pageUri == null ? null : videoEmbedFor(pageUri);
    if (embed != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EmbedPlayerPage(embed: embed),
        ),
      );
      return;
    }

    if (entry.source.usesHanimePlayer &&
        pageUri != null &&
        hanimeVideoId(pageUri) != null) {
      final sourcesStore = widget.sourcesStore;
      if (sourcesStore != null) {
        await sourcesStore.load();
        if (!mounted) return;
        if (!_isEntryVisibleInCurrentMode(entry)) {
          _showNotice('这条记录不符合当前显示或屏蔽规则，无法打开。');
          return;
        }
      }
      if (sourcesStore?.prefs.enableHanime != true) {
        _showNotice('Hanime1 来源当前未启用，可在设置中开启后回看。');
        return;
      }
      final blockedStore = widget.customBlockedTagsStore;
      final currentFilter = _nsfwFilter;
      bool canAccessHanime() {
        if (blockedStore?.loaded == false) return false;
        final rules = blockedStore?.toRules() ?? const ContentRules();
        return !entry.tags.any(rules.isBlocked) &&
            currentFilter.matches(entry.rating);
      }

      final item = FeedItem(
        id: entry.itemId,
        source: entry.source,
        kind: entry.kind,
        rating: entry.rating,
        mediaUrl: '',
        pageUrl: entry.pageUrl,
        authorName: entry.authorName,
        tags: entry.tags,
        publishedAt: entry.viewedAt,
        title: entry.title.isEmpty ? null : entry.title,
        thumbnailUrl: entry.thumbnailUrl,
      );
      final position = entry.videoPositionSeconds;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HanimePlayerPage(
            item: item,
            nsfwFilter: currentFilter,
            customBlockedTagsStore: blockedStore,
            canAccess: canAccessHanime,
            accessChanges: blockedStore,
            initialPosition: position != null && position > 0
                ? Duration(seconds: position)
                : null,
          ),
        ),
      );
      return;
    }

    if (entry.itemId.startsWith('plugin:')) {
      _showNotice('本地来源插件的在线记录请回到发现页打开。');
      return;
    }

    _showNotice('这条在线浏览记录尚未保存到收藏库，请回到发现或搜索页查看。');
  }

  Future<void> _clearAll() async {
    if (_store.length == 0) return;
    final confirmed = await showChannelConfirmDialog(
      context,
      title: '清空浏览历史',
      message: '将删除全部 ${_store.length} 条浏览记录，且无法恢复。'
          '收藏库、下载任务与图片缓存不受影响。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    _exitSelection();
    await _store.clear();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _store,
        widget.customBlockedTagsStore,
        widget.sourcesStore,
        sensitiveBlurEnabled,
      ]),
      builder: (context, _) {
        final eligible = _eligibleEntries();
        final availableSources = _availableSourcesFor(eligible);
        final effectiveSource =
            _sourceFilter != null && availableSources.contains(_sourceFilter)
                ? _sourceFilter
                : null;
        final visible = _visibleEntries(eligible, effectiveSource);
        return SettingsSubpage(
          title: '浏览历史',
          word: 'HISTORY',
          subtitle: 'HAKO // BROWSE HISTORY\nRECENT · IMAGES & VIDEOS',
          actions: [
            TopBarActionGroup(
              actions: [
                nsfwTopBarAction(
                  filter: _nsfwFilter,
                  onChanged: (next) => setState(() {
                    _nsfwFilter = next;
                    _sourceFilter = null;
                    _selected.clear();
                  }),
                ),
                TopBarAction(
                  tooltip: _selecting ? '退出多选' : '多选',
                  icon: _selecting ? Icons.close : Icons.checklist,
                  symbol: _selecting ? 'xmark' : 'checklist',
                  onPressed: _selecting
                      ? _exitSelection
                      : () => setState(() => _selecting = true),
                ),
              ],
            ),
          ],
          slivers: [
            SliverToBoxAdapter(child: _searchField()),
            if (_nsfwFilter != NsfwFilter.sfwOnly) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 6)),
              SliverToBoxAdapter(
                child: ChannelNsfwBanner(
                  filter: _nsfwFilter,
                  onReset: () => setState(() {
                    _nsfwFilter = NsfwFilter.sfwOnly;
                    _sourceFilter = null;
                    _selected.clear();
                  }),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            SliverToBoxAdapter(child: _kindFilterChips()),
            if (availableSources.length > 1) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(
                child: _sourceFilterChips(availableSources, effectiveSource),
              ),
            ],
            if (_selecting) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(child: _selectionBar(visible)),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            if (visible.isEmpty)
              SliverToBoxAdapter(
                child: ChannelEmptyCard(
                  code: 'History // EMPTY',
                  message: _store.length == 0
                      ? '暂无浏览记录'
                      : '没有匹配的记录',
                ),
              )
            else
              SliverList.separated(
                itemCount: visible.length,
                itemBuilder: (context, index) => _HistoryTile(
                  entry: visible[index],
                  customSourceNames: widget.customSourceNames,
                  selecting: _selecting,
                  selected: _selected.contains(visible[index].id),
                  onTap: _selecting
                      ? () => _toggleSelected(visible[index].id)
                      : () => unawaited(_openEntry(visible[index])),
                  onLongPress: () => _startSelection(visible[index].id),
                ),
                separatorBuilder: (context, index) => const SizedBox(height: 8),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(child: _manageCard()),
          ],
        );
      },
    );
  }

  Widget _searchField() {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return TextField(
      controller: _queryController,
      textInputAction: TextInputAction.search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: '搜索标题、作者或标签',
        prefixIcon: const Icon(Icons.search, size: HakoInteraction.actionIcon),
        suffixIcon: _queryController.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                icon: const Icon(Icons.close, size: HakoInteraction.actionIcon),
                onPressed: () {
                  _queryController.clear();
                  setState(() {});
                },
              ),
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFF3F5F6),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: channelCardBorder(theme.brightness)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: channelCardBorder(theme.brightness)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: channelAccent, width: 1.4),
        ),
      ),
    );
  }

  Widget _kindFilterChips() {
    Widget chip(String label, MediaKind? kind) {
      return ChoiceChip(
        label: Text(label),
        selected: _kindFilter == kind,
        onSelected: (_) => setState(() => _kindFilter = kind),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip('全部', null),
        chip('图片', MediaKind.image),
        chip('视频', MediaKind.video),
      ],
    );
  }

  Widget _sourceFilterChips(
    List<SourceId> availableSources,
    SourceId? effectiveSource,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('全部来源'),
          selected: effectiveSource == null,
          onSelected: (_) => setState(() => _sourceFilter = null),
        ),
        for (final source in availableSources)
          ChoiceChip(
            label: Text(source.label),
            selected: effectiveSource == source,
            onSelected: (_) => setState(() => _sourceFilter = source),
          ),
      ],
    );
  }

  Widget _selectionBar(List<BrowseHistoryEntry> visible) {
    final visibleIds = {for (final entry in visible) entry.id};
    final selectedVisibleCount = visibleIds.where(_selected.contains).length;
    final allVisibleSelected =
        visibleIds.isNotEmpty && selectedVisibleCount == visibleIds.length;
    return Row(
      children: [
        Expanded(
          child: Text(
            '已选 $selectedVisibleCount 条',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed: visibleIds.isEmpty || allVisibleSelected
              ? null
              : () => _selectAllVisible(visible),
          child: const Text('全选当前筛选'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed:
              selectedVisibleCount == 0 ? null : () => _deleteSelected(visible),
          child: Text('删除选中（$selectedVisibleCount）'),
        ),
      ],
    );
  }

  Widget _manageCard() {
    return SettingsCard(
      code: 'History.',
      title: '历史维护',
      children: settingsDividedRows([
        SettingsRow(
          icon: Icons.delete_sweep_outlined,
          title: '清空全部历史',
          subtitle: _store.length == 0
              ? '清理浏览记录；始终与收藏库、下载任务和图片缓存分离'
              : '将删除 ${_store.length} 条记录；收藏库、下载任务和图片缓存不受影响',
          danger: true,
          trailing: OutlinedButton(
            style: channelSecondaryButtonStyle(context, destructive: true),
            onPressed: _store.length == 0 ? null : _clearAll,
            child: const Text('清空'),
          ),
          onTap: _store.length == 0 ? null : _clearAll,
        ),
      ]),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.entry,
    required this.customSourceNames,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final BrowseHistoryEntry entry;
  final Map<String, String> customSourceNames;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blurred = ratingRequiresBlur(entry.rating);
    final title = entry.title.isEmpty ? entry.authorName : entry.title;
    final meta = [
      if (entry.authorName.isNotEmpty) entry.authorName,
      resolveSavedSourceLabel(
          source: entry.source,
          pageUrl: entry.pageUrl,
          customSourceNames: customSourceNames),
    ].join(' · ');
    final badge = ratingBadgeLabel(entry.rating);
    return Material(
      color: channelCardColor(theme.brightness),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: selecting ? null : onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? channelAccent
                  : channelCardBorder(
                      theme.brightness,
                    ),
              width: selected ? 1.4 : 0.75,
            ),
          ),
          child: Row(
            children: [
              if (selecting) ...[
                Checkbox(value: selected, onChanged: (_) => onTap()),
                const SizedBox(width: 4),
              ],
              _thumbnail(context, blurred),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title.isEmpty ? '未命名作品' : title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: channelDanger.withValues(
                                alpha: theme.brightness == Brightness.dark
                                    ? 0.22
                                    : 0.12,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              badge,
                              style: channelMono(
                                context,
                                size: 10,
                                color: channelDanger,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _detailLine(entry),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(BuildContext context, bool blurred) {
    final theme = Theme.of(context);
    final placeholder = Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: channelCardBorder(theme.brightness).withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        entry.kind == MediaKind.video
            ? Icons.play_circle_outline
            : Icons.image_outlined,
        size: HakoInteraction.mediaIcon,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final url = entry.thumbnailUrl;
    if (url == null) return placeholder;
    final headers = entry.source == SourceId.browser
        ? browserPreviewHeaders(mediaUrl: url, pageUrl: entry.pageUrl)
        : networkMediaHeaders(mediaUrl: url, pageUrl: entry.pageUrl);
    final cacheSize =
        (56 * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(64, 256);
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        headers: headers,
        width: 56,
        height: 56,
        cacheWidth: cacheSize,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => placeholder,
      ),
    );
    if (!blurred) return image;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
        child: image,
      ),
    );
  }

  static String _detailLine(BrowseHistoryEntry entry) {
    final kind = entry.kind == MediaKind.video ? '视频' : '图片';
    final viewedAt = entry.viewedAt.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final time = '${viewedAt.year}-${two(viewedAt.month)}-${two(viewedAt.day)} '
        '${two(viewedAt.hour)}:${two(viewedAt.minute)}';
    final position = entry.videoPositionSeconds;
    final duration = entry.videoDurationSeconds;
    final progress = position == null
        ? null
        : duration == null || duration <= 0
            ? '看到 ${_durationText(position)}'
            : '看到 ${_durationText(position)} / ${_durationText(duration)}';
    return [kind, time, if (progress != null) progress].join(' · ');
  }

  static String _durationText(int seconds) {
    final minutes = seconds ~/ 60;
    final rest = seconds % 60;
    return rest == 0 ? '$minutes 分' : '$minutes 分 $rest 秒';
  }
}
