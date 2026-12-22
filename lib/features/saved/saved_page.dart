import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/media_headers.dart';

import '../../shared/channel/channel_media_filter_bar.dart';
import '../../shared/channel/channel_scaffold.dart';
import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/media/sensitive_reveal.dart';
import '../../shared/media/media_card_data.dart';
import '../../shared/media/media_masonry_grid.dart';
import '../../shared/media/media_thumbnail.dart';
import '../discover/data/content_rules.dart';
import '../discover/feed_image_preview.dart' show feedImageDecodeWidth;
import '../discover/saved_source_names.dart';
import '../discover/sources_store.dart';
import '../discover/model/feed_item.dart';
import 'browse_history_page.dart';
import 'collections_page.dart';
import 'download_manager_page.dart';
import 'data/saved_database.dart';
import 'data/saved_rating_filter.dart';
import 'data/saved_repository.dart';
import 'data/saved_source_label.dart';
import 'saved_media_detail.dart';
import 'trash_page.dart';

/// 收藏库：显示收藏库里的内容，支持按收藏夹、媒体类型和 NSFW 分级筛选，并可进入回收站。
class SavedPage extends StatefulWidget {
  const SavedPage({
    super.key,
    this.repository,
    this.sourcesStore,
    this.customBlockedTagsStore,
    this.initialNsfwFilter = NsfwFilter.sfwOnly,
    this.onPlayVideo,
    this.onExportToLocal,
  });

  /// 测试时传入；不传则打开 app 数据目录下的收藏库。
  final SavedRepository? repository;
  final SourcesStore? sourcesStore;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final NsfwFilter initialNsfwFilter;

  /// 点详情里的「播放」时调用，参数是记录和本地文件路径。
  /// 不传则打开内置的视频播放页。测试里传入它，就不会启动原生播放器。
  final void Function(SavedItem item, String path)? onPlayVideo;

  /// 点详情或大图页里的「导出」时调用；不传则通过 [LocalMediaExporter] 写入系统相册。
  final Future<String?> Function(SavedItem item, String path)? onExportToLocal;

  @override
  State<SavedPage> createState() => _SavedPageState();
}

class _SavedPageState extends State<SavedPage> {
  late final Future<SavedRepository> _repository;
  SavedRepository? _resolvedRepo;
  final ScrollController _scroll = NotifyingScrollController();
  late NsfwFilter _nsfwFilter = widget.initialNsfwFilter;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository != null
        ? Future.value(widget.repository)
        : defaultSavedRepository();
    _repository.then((repo) {
      if (mounted) setState(() => _resolvedRepo = repo);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _openTrash() {
    final repo = _resolvedRepo;
    if (repo == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TrashPage(
          repository: repo,
          customBlockedTagsStore: widget.customBlockedTagsStore,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChannelScaffold(
      title: topBarTitle('收藏库', _scroll),
      onTopBarDoubleTap: () {
        if (!_scroll.hasClients) return;
        final position = _scroll.position;
        if (!position.hasContentDimensions ||
            position.pixels <= position.minScrollExtent) {
          return;
        }
        final top = position.minScrollExtent;
        if (MediaQuery.disableAnimationsOf(context)) {
          _scroll.jumpTo(top);
        } else {
          _scroll.animateTo(top,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic);
        }
      },
      actions: [
        TopBarActionGroup(
          actions: [
            nsfwTopBarAction(
              filter: _nsfwFilter,
              onChanged: (next) => setState(() => _nsfwFilter = next),
            ),
            TopBarAction(
              tooltip: '回收站',
              icon: Icons.delete_outline,
              symbol: 'trash',
              onPressed: _resolvedRepo == null ? null : _openTrash,
            ),
          ],
        ),
      ],
      backdrop: const ChannelBackdrop(
        word: 'ARCHIVE',
        subtitle: 'HAKO // LOCAL ARCHIVE\nSAVED COLLECTION · READY',
      ),
      body: FutureBuilder<SavedRepository>(
        future: _repository,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: EdgeInsets.only(top: channelTopInset(context)),
              child: const ChannelEmptyCard(
                code: 'Archive // ERROR',
                message: '收藏库打开失败，请稍后重试。',
              ),
            );
          }
          final repository = snapshot.data;
          if (repository == null) {
            return Padding(
              padding: EdgeInsets.only(top: channelTopInset(context)),
              child: const Center(
                child: CircularProgressIndicator.adaptive(),
              ),
            );
          }
          return _SavedFeed(
            repository: repository,
            scroll: _scroll,
            nsfwFilter: _nsfwFilter,
            onResetNsfw: () => setState(() => _nsfwFilter = NsfwFilter.sfwOnly),
            onPlayVideo: widget.onPlayVideo,
            onExportToLocal: widget.onExportToLocal,
            sourcesStore: widget.sourcesStore,
            customBlockedTagsStore: widget.customBlockedTagsStore,
          );
        },
      ),
    );
  }
}

class _SavedFeed extends StatefulWidget {
  const _SavedFeed({
    required this.repository,
    required this.scroll,
    required this.nsfwFilter,
    required this.onResetNsfw,
    this.onPlayVideo,
    this.onExportToLocal,
    this.sourcesStore,
    this.customBlockedTagsStore,
  });

