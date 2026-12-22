/// Booru 发现流刷新页码轮转器。
///
/// - 首次加载或超过 [freshWindow] 后回起始页（[startPage]，通常为 1，Gelbooru 为 0）获取最新投稿；
/// - 窗口内再次刷新时推进到下一个未看页码（最多轮转 [maxPage] 页），避免反复拉回同一批作品；
/// - 若某页不足整页（已到尾页）或为空，则自动回绕起始页。
final class BooruRefreshPager {
  BooruRefreshPager({
    this.startPage = 1,
    this.maxPage = 20,
    this.freshWindow = const Duration(minutes: 3),
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _nextRefreshPage = startPage;

  final int startPage;
  final int maxPage;
  final Duration freshWindow;
  final DateTime Function() _clock;

  int _nextRefreshPage;
  DateTime? _lastFirstPageAt;

  /// 解析本次请求页码；显式翻页（[cursor] 为不小于 [startPage] 的整数）原样使用该页码。
  int resolvePage(String? cursor) {
    final explicit = int.tryParse(cursor ?? '');
    if (explicit != null && explicit >= startPage) return explicit;
    final lastFirst = _lastFirstPageAt;
    if (lastFirst == null || _clock().difference(lastFirst) >= freshWindow) {
      return startPage;
    }
    return _nextRefreshPage;
  }

  /// 记录已成功拉取的页码，推进下一次刷新的目标页。
  void recordPage(int page, {required bool hasNextPage}) {
    if (page == startPage) {
      _lastFirstPageAt = _clock();
    }
    final lastAllowed = startPage + maxPage - 1;
    if (hasNextPage && page < lastAllowed) {
      _nextRefreshPage = page + 1;
    } else {
      _nextRefreshPage = startPage;
    }
  }
}
