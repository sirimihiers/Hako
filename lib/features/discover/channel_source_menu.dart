import 'package:material_ui/material_ui.dart';

import '../../shared/filters/source_picker.dart';
import 'data/hanime_browse_options.dart';
import 'model/source_capabilities.dart';
import 'source_filter.dart';

sealed class _MenuLevel {}

final class _BooruLevel extends _MenuLevel {
  _BooruLevel(this.latest);
  final DiscoverSourceOption latest;
}

enum _SourceLevel implements _MenuLevel {
  all,
  pixiv,
  rankings,
  artists,
  hanime,
  hanimeSort,
  hanimeGenre
}

/// Supplies the source tree. The shared picker handles presentation and navigation; the
/// caller decides when to apply or cancel the draft selection.
class ChannelSourceMenu extends StatelessWidget {
  const ChannelSourceMenu({
    super.key,
    required this.options,
    required this.selectedKeys,
    required this.onToggle,
    required this.onClear,
    this.hasOtherSourceFilter = false,
    this.hanimeOptions = defaultHanimeBrowseOptions,
    this.hanimeHasKeyword = false,
    this.onHanimeChanged,
  });

  final List<DiscoverSourceOption> options;
  final Set<String> selectedKeys;
  final ValueChanged<DiscoverSourceOption> onToggle;
  final VoidCallback onClear;
  final bool hasOtherSourceFilter;
  final HanimeBrowseOptions hanimeOptions;
  final bool hanimeHasKeyword;
  final ValueChanged<HanimeBrowseOptions>? onHanimeChanged;

  bool _isPixivChannel(DiscoverSourceOption option) => switch (option.kind) {
        DiscoverSourceKind.pixivFollowLatest ||
        DiscoverSourceKind.pixivTop ||
        DiscoverSourceKind.pixivRanking ||
        DiscoverSourceKind.pixivTagSearch =>
          true,
        _ => false,
      };

  bool _isArtist(DiscoverSourceOption option) => switch (option.kind) {
        DiscoverSourceKind.pixivArtist ||
        DiscoverSourceKind.xArtist ||
        DiscoverSourceKind.booruArtist =>
          true,
        _ => false,
      };

  void _toggleGroup(List<DiscoverSourceOption> group) {
    if (group.isEmpty) return;
    final allSelected = group.every((o) => selectedKeys.contains(o.key));
    final seenKeys = <String>{};
    for (final option in group) {
      if (!seenKeys.add(option.key)) continue;
      final isSelected = selectedKeys.contains(option.key);
      if (allSelected ? isSelected : !isSelected) {
        onToggle(option);
      }
    }
  }

  SourcePickerEntry<_MenuLevel> _multiBranch(
    String title,
    _MenuLevel level,
    List<DiscoverSourceOption> entries,
  ) {
    final selectedCount =
        entries.where((o) => selectedKeys.contains(o.key)).length;
    final allSelected = entries.isNotEmpty && selectedCount == entries.length;
    return SourcePickerEntry.branch(
      label: title,
      next: level,
      count: selectedCount,
      selected: allSelected,
      partiallySelected: selectedCount > 0 && !allSelected,
      onToggleAll: () => _toggleGroup(entries),
    );
  }

  SourcePickerEntry<_MenuLevel> _booruBranch(
    DiscoverSourceOption latest,
    List<DiscoverSourceOption> choices,
  ) {
    final entries = [latest, ...choices];
    final selectedChoices =
        entries.where((o) => selectedKeys.contains(o.key)).toList();
    final anySelected = selectedChoices.isNotEmpty;
    return SourcePickerEntry.branch(
      label: _title(latest),
      next: _BooruLevel(latest),
      count: selectedChoices.length,
      selected: anySelected,
      onToggleAll: () {
        if (anySelected) {
          for (final item in selectedChoices) {
            onToggle(item);
          }
        } else {
          onToggle(latest);
        }
      },
    );
  }