  final SavedRepository repository;
  final SourcesStore? sourcesStore;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final NsfwFilter nsfwFilter;
  final VoidCallback onResetNsfw;
  final void Function(SavedItem item, String path)? onPlayVideo;
  final Future<String?> Function(SavedItem item, String path)? onExportToLocal;

  /// 滚动控制器，顶栏标题要跟着它的滚动位置切换。
  final ScrollController scroll;

  @override
  State<_SavedFeed> createState() => _SavedFeedState();
}

class _SavedFeedState extends State<_SavedFeed> {
  late final Stream<List<CollectionSummary>> _collectionsStream =
      widget.repository.database.watchCollectionsWithCount();
  late Stream<List<SavedItem>> _itemsStream;
  final MediaRevealController<int> _revealed = MediaRevealController<int>();
  final GlobalKey _filterBarKey = GlobalKey();

  // 「未分类」没有收藏夹 ID；与「全部收藏」分别订阅。
  int? _selectedCollectionId;
  bool _uncategorized = false;
  bool _oldest = false;
  final _selected = <int>{};
  bool _busy = false;
  MediaKind? _filter;

  @override
  void initState() {
    super.initState();
    _itemsStream = widget.repository.database.watchActive();
    widget.customBlockedTagsStore?.addListener(_onBlockedRulesChanged);
  }

  @override
  void didUpdateWidget(covariant _SavedFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customBlockedTagsStore != widget.customBlockedTagsStore) {
      oldWidget.customBlockedTagsStore?.removeListener(_onBlockedRulesChanged);
      widget.customBlockedTagsStore?.addListener(_onBlockedRulesChanged);
      _revealed.value.clear();
    }
    if (oldWidget.nsfwFilter != widget.nsfwFilter &&
        !(oldWidget.nsfwFilter == NsfwFilter.sfwOnly &&
            widget.nsfwFilter == NsfwFilter.includeNsfw)) {
      _revealed.value.clear();
    }
  }

  void _onBlockedRulesChanged() {
    _revealed.value.clear();
  }

  @override
  void dispose() {
    widget.customBlockedTagsStore?.removeListener(_onBlockedRulesChanged);
    _revealed.dispose();
    super.dispose();
  }

