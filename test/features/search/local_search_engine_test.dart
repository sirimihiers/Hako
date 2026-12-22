import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/search/local/local_search_engine.dart';
import 'package:hako/features/search/local/local_search_query.dart';

SavedItem _saved({
  int id = 1,
  String source = 'bluesky',
  String kind = 'image',
  String rating = 'general',
  String tags = '[]',
  String author = '画师甲',
  String pageUrl = 'https://example.test/1',
  int? width,
  int? height,
  DateTime? savedAt,
  bool online = false,
}) {
  return SavedItem(
    id: id,
    sha256: 'sha-$id',
    pageUrl: pageUrl,
    source: source,
    mediaUrl: 'https://cdn.test/$id.jpg',
    isOnlineReference: online ? true : null,
    onlineImageUrl: online ? 'https://cdn.test/$id-full.jpg' : null,
    onlinePreviewUrl: online ? 'https://cdn.test/$id-preview.jpg' : null,
    authorName: author,
    kind: kind,
    rating: rating,
    tags: tags,
    savedAt: savedAt ?? DateTime(2026, 12, 1, 12),
    width: width,
    height: height,
  );
}

bool _matches(
  SavedItem item,
  String text, {
  NsfwFilter nsfwFilter = NsfwFilter.includeNsfw,
  CustomBlockedTagsStore? blockedTagsStore,
  MediaKind? mediaFilter,
  AspectRatioFilter aspectFilter = AspectRatioFilter.all,
  Set<String> selectedSourceKeys = const {},
  List<DiscoverSourceOption> localOptions = const [],
}) {
  return matchesLocalSavedItem(
    item,
    LocalSearchQuery.parse(text),
    nsfwFilter: nsfwFilter,
    localOptions: localOptions,
    blockedTagsStore: blockedTagsStore,
    mediaFilter: mediaFilter,
    aspectFilter: aspectFilter,
    selectedSourceKeys: selectedSourceKeys,
  );
}