  String _title(DiscoverSourceOption option) {
    final repeated =
        options.where((candidate) => candidate.label == option.label).length >
            1;
    return switch (option.kind) {
      DiscoverSourceKind.pixivRanking => option.subtitle ?? option.label,
      _ when repeated && option.subtitle != null =>
        '${option.label} (${option.subtitle})',
      _ => option.label,
    };
  }

  SourcePickerEntry<_MenuLevel> _option(DiscoverSourceOption option) {
    return SourcePickerEntry.option(
      label: _title(option),
      selected: selectedKeys.contains(option.key),
      onTap: () => onToggle(option),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pixiv = options.where(_isPixivChannel).toList(growable: false);
    final rankings = pixiv
        .where((o) => o.kind == DiscoverSourceKind.pixivRanking)
        .toList(growable: false);
    final artists = options.where(_isArtist).toList(growable: false);
    final hanime = options
        .where((option) =>
            option.sourceId != null &&
            defaultCapabilitiesFor(option.sourceId!).remoteSortKind ==
                SourceRemoteSortKind.hanimeSortAndRank)
        .firstOrNull;

    void updateHanime(HanimeBrowseOptions value) {
      if (hanime == null || onHanimeChanged == null) return;
      if (!selectedKeys.contains(hanime.key)) onToggle(hanime);
      onHanimeChanged!(value);
    }

    final boards = <String, List<DiscoverSourceOption>>{};
    for (final option in options) {
      final board = option.booruRanking;
      if (board != null) (boards[board.parentKey] ??= []).add(option);
    }
    final others = options.where((option) =>
        !_isPixivChannel(option) &&
        !_isArtist(option) &&
        option.booruRanking == null);
    SourcePickerEntry<_MenuLevel> mode(
            DiscoverSourceOption option, String label) =>
        SourcePickerEntry.option(
            label: label,
            selected: selectedKeys.contains(option.key),
            onTap: () => onToggle(option));

    final selectedSort =
        hanimeOptions.sort == HanimeSort.standard && !hanimeHasKeyword
            ? HanimeSort.latest
            : hanimeOptions.sort;
    final allPixivSelected =
        pixiv.isNotEmpty && pixiv.every((o) => selectedKeys.contains(o.key));
    final allRankingsSelected = rankings.isNotEmpty &&
        rankings.every((o) => selectedKeys.contains(o.key));
    final allArtistsSelected = artists.isNotEmpty &&
        artists.every((o) => selectedKeys.contains(o.key));
    final selectableHanimeGenres = HanimeGenre.values
        .where((g) => g != HanimeGenre.all)
        .toList(growable: false);
    final allHanimeGenresSelected =
        selectableHanimeGenres.every(hanimeOptions.contains);

    return SourcePicker<_MenuLevel>(
      root: _SourceLevel.all,
      levelBuilder: (level) => switch (level) {
        _SourceLevel.all => SourcePickerLevel(entries: [
            SourcePickerEntry.option(
              label: '全部来源',
              selected: selectedKeys.isEmpty && !hasOtherSourceFilter,
              onTap: onClear,
            ),
            if (pixiv.isNotEmpty)
              _multiBranch('Pixiv', _SourceLevel.pixiv, pixiv),
            for (final option in others)
              if (option == hanime && onHanimeChanged != null)
                SourcePickerEntry.branch(
                  label: 'Hanime1',
                  next: _SourceLevel.hanime,
                  count: selectedKeys.contains(option.key) ? 1 : 0,
                  selected: selectedKeys.contains(option.key),
                  onToggleAll: () => onToggle(option),
                )
              else if (boards[option.key] case final choices?)
                _booruBranch(option, choices)
              else
                _option(option),
            if (artists.isNotEmpty)
              _multiBranch('画师订阅', _SourceLevel.artists, artists),
          ]),
        _BooruLevel(:final latest) => SourcePickerLevel(
            title: _title(latest),
            parent: _SourceLevel.all,
            entries: [
              mode(latest, '最新'),
              for (final option
                  in boards[latest.key] ?? const <DiscoverSourceOption>[])
                mode(option, option.booruRanking!.mode.label),
            ],
            footnote: '每个来源选一种模式。榜单内只筛选已加载的作品。',
          ),
        _SourceLevel.pixiv => SourcePickerLevel(
            title: 'Pixiv',
            parent: _SourceLevel.all,
            actionLabel: allPixivSelected ? '取消全选' : '全选',
            onAction: () => _toggleGroup(pixiv),
            entries: [
              ...pixiv
                  .where((o) => o.kind != DiscoverSourceKind.pixivRanking)
                  .map(_option),
              if (rankings.isNotEmpty)
                _multiBranch('Pixiv 排行榜', _SourceLevel.rankings, rankings),
            ],
            footnote: '全站标签搜索覆盖整站，其余频道筛选已加载作品。',
          ),
        _SourceLevel.rankings => SourcePickerLevel(
            title: '排行榜',
            parent: _SourceLevel.pixiv,
            actionLabel: allRankingsSelected ? '取消全选' : '全选',
            onAction: () => _toggleGroup(rankings),
            entries: rankings.map(_option).toList(),
            footnote: '榜单内只筛选已加载的作品。',
          ),
        _SourceLevel.hanime => SourcePickerLevel(
            title: 'Hanime1',
            parent: _SourceLevel.all,
            entries: [
              if (hanime != null)
                SourcePickerEntry.option(
                  label: '显示 Hanime1',
                  selected: selectedKeys.contains(hanime.key),
                  onTap: () => onToggle(hanime),
                ),
              SourcePickerEntry.branch(
                label: '排序 · ${selectedSort.label}',
                next: _SourceLevel.hanimeSort,
              ),
              SourcePickerEntry.branch(
                label: '类型 · ${hanimeOptions.genreSummary}',
                next: _SourceLevel.hanimeGenre,
              ),
            ],
            footnote: '排序和类型只作用于 Hanime1，榜单内只筛选已加载的作品。',
          ),
        _SourceLevel.hanimeSort => SourcePickerLevel(
            title: 'Hanime1 排序',
            parent: _SourceLevel.hanime,
            entries: [
              for (final sort in HanimeSort.values)
                if (sort != HanimeSort.standard || hanimeHasKeyword)
                  SourcePickerEntry.option(
                    label: sort.label,
                    selected: selectedSort == sort,
                    onTap: () => updateHanime(hanimeOptions.withSort(sort)),
                  ),
            ],
          ),
        _SourceLevel.hanimeGenre => SourcePickerLevel(
            title: 'Hanime1 类型',
            parent: _SourceLevel.hanime,
            actionLabel: allHanimeGenresSelected ? '取消全选' : '全选',
            onAction: () => updateHanime(
              allHanimeGenresSelected
                  ? HanimeBrowseOptions.all(sort: hanimeOptions.sort)
                  : HanimeBrowseOptions(
                      sort: hanimeOptions.sort,
                      genres: selectableHanimeGenres,
                    ),
            ),
            footnote: '可多选；选「全部」清空所选类型。',
            entries: [
              for (final genre in HanimeGenre.values)
                SourcePickerEntry.option(
                  label: genre.label,
                  selected: hanimeOptions.contains(genre),
                  onTap: () => updateHanime(hanimeOptions.toggleGenre(genre)),
                ),
            ],
          ),
        _SourceLevel.artists => SourcePickerLevel(
            title: '画师订阅',
            parent: _SourceLevel.all,
            actionLabel: allArtistsSelected ? '取消全选' : '全选',
            onAction: () => _toggleGroup(artists),
            entries: artists.map(_option).toList(),
          ),
      },
    );
  }
}