  void _selectCollection(int? collectionId, {bool uncategorized = false}) {
    if (_selectedCollectionId == collectionId &&
        _uncategorized == uncategorized) {
      return;
    }
    setState(() {
      _selected.clear();
      _selectedCollectionId = collectionId;
      _uncategorized = uncategorized;
      _itemsStream = uncategorized
          ? widget.repository.watchUncategorized()
          : widget.repository.database.watchActive(collectionId: collectionId);
    });
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _openCollections() async {
    final selectedId = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => CollectionsPage(repository: widget.repository),
      ),
    );
    if (!mounted || selectedId == null) return;
    _selectCollection(selectedId);
  }

  Widget _shortcuts(Map<String, String> names) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(children: [
        _ArchiveShortcut('收藏夹', Icons.folder_outlined, _openCollections),
        const SizedBox(width: 8),
        _ArchiveShortcut(
          '浏览历史',
          Icons.history,
          () => _open(BrowseHistoryPage(
            customSourceNames: names,
            customBlockedTagsStore: widget.customBlockedTagsStore,
            sourcesStore: widget.sourcesStore,
            repository: widget.repository,
            initialNsfwFilter: widget.nsfwFilter,
            onPlayVideo: widget.onPlayVideo,
            onExportToLocal: widget.onExportToLocal,
          )),
        ),
        const SizedBox(width: 8),
        _ArchiveShortcut('下载管理', Icons.download_outlined,
            () => _open(DownloadManagerPage(customSourceNames: names))),
      ]),
    );
  }

  void _toggle(int id) {
    if (_busy) return;
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _manage(List<SavedItem> selected, {required bool trash}) async {
    if (_busy || selected.isEmpty) return;
    final ids = {for (final row in selected) row.id};
    bool canAccess() =>
        mounted &&
        _selected.containsAll(ids) &&
        selected.every((row) => matchesSavedRating(row, widget.nsfwFilter,
            blockedTagsStore: widget.customBlockedTagsStore));
    if (!canAccess()) return;
    setState(() => _busy = true);
    try {
      if (trash) {
        final confirm = await showChannelConfirmDialog(
          context,
          title: '移入回收站？',
          message: '将选中的 ${ids.length} 件作品移入回收站。恢复时会保留原有收藏夹。',
          confirmLabel: '移入',
          destructive: true,
        );
        if (!confirm || !canAccess()) return;
        await widget.repository.moveItemsToTrash(ids);
      } else {
        final confirmed = await showCollectionPickerSheet(context,
            repository: widget.repository,
            itemIds: ids,
            mode: CollectionPickerMode.append,
            canAccess: canAccess);
        if (!confirmed) return;
      }
      if (!mounted) return;
      _selected.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(trash
                ? '已将 ${ids.length} 件作品移入回收站。'
                : '已将 ${ids.length} 件作品加入收藏夹。')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('作品状态已变化，请重新选择。')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeFromCurrentCollection(
    List<SavedItem> selected,
    int collectionId,
  ) async {
    if (_busy || selected.isEmpty) return;
    final ids = {for (final row in selected) row.id};
    bool canAccess() =>
        mounted &&
        !_uncategorized &&
        _selectedCollectionId == collectionId &&
        _selected.containsAll(ids) &&
        selected.every((row) => matchesSavedRating(row, widget.nsfwFilter,
            blockedTagsStore: widget.customBlockedTagsStore));
    if (!canAccess()) return;
    setState(() => _busy = true);
    try {
      final db = widget.repository.database;
      await db.transaction(() async {
        for (final id in ids) {
          final current = await db.getCollectionIdsForItem(id);
          if (!current.contains(collectionId)) continue;
          await db.setItemCollections(id, current..remove(collectionId));
        }
      });
      if (!mounted) return;
      _selected.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已将 ${ids.length} 件作品移出当前收藏夹。')),
        );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('移出收藏夹失败，请刷新后重试。')),
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _selectionBar(
    List<SavedItem> selected,
    List<SavedItem> visible,
    double inset,
  ) {
    final visibleIds = {for (final row in visible) row.id};
    final allVisibleSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selected.contains);
    final currentCollectionId = _uncategorized ? null : _selectedCollectionId;
    return Material(
        color: channelCardColor(Theme.of(context).brightness),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, inset + 4),
          child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text('已选 ${selected.length}',
                      style: Theme.of(context).textTheme.labelLarge),
                  TextButton(
                    style: TextButton.styleFrom(
                      splashFactory: isCupertinoPlatform(context)
                          ? NoSplash.splashFactory
                          : null,
                    ),
                    onPressed: _busy || visibleIds.isEmpty
                        ? null
                        : () => setState(() {
                              if (allVisibleSelected) {
                                _selected.clear();
                              } else {
                                _selected
                                  ..clear()
                                  ..addAll(visibleIds);
                              }
                            }),
                    child: Text(allVisibleSelected ? '取消全选' : '全选'),
                  ),
                  TextButton(
                      style: TextButton.styleFrom(
                          splashFactory: isCupertinoPlatform(context)
                              ? NoSplash.splashFactory
                              : null),
                      onPressed: _busy ? null : () => setState(_selected.clear),
                      child: const Text('取消')),
                  if (currentCollectionId != null)
                    OutlinedButton(
                      style: channelSecondaryButtonStyle(context),
                      onPressed: _busy
                          ? null
                          : () => _removeFromCurrentCollection(
                                selected,
                                currentCollectionId,
                              ),
                      child: const Text('移出当前夹'),
                    ),
                  OutlinedButton(
                      style: channelSecondaryButtonStyle(context, accent: true),
                      onPressed:
                          _busy ? null : () => _manage(selected, trash: false),
                      child: const Text('加入收藏夹')),
                  OutlinedButton(
                      style: channelSecondaryButtonStyle(context,
                          destructive: true),
                      onPressed:
                          _busy ? null : () => _manage(selected, trash: true),
                      child: const Text('移入回收站')),
                ],
              )),
        ));
  }

  Widget _buildSavedCard(
      BuildContext context, SavedItem item, Map<String, String> names) {
    final rating = ContentRating.values.byName(item.rating);
    final requiresBlur = ratingRequiresBlur(rating);
    ImageProvider<Object>? renderedFrame;
    final checked = _selected.contains(item.id);
    return Semantics(
        key: ValueKey('saved-${item.id}'),
        selected: checked,
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () => _toggle(item.id),
            child: Stack(children: [
              SensitiveRevealBuilder<int>(
                reveal: _revealed,
                itemId: item.id,
                builder: (context, revealed) => SavedChannelCard(
                  item: item,
                  customSourceNames: names,
                  aspectRatio: savedMediaCardAspectRatio(item),
                  path: item.kind == MediaKind.video.name
                      ? widget.repository.thumbnailPathOf(item)
                      : widget.repository.filePathOf(item),
                  blurred: requiresBlur && !revealed,
                  revealed: revealed,
                  rating: rating,
                  motionTag: savedMotionTag(context, item, revealed),
                  onRenderedFrame: (frame) => renderedFrame = frame,
                  onTapWithBlurredMedia: (blurred) {
                    if (_selected.isNotEmpty || _busy) {
                      _toggle(item.id);
                    } else if (!matchesSavedRating(item, widget.nsfwFilter,
                        blockedTagsStore: widget.customBlockedTagsStore)) {
                      _revealed.revokeSilently(item.id);
                    } else if (requiresBlur && blurred) {
                      _revealed.reveal(item.id);
                    } else {
                      showSavedItemDetail(
                        context,
                        repository: widget.repository,
                        item: item,
                        onPlayVideo: widget.onPlayVideo,
                        onExportToLocal: widget.onExportToLocal,
                        sourcesStore: widget.sourcesStore,
                        customBlockedTagsStore: widget.customBlockedTagsStore,
                        motionTag: savedMotionTag(context, item, revealed),
                        motionFrame: renderedFrame,
                      );
                    }
                  },
                ),
              ),
              if (_selected.isNotEmpty)
                Positioned(
                    top: 6,
                    right: 6,
                    child: IgnorePointer(
                        child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: checked
                              ? channelAccent
                              : channelCardColor(Theme.of(context).brightness),
                          shape: BoxShape.circle),
                      child: Icon(
                          checked
                              ? Icons.check_circle_outline
                              : Icons.radio_button_unchecked,
                          size: 24,
                          color: checked
                              ? HakoColors.onAccent
                              : Theme.of(context).colorScheme.onSurfaceVariant),
                    ))),
            ])));
  }

  Widget _buildCollectionBar(List<CollectionSummary> collections) {
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(12) * 1.5 + 26,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _CollectionChip(
            label: '全部收藏',
            selected: _selectedCollectionId == null && !_uncategorized,
            onTap: () => _selectCollection(null),
          ),
          _CollectionChip(
            label: '未分类',
            selected: _uncategorized,
            onTap: () => _selectCollection(null, uncategorized: true),
          ),
          for (final summary in collections)
            _CollectionChip(
              label: '${summary.collection.name} (${summary.itemCount})',
              selected: _selectedCollectionId == summary.collection.id,
              onTap: () => _selectCollection(
                _selectedCollectionId == summary.collection.id
                    ? null
                    : summary.collection.id,
              ),
            ),
          _CollectionChip(
            label: '新增',
            create: true,
            selected: false,
            onTap: () => showCreateCollectionDialog(
              context,
              database: widget.repository.database,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.customBlockedTagsStore;
    if (store == null && widget.sourcesStore == null) {
      return _buildCollections();
    }
    return ListenableBuilder(
      listenable: Listenable.merge([store, widget.sourcesStore]),
      builder: (context, child) => _buildCollections(),
    );
  }

  String _emptyMessage({required bool noItems, required bool canClearType}) {
    if (noItems) {
      if (_uncategorized) return '暂无未分类作品。';
      if (_selectedCollectionId != null) return '这个收藏夹还是空的';
      return '暂无收藏';
    }
    if (!canClearType) return '当前筛选下没有已收藏的内容。';
    return '当前范围内没有${_filter == MediaKind.video ? '视频' : '图片'}。';
  }

  Widget _buildCollections() {
    final names = savedSourceNames(widget.sourcesStore?.prefs);
    return StreamBuilder<List<CollectionSummary>>(
      stream: _collectionsStream,
      builder: (context, colSnap) {
        final collections = colSnap.data ?? const <CollectionSummary>[];
        // 若当前选中的收藏夹已被删除，自动切回全部。
        if (_selectedCollectionId != null &&
            colSnap.hasData &&
            !collections.any((c) => c.collection.id == _selectedCollectionId)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _selectCollection(null);
          });
        }

        return StreamBuilder<List<SavedItem>>(
          key: ObjectKey(_itemsStream),
          stream: _itemsStream,
          builder: (context, snapshot) {
            final allItems = snapshot.data ?? const <SavedItem>[];
            final items = <SavedItem>[];
            var hasVisibleItems = false;
            for (final item in _oldest ? allItems.reversed : allItems) {
              if (!matchesSavedRating(item, widget.nsfwFilter,
                  blockedTagsStore: widget.customBlockedTagsStore)) {
                continue;
              }
              // 只在当前收藏夹内有可见作品时提供类型恢复，不能用原始条数判断。
              hasVisibleItems = true;
              if (_filter == null || item.kind == _filter!.name) {
                items.add(item);
              }
            }
            // 刷新、分级或屏蔽变化后，清除不可见项的揭示与多选状态。
            if (_revealed.value.isNotEmpty) {
              _revealed.value.retainAll(items.map((row) => row.id));
            }
            final selected = _selected.isEmpty
                ? const <SavedItem>[]
                : items
                    .where((row) => _selected.contains(row.id))
                    .toList(growable: false);
            if (_selected.length != selected.length) {
              _selected.retainAll(selected.map((row) => row.id));
            }
            final inset = MediaQuery.paddingOf(context).bottom;
            final bottomInset = selected.isEmpty ? inset : 0.0;
            final canClearType =
                items.isEmpty && _filter != null && hasVisibleItems;
            final scrollView = CustomScrollView(
              controller: widget.scroll,
              slivers: [
                if (useGlassTopBar)
                  LargeTitleSliver(title: '收藏库', controller: widget.scroll)
                else
                  SliverToBoxAdapter(
                    child: SizedBox(height: channelTopInset(context)),
                  ),
                SliverToBoxAdapter(child: _shortcuts(names)),
                SliverToBoxAdapter(child: _buildCollectionBar(collections)),
                if (widget.nsfwFilter != NsfwFilter.sfwOnly)
                  SliverToBoxAdapter(
                    child: ChannelNsfwBanner(
                      filter: widget.nsfwFilter,
                      onReset: widget.onResetNsfw,
                    ),
                  ),
                ChannelMediaFilterSliver(
                  child: ChannelMediaFilterBar(
                    key: _filterBarKey,
                    selected: _filter,
                    onChanged: (kind) => setState(() => _filter = kind),
                    trailing: TextButton(
                      key: const ValueKey('saved-order'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(44, 44),
                        foregroundColor:
                            Theme.of(context).colorScheme.onSurface,
                        splashFactory: isCupertinoPlatform(context)
                            ? NoSplash.splashFactory
                            : null,
                      ),
                      onPressed: () => setState(() => _oldest = !_oldest),
                      child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(_oldest ? '最早' : '最新'),
                            const SizedBox(width: 4),
                            Icon(
                                _oldest
                                    ? Icons.arrow_upward
                                    : Icons.arrow_downward,
                                size: 16),
                          ])),
                    ),
                  ),
                ),
                if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                        padding: EdgeInsets.only(bottom: bottomInset),
                        child: snapshot.hasError
                            ? const ChannelEmptyCard(
                                code: 'Archive // ERROR',
                                message: '无法读取收藏，请稍后再试。')
                            : !snapshot.hasData
                                ? const Center(
                                    child: CircularProgressIndicator.adaptive())
                                : ChannelEmptyCard(
                                    code: _selectedCollectionId != null
                                        ? 'Folder // EMPTY'
                                        : 'Archive // EMPTY',
                                    message: _emptyMessage(
                                      noItems: allItems.isEmpty,
                                      canClearType: canClearType,
                                    ),
                                    action: canClearType
                                        ? OutlinedButton(
                                            style: channelSecondaryButtonStyle(
                                                context,
                                                accent: true),
                                            onPressed: () =>
                                                setState(() => _filter = null),
                                            child: const Text('显示全部类型'),
                                          )
                                        : null,
                                  )),
                  )
                else ...[
                  MediaMasonryGrid<SavedItem>(
                    items: items,
                    estimatedHeight: savedMediaCardHeight,
                    itemBuilder: (context, item) =>
                        _buildSavedCard(context, item, names),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: bottomInset + 12)),
                ],
              ],
            );

            final scrollWithBubble = ChannelFilterBubbleOverlay(
              controller: widget.scroll,
              filterBarKey: _filterBarKey,
              selected: _filter,
              bottomPadding: selected.isEmpty ? inset : 0.0,
              onChanged: (kind) => setState(() => _filter = kind),
              child: scrollView,
            );

            return TopScrollEdge(
              controller: widget.scroll,
              showAfter: largeTitleHeight,
              child: ChannelMediaViewport(
                  child: Column(children: [
                Expanded(child: scrollWithBubble),
                if (selected.isNotEmpty) _selectionBar(selected, items, inset),
              ])),
            );
          },
        );
      },
    );
  }
}

