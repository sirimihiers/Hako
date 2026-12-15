import 'package:material_ui/material_ui.dart';

/// Existing two-column balance policy, stable when items are appended.
/// A tie always starts in the left column.
(List<T>, List<T>) splitMediaMasonryColumns<T>(
  Iterable<T> items,
  double Function(T item) estimatedHeight,
) {
  final columns = _splitColumns(items, estimatedHeight, 2);
  return (columns[0], columns[1]);
}

List<List<T>> _splitColumns<T>(
  Iterable<T> items,
  double Function(T item) estimatedHeight,
  int columnCount,
) {
  final columns = List.generate(columnCount, (_) => <T>[]);
  final heights = List.filled(columnCount, 0.0);
  for (final item in items) {
    var shortest = 0;
    for (var column = 1; column < columnCount; column++) {
      if (heights[column] < heights[shortest]) shortest = column;
    }
    columns[shortest].add(item);
    heights[shortest] += estimatedHeight(item);
  }
  return columns;
}

/// Sliver-based masonry that leaves scroll position and paging to the page.
class MediaMasonryGrid<T> extends StatefulWidget {
  const MediaMasonryGrid({
    super.key,
    required this.items,
    required this.estimatedHeight,
    required this.itemBuilder,
    this.topPadding = 6,
  });

  final Iterable<T> items;
  final double Function(T item) estimatedHeight;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final double topPadding;

  @override
  State<MediaMasonryGrid<T>> createState() => _MediaMasonryGridState<T>();
}

class _MediaMasonryGridState<T> extends State<MediaMasonryGrid<T>> {
  int? _columnCount;
  Iterable<T>? _cachedSource;
  List<T>? _cachedItems;
  List<List<T>>? _cachedColumns;

  /// 相同条目与列数下复用分列结果；滚动或父级重建不会重复估算全部高度。
  List<List<T>> _columnsFor(int columnCount) {
    final cached = _cachedColumns;
    final cachedItems = _cachedItems;
    if (cached != null &&
        cachedItems != null &&
        _columnCount == columnCount &&
        (identical(widget.items, _cachedSource) ||
            _sameItems(cachedItems, widget.items))) {
      return cached;
    }
    final items = widget.items.toList(growable: false);
    final columns = _splitColumns(items, widget.estimatedHeight, columnCount);
    _columnCount = columnCount;
    _cachedSource = widget.items;
    _cachedItems = items;
    _cachedColumns = columns;
    return columns;
  }

  static bool _sameItems<T>(List<T> cached, Iterable<T> next) {
    var index = 0;
    for (final item in next) {
      if (index >= cached.length || cached[index] != item) return false;
      index++;
    }
    return index == cached.length;
  }

  Widget _column(List<T> items) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        sliver: SliverList.separated(
          itemCount: items.length,
          separatorBuilder: (context, index) => const SizedBox(height: 12),
          itemBuilder: (context, index) => RepaintBoundary(
            child: widget.itemBuilder(context, items[index]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columnCount =
            (constraints.crossAxisExtent / 200).clamp(2, 6).floor();
        final columns = _columnsFor(columnCount);
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(6, widget.topPadding, 6, 0),
          sliver: SliverCrossAxisGroup(
            slivers: [for (final column in columns) _column(column)],
          ),
        );
      },
    );
  }
}