void main() {
  test('在线引用和离线作品可搜索实际站名，仍遵守精确标签与排除条件', () {
    for (final online in [true, false]) {
      final custom = _saved(
          source: 'custom',
          online: online,
          pageUrl: 'https://art.example.org/post/1',
          tags: '["pink sky"]');
      bool search(String text) =>
          matchesLocalSavedItem(custom, LocalSearchQuery.parse(text),
              nsfwFilter: NsfwFilter.sfwOnly,
              localOptions: const [],
              customSourceNames: const {'art.example.org': '冬日画集'});
      expect(search('冬日 #"pink sky"'), isTrue);
      expect(search('-冬日'), isFalse);
      expect(search('画集 -#"pink sky"'), isFalse);
      expect(
          _matches(
              _saved(
                  source: 'custom',
                  online: online,
                  pageUrl: 'https://twitter.com/artist/status/11'),
              'X'),
          isTrue);
    }
  });

  group('LocalSearchQuery', () {
    test('解析关键词、包含标签与排除标签', () {
      final query = LocalSearchQuery.parse('cat dog #Tag1 -#tag2');
      expect(query.keywords, ['cat', 'dog']);
      expect(query.tags.includeTags, ['Tag1']);
      expect(query.tags.excludeTags, ['tag2']);
    });

    test('支持引号与转义的精确标签', () {
      final query = LocalSearchQuery.parse(r'#"multi word" -#"bad tag"');
      expect(query.keywords, isEmpty);
      expect(query.tags.includeTags, ['multi word']);
      expect(query.tags.excludeTags, ['bad tag']);

      final escaped = LocalSearchQuery.parse(r'#"a\"b"');
      expect(escaped.tags.includeTags, ['a"b']);
    });

    test('空标签不进入条件，普通 -词 留在关键词里由匹配阶段处理', () {
      final query = LocalSearchQuery.parse('plain -excluded #""');
      expect(query.keywords, ['plain', '-excluded']);
      expect(query.tags.includeTags, isEmpty);
      expect(query.tags.excludeTags, isEmpty);
    });

    test('withTags 保留关键词并按需加引号', () {
      final query = LocalSearchQuery.parse('cat #old');
      final text = query.withTags(
        const DiscoverTagQuery(
          includeTags: ['new tag', 'plain'],
          excludeTags: ['bad'],
        ),
      );
      expect(text, 'cat #"new tag" #plain -#bad');
      expect(
          LocalSearchQuery.parse(text).tags.includeTags, ['new tag', 'plain']);
      expect(LocalSearchQuery.parse(text).keywords, ['cat']);
    });
  });

  group('matchesLocalSavedItem', () {
    test('默认 sfwOnly 隐藏成人内容，includeNsfw 放行', () {
      final adult = _saved(rating: 'adult', id: 2);
      expect(_matches(adult, '', nsfwFilter: NsfwFilter.sfwOnly), isFalse);
      expect(_matches(adult, '', nsfwFilter: NsfwFilter.includeNsfw), isTrue);
    });

    test('永久黑名单与个人屏蔽标签对本地文件和在线引用统一生效', () {
      final online = _saved(tags: '["#BLUE__SKY","safe"]', online: true);
      final local = _saved(id: 2, tags: '["blue sky"]');
      final store = CustomBlockedTagsStore.memory(initial: ['blue_sky']);
      addTearDown(store.dispose);
      expect(_matches(online, '', blockedTagsStore: store), isFalse);
      expect(_matches(local, '', blockedTagsStore: store), isFalse);
      expect(_matches(online, ''), isTrue);
      expect(_matches(local, ''), isTrue);
      expect(
        _matches(_saved(id: 3, tags: '["#REAL_PERSON"]'), '',
            nsfwFilter: NsfwFilter.includeNsfw),
        isFalse,
      );
      expect(
        _matches(_saved(id: 4, tags: 'not-json'), ''),
        isFalse,
      );
    });

    test('关键词匹配作者/来源/网址/标签，-词 排除', () {
      final item = _saved(
        author: '远山',
        pageUrl: 'https://example.test/star',
        tags: '["星象"]',
      );
      expect(_matches(item, '远山'), isTrue);
      expect(_matches(item, '星象'), isTrue);
      expect(_matches(item, 'example'), isTrue);
      expect(_matches(item, 'bluesky'), isTrue);
      expect(_matches(item, '能天使'), isFalse);
      expect(_matches(item, '-星象'), isFalse);
      expect(_matches(item, '-能天使'), isTrue);
    });

    test('#tag 精确包含与排除不区分大小写', () {
      final item = _saved(tags: '["Thick","Color"]');
      expect(_matches(item, '#thick'), isTrue);
      expect(_matches(item, '-#color'), isFalse);
      expect(_matches(item, '-#missing'), isTrue);
      expect(_matches(item, '#thick #color'), isTrue);
      expect(_matches(item, '#thick #missing'), isFalse);
    });

    test('关键词与 #tag / -#tag 支持跨语言同义词展开匹配与排除', () {
      final whiteHair = _saved(tags: '["white_hair","blue_eyes"]');
      expect(_matches(whiteHair, '白毛'), isTrue);
      expect(_matches(whiteHair, '#白毛'), isTrue);
      expect(_matches(whiteHair, '#白髪'), isTrue);
      expect(_matches(whiteHair, '白毛 #蓝瞳'), isTrue);
      expect(_matches(whiteHair, '-#白毛'), isFalse);
      expect(_matches(whiteHair, '-白毛'), isFalse);
      expect(_matches(whiteHair, '-#眼镜'), isTrue);

      final jaTagged = _saved(tags: '["黒タイツ","ツインテール"]');
      expect(_matches(jaTagged, '黑丝 #双马尾'), isTrue);
      expect(_matches(jaTagged, '黑丝 -#双马尾'), isFalse);
    });

    test('媒体类型与画幅条件', () {
      final portrait = _saved(kind: 'image', width: 800, height: 1200);
      final video = _saved(id: 2, kind: 'video', width: 1920, height: 1080);
      expect(_matches(portrait, '', mediaFilter: MediaKind.image), isTrue);
      expect(_matches(portrait, '', mediaFilter: MediaKind.video), isFalse);
      expect(_matches(video, '', mediaFilter: MediaKind.video), isTrue);
      expect(
        _matches(portrait, '', aspectFilter: AspectRatioFilter.portrait),
        isTrue,
      );
      expect(
        _matches(portrait, '', aspectFilter: AspectRatioFilter.landscape),
        isFalse,
      );
    });

    test('来源芯片按选项匹配，未选中来源时不限制', () {
      final item = _saved(source: SourceId.bluesky.name);
      final options = [DiscoverSourceOption.builtIn(SourceId.bluesky)];
      expect(
        _matches(item, '',
            localOptions: options, selectedSourceKeys: {SourceId.bluesky.name}),
        isTrue,
      );
      expect(
        _matches(item, '',
            localOptions: options,
            selectedSourceKeys: {SourceId.danbooru.name}),
        isFalse,
      );
      expect(_matches(item, ''), isTrue);
    });
  });

  test('推荐随搜索渠道及已选来源变化，浏览频道不能冒充远端标签检索', () {
    final pixiv = DiscoverSourceOption.pixivTagSearch();
    final dan = DiscoverSourceOption.builtIn(SourceId.danbooru);
    final artist = DiscoverSourceOption.pixivFollowLatest();
    final rank = DiscoverSourceOption.pixivRanking();
    final saved = DiscoverSourceOption.builtIn(SourceId.hanimeBookmarks);
    final blocked = CustomBlockedTagsStore.memory(initial: ['ocean']);
    addTearDown(blocked.dispose);
    List<String> tags(Set<String> keys) => onlineSuggestions(
          [pixiv, dan, artist, rank, saved],
          keys,
          nsfwFilter: NsfwFilter.sfwOnly,
          blockedTagsStore: blocked,
        );
    expect(tags({}).take(3), ['オリジナル', 'original', '風景']);
    expect(tags({dan.key}), contains('blue_sky'));
    expect(tags({dan.key}), isNot(contains('ocean')));
    expect(tags({dan.key}), isNot(contains('風景')));
    expect(tags({pixiv.key}), isNot(contains('original')));
    expect(tags({artist.key, rank.key, saved.key}), isEmpty);
    expect(
        onlineSuggestions([], {}, nsfwFilter: NsfwFilter.includeNsfw), isEmpty);
  });

  test('本地建议只取真实允许的记录，单项黑名单、分级和异常标签不能泄漏', () {
    final blocked = CustomBlockedTagsStore.memory(initial: ['draft_tag']);
    addTearDown(blocked.dispose);
    final records = [
      _saved(tags: '["blue sky","cloud"]'),
      _saved(id: 2, tags: '["#DRAFT TAG","private"]'),
      _saved(id: 3, tags: '["#REAL_PERSON","also-private"]'),
      _saved(id: 4, tags: '["sensitive-set"]', rating: 'adult'),
      _saved(id: 5, tags: '[12,"broken"]'),
    ];
    expect(
        visibleLocalTags(records,
            nsfwFilter: NsfwFilter.sfwOnly, blockedTagsStore: blocked),
        unorderedEquals(['blue sky', 'cloud']));
  });

  group('localPopularTags', () {
    test('按出现次数取前十，并可用推荐标签补到六个', () {
      final items = [
        _saved(id: 1, tags: '["a","b","c"]'),
        _saved(id: 2, tags: '["a","b","d"]'),
        _saved(id: 3, tags: '["a","e","f"]'),
      ];
      final tags = localPopularTags(items);
      expect(tags.take(2), ['a', 'b']);
      expect(tags.take(6).toSet(), {'a', 'b', 'c', 'd', 'e', 'f'});
      final ranked = localPopularTags(items, includeFallback: false);
      expect(ranked.take(2), ['a', 'b']);
      expect(ranked.toSet(), {'a', 'b', 'c', 'd', 'e', 'f'});
    });

    test('标签不足六个时追加推荐标签且去重', () {
      final items = [_saved(tags: '["original"]')];
      final tags = localPopularTags(items);
      expect(tags.first, 'original');
      expect(tags.length, 6);
      expect(tags.where((t) => t == 'original'), hasLength(1));
    });

    test('损坏的标签 JSON 按无标签处理', () {
      final tags =
          localPopularTags([_saved(tags: 'not-json')], includeFallback: false);
      expect(tags, isEmpty);
    });
  });

  group('sortSavedItems', () {
    final older = _saved(
      id: 1,
      savedAt: DateTime(2026, 12, 1),
      width: 100,
      height: 100,
    );
    final newer = _saved(
      id: 2,
      savedAt: DateTime(2026, 12, 5),
      width: 200,
      height: 200,
    );

    test('最新优先与最早优先', () {
      final newest = [older, newer];
      sortSavedItems(newest, sortOrder: FeedSortOrder.newest);
      expect(newest.map((item) => item.id), [2, 1]);

      final oldest = [newer, older];
      sortSavedItems(oldest, sortOrder: FeedSortOrder.oldest);
      expect(oldest.map((item) => item.id), [1, 2]);
    });

    test('高清优先先比像素再按时间', () {
      final items = [older, newer];
      sortSavedItems(items, sortOrder: FeedSortOrder.highRes);
      expect(items.map((item) => item.id), [2, 1]);
    });
  });

  group('标签解码缓存', () {
    test('相同标签 JSON 返回一致且不可变的结果', () {
      final item = _saved(tags: '["original","sky"]');
      final first = savedTagsOf(item);
      final second = savedTagsOf(item);
      expect(first, ['original', 'sky']);
      expect(identical(first, second), isTrue);
      expect(() => first.add('mutated'), throwsUnsupportedError);
      expect(() => savedTagsOf(item).clear(), throwsUnsupportedError);
    });

    test('原始标签 JSON 变化后准确反映新标签', () {
      final before = _saved(tags: '["old"]');
      expect(savedTagsOf(before), ['old']);
      final after = _saved(tags: '["new","fresh"]');
      expect(savedTagsOf(after), ['new', 'fresh']);
      expect(
        matchesLocalSavedItem(
          after,
          LocalSearchQuery.parse('#fresh'),
          nsfwFilter: NsfwFilter.includeNsfw,
          localOptions: const [],
        ),
        isTrue,
      );
    });

    test('畸形、空与非字符串标签保持原有容错且不写入缓存', () {
      resetSavedTagsCache();
      for (final raw in [
        '',
        'not-json',
        '{"a":1}',
        '[12,"broken"]',
        '[null]',
      ]) {
        expect(savedTagsOf(_saved(tags: raw)), isEmpty, reason: raw);
      }
      expect(savedTagsCacheSize, 0);
      expect(savedTagsOf(_saved(tags: '[]')), isEmpty);
      expect(savedTagsCacheSize, 1);
    });

    test('超长标签文本跳过缓存，常规条目按精确 LRU 顺序淘汰', () {
      resetSavedTagsCache();
      final hugeTag = 'a' * (savedTagsCacheMaxRawLength + 32);
      final hugeRaw = '["$hugeTag"]';
      expect(savedTagsOf(_saved(tags: hugeRaw)), [hugeTag]);
      expect(savedTagsCacheSize, 0);

      // 精确验证 LRU：访问最老键 tag-0 后，应淘汰 tag-1 而保留 tag-0。
      final firstItem = _saved(id: 0, tags: '["tag-0"]');
      final secondItem = _saved(id: 1, tags: '["tag-1"]');
      final firstList = savedTagsOf(firstItem);
      final secondList = savedTagsOf(secondItem);
      for (var i = 2; i < savedTagsCacheLimit; i++) {
        savedTagsOf(_saved(id: i, tags: '["tag-$i"]'));
      }
      expect(savedTagsCacheSize, savedTagsCacheLimit);
      // 刷新 tag-0 使其成为最近使用。
      expect(identical(savedTagsOf(firstItem), firstList), isTrue);
      // 插入一个新键触发淘汰：tag-1 应被淘汰，tag-0 保留原实例。
      savedTagsOf(_saved(id: savedTagsCacheLimit, tags: '["tag-new"]'));
      expect(savedTagsCacheSize, savedTagsCacheLimit);
      expect(identical(savedTagsOf(firstItem), firstList), isTrue);
      expect(identical(savedTagsOf(secondItem), secondList), isFalse);
    });
  });
}