class _ArchiveShortcut extends StatelessWidget {
  const _ArchiveShortcut(this.label, this.icon, this.onTap);

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const radius = BorderRadius.all(Radius.circular(HakoRadius.card));
    return Expanded(
        child: Semantics(
      button: true,
      child: Material(
        color: channelCardColor(theme.brightness),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
              color: channelCardBorder(theme.brightness),
              width: HakoSpacing.hairline),
        ),
        child: InkWell(
          borderRadius: radius,
          splashFactory:
              isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon,
                  size: 22,
                  color: theme.brightness == Brightness.dark
                      ? HakoColors.accentLight
                      : HakoColors.accentDark),
              const SizedBox(height: 5),
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 13, fontWeight: FontWeight.w700))),
            ]),
          ),
        ),
      ),
    ));
  }
}

class _CollectionChip extends StatelessWidget {
  const _CollectionChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.create = false,
  });

  final bool create;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          customBorder: const StadiumBorder(),
          splashFactory:
              isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
          onTap: onTap,
          child: Center(
              child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: selected
                  ? channelAccent
                  : channelCardColor(theme.brightness).withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(HakoRadius.pill),
              border: Border.all(
                color: selected
                    ? channelAccent
                    : channelCardBorder(theme.brightness),
                width: HakoSpacing.hairline,
              ),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (create)
                Icon(
                  Icons.add,
                  size: 16,
                  color: HakoColors.accentText(theme.brightness),
                ),
              Text(label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? HakoColors.background(Brightness.dark)
                        : null,
                  )),
            ]),
          )),
        ),
      ),
    );
  }
}

