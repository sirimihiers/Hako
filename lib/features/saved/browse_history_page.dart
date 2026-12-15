import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../shared/channel/glass_top_bar.dart';
import '../../shared/channel_style.dart';
import '../settings/widgets/settings_components.dart';
import 'data/browse_history_store.dart';
import 'data/saved_source_label.dart';
import '../discover/model/feed_item.dart';

/// 统一浏览历史：图片查看与视频播放共用一份记录。
///
/// 支持关键词搜索、媒体类型与来源筛选、多选批量删除与清空全部；
/// 敏感 / NSFW 条目的缩略图按现有分级策略模糊。
class BrowseHistoryPage extends StatefulWidget {
  const BrowseHistoryPage(
      {super.key, this.store, this.customSourceNames = const {}});
  final Map<String, String> customSourceNames;

  /// 测试时传入；不传则使用全局共享实例。
  final BrowseHistoryStore? store;

  @override
  State<BrowseHistoryPage> createState() => _BrowseHistoryPageState();
}

class _BrowseHistoryPageState extends State<BrowseHistoryPage> {
  late final BrowseHistoryStore _store =
      widget.store ?? BrowseHistoryStore.shared;
  final TextEditingController _queryController = TextEditingController();
  MediaKind? _kindFilter;
  SourceId? _sourceFilter;
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  List<BrowseHistoryEntry> get _visible => _store.search(
        query: _queryController.text,
        kind: _kindFilter,
        source: _sourceFilter,
      );

  List<SourceId> get _availableSources {
    final seen = <SourceId>{for (final entry in _store.entries) entry.source};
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

  void _selectAllVisible() {
    setState(() {
      _selected.addAll(_visible.map((entry) => entry.id));
    });
  }

  Future<void> _deleteSelected() async {
    final ids = Set<String>.of(_selected);
    if (ids.isEmpty) return;
    _exitSelection();
    await _store.removeIds(ids);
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
      listenable: _store,
      builder: (context, _) {
        final visible = _visible;
        return SettingsSubpage(
          title: '浏览历史',
          word: 'HISTORY',
          subtitle: 'HAKO // BROWSE HISTORY\nRECENT · IMAGES & VIDEOS',
          actions: [
            TopBarAction(
              tooltip: _selecting ? '退出多选' : '多选',
              icon: _selecting ? Icons.close : Icons.checklist,
              symbol: _selecting ? 'xmark' : 'checklist',
              onPressed: _selecting
                  ? _exitSelection
                  : () => setState(() => _selecting = true),
            ),
          ],
          slivers: [
            SliverToBoxAdapter(child: _searchField()),
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            SliverToBoxAdapter(child: _kindFilterChips()),
            if (_availableSources.length > 1) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              SliverToBoxAdapter(child: _sourceFilterChips()),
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
                      ? '还没有浏览记录。\n查看图片详情或播放视频后会自动出现在这里。'
                      : '没有符合当前搜索与筛选条件的记录。',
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
                  onTap: () => _toggleSelected(visible[index].id),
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

  Widget _sourceFilterChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('全部来源'),
          selected: _sourceFilter == null,
          onSelected: (_) => setState(() => _sourceFilter = null),
        ),
        for (final source in _availableSources)
          ChoiceChip(
            label: Text(source.label),
            selected: _sourceFilter == source,
            onSelected: (_) => setState(() => _sourceFilter = source),
          ),
      ],
    );
  }

  Widget _selectionBar(List<BrowseHistoryEntry> visible) {
    final visibleIds = {for (final entry in visible) entry.id};
    final allVisibleSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selected.contains);
    return Row(
      children: [
        Expanded(
          child: Text(
            '已选 ${_selected.length} 条',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        TextButton(
          onPressed: allVisibleSelected ? null : _selectAllVisible,
          child: const Text('全选当前筛选'),
        ),
        TextButton(
          onPressed: _selected.isEmpty ? null : _deleteSelected,
          child: Text('删除选中（${_selected.length}）'),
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
        onTap: selecting ? onTap : null,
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
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        width: 56,
        height: 56,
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
