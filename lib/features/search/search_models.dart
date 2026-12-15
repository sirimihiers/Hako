import '../discover/data/danbooru_source.dart';
import '../discover/data/hanime_browse_options.dart';
import '../discover/discover_tag_query.dart';
import '../discover/model/feed_item.dart';

/// 筛选页的两种工作模式：在线搜标签与本地收藏库筛选。
enum SearchMode { online, local }

/// 排序控件的附加动作；目前只有恢复 Danbooru 站点排序默认值。
enum SearchSortReset { resetDanbooru }

/// Danbooru 站内排序只接受单标签（匿名接口最多两项，排序占一项）。
bool canUseDanbooruSort(Set<String> keys, DiscoverTagQuery query) =>
    (keys.isEmpty || keys.contains(SourceId.danbooru.name)) &&
    DanbooruTagSort.supportsTags(query.includeQuery);

/// 筛选面板「应用筛选」返回的完整草稿。
class SearchFilterResult {
  const SearchFilterResult({
    required this.query,
    required this.selectedSources,
    required this.media,
    required this.aspect,
    required this.sort,
    required this.danbooruSort,
    required this.showDanbooruRank,
    required this.hanime,
    required this.collectionId,
  });

  final DiscoverTagQuery query;
  final Set<String> selectedSources;
  final MediaKind? media;
  final AspectRatioFilter aspect;
  final FeedSortOrder sort;
  final DanbooruTagSort? danbooruSort;
  final bool showDanbooruRank;
  final HanimeBrowseOptions hanime;
  final int? collectionId;
}