double savedMediaCardAspectRatio(SavedItem item) {
  final w = item.width;
  final h = item.height;
  if (w != null && h != null && w > 0 && h > 0) {
    return clampChannelAspectRatio(w / h);
  }
  return item.kind == MediaKind.video.name ? 1.25 : 0.88;
}

double savedMediaCardHeight(SavedItem item) =>
    1 / savedMediaCardAspectRatio(item) + 0.42;

/// 为本地收藏瀑布流卡片构造按物理宽度有界解码的图片提供者，避免滚动时全尺寸解码原图。
ImageProvider<Object>? savedGridImageProvider(
  SavedItem item,
  String path,
  int decodeWidth,
) {
  final ImageProvider<Object>? base = item.isOnlineReference == true
      ? _savedOnlinePreview(item)
      : FileImage(File(path));
  if (base == null) return null;
  return ResizeImage(
    base,
    width: decodeWidth,
    height: 2560,
    policy: ResizeImagePolicy.fit,
  );
}

/// 供收藏库和搜索页复用的本地收藏卡片。
class SavedChannelCard extends StatefulWidget {
  const SavedChannelCard({
    super.key,
    required this.item,
    required this.aspectRatio,
    required this.path,
    required this.blurred,
    this.revealed,
    required this.rating,
    this.customSourceNames = const {},
    this.motionTag,
    this.onTap,
    this.onTapWithBlurredMedia,
    this.onRenderedFrame,
  });

