/// /search option values observed in the community Han1mePlus adapter.
enum HanimeSort {
  standard('默认', null),
  latest('最新', '最新上傳'),
  daily('日榜', '本日排行'),
  weekly('周榜', '本週排行'),
  monthly('月榜', '本月排行');

  const HanimeSort(this.label, this.queryValue);

  final String label;
  final String? queryValue;

  bool get isRanking => this == daily || this == weekly || this == monthly;
}

enum HanimeGenre {
  all('全部', null),
  anime('里番', '裏番'),
  cg3d('3D动画', '3DCG'),
  noodleAnime('泡面番', '泡麵番'),
  motionAnime('Motion Anime', 'Motion Anime'),
  animation2d('2D动画', '2D動畫'),
  mmd('MMD', 'MMD'),
  hybrid25d('2.5D', '2.5D');

  const HanimeGenre(this.label, this.queryValue);

  final String label;
  final String? queryValue;

  /// Only the verified genre labels from the detail page are matched here.
  /// Site spelling is used for requests; both known Chinese variants match.
  bool matches(Iterable<String> genreValues) {
    if (this == all) return true;
    final values =
        genreValues.map((value) => value.trim().toLowerCase()).toSet();
    // Keep mixed 2.5D items separate from every existing explicit category.
    if (values.contains('2.5d')) return this == hybrid25d;
    final accepted = switch (this) {
      all || hybrid25d => const <String>{},
      anime => const {'裏番', '里番'},
      cg3d => const {'3dcg'},
      noodleAnime => const {'泡麵番', '泡面番'},
      motionAnime => const {'motion anime'},
      animation2d => const {'2d動畫', '2d动画'},
      mmd => const {'mmd'},
    };
    return values.any(accepted.contains);
  }
}

/// An empty selection means all, not an empty result set.
class HanimeBrowseOptions {
  HanimeBrowseOptions({
    required this.sort,
    Iterable<HanimeGenre> genres = const [],
  }) : _genres = Set.unmodifiable(genres.where((g) => g != HanimeGenre.all));

  const HanimeBrowseOptions.all({this.sort = HanimeSort.standard})
      : _genres = const {};

  final HanimeSort sort;
  final Set<HanimeGenre> _genres;

  List<HanimeGenre> get genres =>
      HanimeGenre.values.where(_genres.contains).toList(growable: false);
  bool get hasGenreFilter => _genres.isNotEmpty;
  bool get showsRankTabs => sort.isRanking && _genres.length > 1;
  bool get isUnion => !sort.isRanking && _genres.length > 1;

  String get genreSummary => switch (_genres.length) {
        0 => HanimeGenre.all.label,
        1 => _genres.single.label,
        final count => '已选 $count 项',
      };

  bool contains(HanimeGenre genre) =>
      genre == HanimeGenre.all ? _genres.isEmpty : _genres.contains(genre);

  HanimeBrowseOptions withSort(HanimeSort sort) =>
      HanimeBrowseOptions(sort: sort, genres: _genres);

  HanimeBrowseOptions toggleGenre(HanimeGenre genre) {
    if (genre == HanimeGenre.all) return HanimeBrowseOptions.all(sort: sort);
    final next = _genres.toSet();
    if (!next.remove(genre)) next.add(genre);
    return HanimeBrowseOptions(sort: sort, genres: next);
  }

  HanimeGenre activeRankGenre(HanimeGenre? preferred) =>
      _genres.contains(preferred) ? preferred! : genres.first;

  HanimeBrowseOptions forRankGenre(HanimeGenre? preferred) => showsRankTabs
      ? HanimeBrowseOptions(sort: sort, genres: [activeRankGenre(preferred)])
      : this;

  @override
  bool operator ==(Object other) =>
      other is HanimeBrowseOptions &&
      sort == other.sort &&
      _genres.length == other._genres.length &&
      _genres.containsAll(other._genres);

  @override
  int get hashCode => Object.hash(sort, Object.hashAllUnordered(_genres));
}

const defaultHanimeBrowseOptions = HanimeBrowseOptions.all();