  final SavedItem item;
  final double aspectRatio;
  final String path;
  final bool blurred;
  final bool? revealed;
  final ContentRating rating;
  final Map<String, String> customSourceNames;
  final Object? motionTag;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onTapWithBlurredMedia;
  final ValueChanged<ImageProvider<Object>>? onRenderedFrame;

  @override
  State<SavedChannelCard> createState() => _SavedChannelCardState();
}

class _SavedChannelCardState extends State<SavedChannelCard> {
  ImageProvider<Object>? _renderedFrame;

  @override
  void didUpdateWidget(covariant SavedChannelCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.path != widget.path ||
        oldWidget.item.onlinePreviewUrl != widget.item.onlinePreviewUrl ||
        oldWidget.item.onlineImageUrl != widget.item.onlineImageUrl ||
        oldWidget.blurred != widget.blurred ||
        oldWidget.revealed != widget.revealed) {
      _renderedFrame = null;
    }
  }

  void _updateRenderedFrame(ImageProvider<Object> image) {
    if (_renderedFrame == image) return;
    _renderedFrame = image;
    widget.onRenderedFrame?.call(image);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _renderedFrame == image) {
        setState(() {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isVideo = item.kind == MediaKind.video.name;
    final pageCount = item.pageCount ?? 0;
    final isMultiImage = !isVideo && pageCount > 1;
    final savedAt = item.savedAt.toLocal();
    final dateLabel =
        '${savedAt.month.toString().padLeft(2, '0')}/${savedAt.day.toString().padLeft(2, '0')}';
    final metaRight = isVideo
        ? formatMediaDuration(item.durationSeconds)
        : isMultiImage
            ? '1/$pageCount'
            : dateLabel;

    final data = MediaCardData(
      isVideo: isVideo,
      aspectRatio: widget.aspectRatio,
      authorName: savedAuthorLabel(item),
      sourceLabel: resolveSavedSourceLabel(
          source: SourceId.values.byName(item.source),
          pageUrl: item.pageUrl,
          customSourceNames: widget.customSourceNames),
      metaRight: metaRight,
      sensitive: ratingRequiresBlur(widget.rating),
      badgeLabel: ratingBadgeLabel(widget.rating),
      blurred: widget.blurred,
      accentFooter: true,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final decodeWidth = feedImageDecodeWidth(
          constraints.maxWidth,
          MediaQuery.devicePixelRatioOf(context),
        );
        return ChannelMediaCard.fromData(
          data: data,
          revealed: widget.revealed,
          itemIdentity: item.id,
          motionTag: _renderedFrame == null ? null : widget.motionTag,
          media: MediaThumbnail(
            image: savedGridImageProvider(item, widget.path, decodeWidth),
            isVideo: isVideo,
            errorFallback: isVideo
                ? MediaThumbnailFallback.mediaIcon
                : MediaThumbnailFallback.brokenImage,
            onPreviewFrame: _updateRenderedFrame,
          ),
          onTap: widget.onTap ?? () {},
          onTapWithBlurredMedia: widget.onTapWithBlurredMedia,
        );
      },
    );
  }
}

ImageProvider<Object>? _savedOnlinePreview(SavedItem item) {
  final url = savedOnlinePreviewUrl(item);
  if (url == null) return null;
  return NetworkImage(
    url,
    headers: networkMediaHeaders(
      mediaUrl: url,
      pageUrl: reusableOnlineImageLink(item.pageUrl),
    ),
  );
}

/// 供收藏库和搜索页复用的收藏详情（含下载、收藏夹、回收站）。
void showSavedItemDetail(
  BuildContext context, {
  required SavedRepository repository,
  required SavedItem item,
  void Function(SavedItem item, String path)? onPlayVideo,
  Future<String?> Function(SavedItem item, String path)? onExportToLocal,
  SourcesStore? sourcesStore,
  CustomBlockedTagsStore? customBlockedTagsStore,
  Object? motionTag,
  ImageProvider<Object>? motionFrame,
}) {
  final detail = buildSavedMediaDetail(
    context,
    repository: repository,
    item: item,
    onPlayVideo: onPlayVideo,
    onExportToLocal: onExportToLocal,
    sourcesStore: sourcesStore,
    customBlockedTagsStore: customBlockedTagsStore,
    motionTag: motionTag,
    motionFrame: motionFrame,
  );
  if (detail == null) return;
  showChannelMediaDetail(context, detail);
}

Object? savedMotionTag(BuildContext context, SavedItem item, bool revealed) {
  final platform = Theme.of(context).platform;
  if (MediaQuery.disableAnimationsOf(context) ||
      platform == TargetPlatform.iOS ||
      platform == TargetPlatform.macOS ||
      (ratingRequiresBlur(ContentRating.values.byName(item.rating)) &&
          !revealed)) {
    return null;
  }
  return 'saved-media-${item.id}';
}
