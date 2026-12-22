import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/browse_history_page.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/embed_player_page.dart';
import 'package:hako/features/video/video_link.dart';
import 'package:hako/shared/media_headers.dart';

import '../../support/fake_inappwebview_platform.dart';

FeedItem _imageItem({
  String id = 'danbooru:1',
  SourceId source = SourceId.danbooru,
  String title = '海边的少女',
  String author = '画师甲',
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['landscape'],
  String? pageUrl,
  String? thumbnailUrl,
}) {
  return FeedItem(
    id: id,
    source: source,
    kind: MediaKind.image,
    rating: rating,
    hasExplicitAdultRating: rating == ContentRating.adult,
    mediaUrl: 'https://cdn.example.test/$id.jpg',
    pageUrl: pageUrl ?? 'https://danbooru.example.test/posts/$id',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 1),
    title: title,
    thumbnailUrl: thumbnailUrl,
  );
}

FeedItem _videoItem({
  String id = 'bluesky:2',
  SourceId source = SourceId.bluesky,
  String title = '夜间飞行',
  String author = '画师乙',
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['sakuga'],
  String? pageUrl,
}) {
  return FeedItem(
    id: id,
    source: source,
    kind: MediaKind.video,
    rating: rating,
    mediaUrl: 'https://video.example.test/$id.m3u8',
    pageUrl: pageUrl ?? 'https://bsky.example.test/post/$id',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 2),
    title: title,
  );
}

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = FakeInAppWebViewPlatform());

  late BrowseHistoryStore store;

  setUp(() {
    store = BrowseHistoryStore(resolveFile: () async => null);
  });

  Widget app() => MaterialApp(home: BrowseHistoryPage(store: store));

  testWidgets('历史列表用作品页主机还原已配置的来源名', (tester) async {
    await store.record(_imageItem(source: SourceId.custom));
    await tester.pumpWidget(MaterialApp(
        home: BrowseHistoryPage(
            store: store,
            customSourceNames: const {'danbooru.example.test': '本地画集'})));
    await tester.pumpAndSettle();
    expect(find.textContaining('画师甲 · 本地画集'), findsOneWidget);
  });

  testWidgets('历史页展示记录并支持关键词搜索', (tester) async {
    await store.record(_imageItem());
    await store.record(_videoItem());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('海边的少女'), findsOneWidget);
    expect(find.text('夜间飞行'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '海边');
    await tester.pump();
    expect(find.text('海边的少女'), findsOneWidget);
    expect(find.text('夜间飞行'), findsNothing);

    await tester.enterText(find.byType(TextField), '不存在');
    await tester.pump();
    expect(find.textContaining('没有匹配的记录'), findsOneWidget);
  });

  testWidgets('类型与来源筛选芯片只显示对应记录', (tester) async {
    await store.record(_imageItem());
    await store.record(_videoItem());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(find.text('夜间飞行'), findsOneWidget);
    expect(find.text('海边的少女'), findsNothing);

    await tester.tap(find.text('Bluesky'));
    await tester.pumpAndSettle();
    expect(find.text('夜间飞行'), findsOneWidget);

    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(find.text('海边的少女'), findsOneWidget);
    expect(find.text('夜间飞行'), findsNothing);
  });

  testWidgets('多选批量删除与全选当前筛选', (tester) async {
    await store.record(_imageItem());
    await store.record(_videoItem());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('海边的少女'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 条'), findsOneWidget);

    await tester.tap(find.text('删除选中（1）'));
    await tester.pumpAndSettle();
    expect(find.text('海边的少女'), findsNothing);
    expect(store.length, 1);

    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选当前筛选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 条'), findsOneWidget);
    await tester.tap(find.text('删除选中（1）'));
    await tester.pumpAndSettle();
    expect(store.length, 0);
    expect(find.textContaining('暂无浏览记录'), findsOneWidget);
  });

  testWidgets('清空全部历史需要确认且只清理历史', (tester) async {
    await store.record(_imageItem());
    await store.record(_videoItem());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('清空全部历史'));
    await tester.tap(find.text('清空全部历史'));
    await tester.pumpAndSettle();
    expect(find.text('清空浏览历史'), findsOneWidget);

    // 弹窗动作在页面「清空」按钮之后进入树，取最后一个即确认按钮。
    await tester.tap(find.text('清空').last);
    await tester.pumpAndSettle();
    expect(store.length, 0);
    expect(find.textContaining('暂无浏览记录'), findsOneWidget);
  });

  testWidgets('默认 sfwOnly 隐藏成人项，切换 NSFW 三态后正确过滤并保留角标', (tester) async {
    await store.record(
      _imageItem(id: 'danbooru:safe', title: '全年龄作品'),
    );
    await store.record(
      _imageItem(
        id: 'bluesky:adult',
        source: SourceId.bluesky,
        title: '成人作品',
        rating: ContentRating.adult,
        tags: const ['r-18'],
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('全年龄作品'), findsOneWidget);
    expect(find.text('成人作品'), findsNothing);
    expect(find.text('NSFW'), findsNothing);
    // 来源芯片不得泄露被隐藏成人项的来源。
    expect(find.text('Bluesky'), findsNothing);

    await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tester.pumpAndSettle();
    expect(find.text('全年龄作品'), findsOneWidget);
    expect(find.text('成人作品'), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);
    expect(find.text('Bluesky'), findsOneWidget);

    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    expect(find.text('全年龄作品'), findsNothing);
    expect(find.text('成人作品'), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);
  });

  testWidgets('自定义屏蔽词实时隐藏记录且不泄露来源芯片，全选不勾选隐藏项', (tester) async {
    final blocked = CustomBlockedTagsStore.memory();
    addTearDown(blocked.dispose);
    await store.record(
      _imageItem(
        id: 'danbooru:visible',
        source: SourceId.danbooru,
        title: '可见作品',
        tags: const ['sky'],
      ),
    );
    await store.record(
      _imageItem(
        id: 'bluesky:blocked',
        source: SourceId.bluesky,
        title: '将被屏蔽作品',
        tags: const ['secret_word'],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowseHistoryPage(
          store: store,
          customBlockedTagsStore: blocked,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('将被屏蔽作品'), findsOneWidget);
    expect(find.text('Bluesky'), findsOneWidget);

    await blocked.add('secret_word');
    await tester.pumpAndSettle();

    expect(find.text('可见作品'), findsOneWidget);
    expect(find.text('将被屏蔽作品'), findsNothing);
    expect(find.text('Bluesky'), findsNothing);

    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选当前筛选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 条'), findsOneWidget);

    await tester.tap(find.text('删除选中（1）'));
    await tester.pumpAndSettle();
    expect(store.length, 1);
    expect(store.entries.single.itemId, 'bluesky:blocked');
  });

  testWidgets('缩略图按来源补齐 Referer 请求头', (tester) async {
    await store.record(
      _imageItem(
        id: 'pixiv:101',
        source: SourceId.custom,
        title: 'Pixiv 作品',
        pageUrl: 'https://www.pixiv.net/artworks/101',
        thumbnailUrl: 'https://i.pximg.net/img-master/101.jpg',
      ),
    );
    await store.record(
      _imageItem(
        id: 'browser:202',
        source: SourceId.browser,
        title: '浏览器作品',
        pageUrl: 'https://example.org/post/202?token=secret',
        thumbnailUrl: 'https://cdn.example.org/thumb.jpg',
      ),
    );
    await tester.pumpWidget(app());
    await tester.pump();

    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2));
    final byUrl = {
      for (final widget in images)
        if (widget.image case ResizeImage(:final NetworkImage imageProvider))
          imageProvider.url: imageProvider.headers
        else if (widget.image case NetworkImage net)
          net.url: net.headers,
    };
    expect(
      byUrl['https://i.pximg.net/img-master/101.jpg'],
      networkMediaHeaders(
        mediaUrl: 'https://i.pximg.net/img-master/101.jpg',
        pageUrl: 'https://www.pixiv.net/artworks/101',
      ),
    );
    expect(
      byUrl['https://i.pximg.net/img-master/101.jpg']?['Referer'],
      pixivWebReferer,
    );
    expect(
      byUrl['https://cdn.example.org/thumb.jpg'],
      browserPreviewHeaders(
        mediaUrl: 'https://cdn.example.org/thumb.jpg',
        pageUrl: 'https://example.org/post/202?token=secret',
      ),
    );
    expect(
      byUrl['https://cdn.example.org/thumb.jpg']?['Referer'],
      'https://example.org/',
    );
  });

  testWidgets('常规点击安全回访：本地已保存打开详情', (tester) async {
    final (dir, repo) = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('history_saved_test_');
      final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
      final repo = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: filesDir,
      );
      final savedItem = _imageItem(
        id: 'danbooru:saved',
        title: '已保存作品',
        author: '收藏画师',
        pageUrl: 'https://danbooru.example.test/posts/saved',
      );
      await repo.save(
        item: savedItem,
        bytes: Uint8List.fromList(utf8.encode('saved-bytes')),
      );
      return (dir, repo);
    }))!;
    await store.record(
      _imageItem(
        id: 'danbooru:saved',
        title: '已保存作品',
        author: '收藏画师',
        pageUrl: 'https://danbooru.example.test/posts/saved',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: BrowseHistoryPage(store: store, repository: repo),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('已保存作品'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(find.text('加入收藏夹'), findsOneWidget);
    expect(find.text('移入回收站'), findsOneWidget);
    await tester.runAsync(() async {
      await repo.database.close();
      await dir.delete(recursive: true);
    });
  });

  testWidgets('常规点击安全回访：三站视频打开 EmbedPlayerPage', (tester) async {
    await store.record(
      _videoItem(
        id: 'youtube:abc',
        source: SourceId.browser,
        title: '嵌入视频',
        pageUrl: 'https://youtu.be/AbCdEfGh123',
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    await tester.tap(find.text('嵌入视频'));
    await tester.pumpAndSettle();

    expect(find.byType(EmbedPlayerPage), findsOneWidget);
    final webView = tester.widget<InAppWebView>(
      find.descendant(
        of: find.byType(EmbedPlayerPage),
        matching: find.byType(InAppWebView),
      ),
    );
    expect(
      webView.platform.params.initialUrlRequest?.url.toString(),
      'https://www.youtube.com/embed/AbCdEfGh123',
    );
    expect(
      webView.platform.params.initialUrlRequest?.headers,
      {'Referer': youtubeEmbedReferer},
    );
  });

  testWidgets('常规点击安全回访：Hanime 未启用拦截提示、插件未保存拒绝直连', (tester) async {
    final sourcesStore = SourcesStore.memory();
    addTearDown(sourcesStore.dispose);
    await store.record(
      _videoItem(
        id: 'hanime:12345',
        source: SourceId.hanime,
        title: 'Hanime 历史',
        rating: ContentRating.adult,
        pageUrl: 'https://hanime1.me/watch?v=12345',
        tags: const ['r-18'],
      ),
    );
    await store.record(
      _imageItem(
        id: 'plugin:demo:1',
        source: SourceId.custom,
        title: '插件历史',
        pageUrl: 'https://plugin.example.test/work/1',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowseHistoryPage(
          store: store,
          sourcesStore: sourcesStore,
          initialNsfwFilter: NsfwFilter.includeNsfw,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Hanime 历史'));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1 来源当前未启用，可在设置中开启后回看。'), findsOneWidget);

    await tester.tap(find.text('插件历史'));
    await tester.pumpAndSettle();
    expect(find.text('本地来源插件的在线记录请回到发现页打开。'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('历史回访精确匹配 saved:<sha256> 且在线多图歧义时拒绝误开', (tester) async {
    final (dir, repo, firstSaved, secondSaved) = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('history_exact_match_');
      final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
      final repo = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: filesDir,
      );
      final firstItem = _imageItem(
        id: 'danbooru:multi-1',
        title: '同页图一',
        author: '画师一',
        pageUrl: 'https://danbooru.donmai.us/posts/9001',
      );
      final secondItem = _imageItem(
        id: 'danbooru:multi-2',
        title: '同页图二',
        author: '画师二',
        pageUrl: 'https://danbooru.donmai.us/posts/9001',
      );
      await repo.save(
        item: firstItem,
        bytes: Uint8List.fromList(utf8.encode('first-image-bytes')),
      );
      await repo.save(
        item: secondItem,
        bytes: Uint8List.fromList(utf8.encode('second-image-bytes')),
      );
      final active = await repo.database.watchActive().first;
      final firstSaved = active.firstWhere((row) => row.authorName == '画师一');
      final secondSaved = active.firstWhere((row) => row.authorName == '画师二');
      return (dir, repo, firstSaved, secondSaved);
    }))!;
    addTearDown(() async {
      await tester.runAsync(() async {
        await repo.database.close();
        if (await dir.exists()) await dir.delete(recursive: true);
      });
    });

    // 1. saved:<sha256> 即使 pageUrl 为空，也能精确匹配到对应本地作品。
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'saved:${firstSaved.sha256}',
        itemId: 'saved:${firstSaved.sha256}',
        kind: MediaKind.image,
        source: SourceId.danbooru,
        title: '按 SHA 精确匹配',
        authorName: '画师一',
        pageUrl: '',
        rating: ContentRating.general,
        tags: const ['landscape'],
        viewedAt: DateTime.utc(2026, 12, 3),
      ),
    );
    // 2. 在线记录对应同一 pageUrl 下两项已保存作品 -> 有歧义拒绝自动打开。
    await store.record(
      _imageItem(
        id: 'danbooru:online-multi',
        title: '同页歧义在线记录',
        author: '画师二',
        pageUrl: 'https://danbooru.donmai.us/posts/9001',
      ),
    );
    expect(secondSaved.sha256, isNot(firstSaved.sha256));

    await tester.pumpWidget(
      MaterialApp(home: BrowseHistoryPage(store: store, repository: repo)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('同页歧义在线记录'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text('该作品页对应多项已保存内容，请到收藏库中选择打开。'), findsOneWidget);
    expect(find.text('加入收藏夹'), findsNothing);

    await tester.tap(find.text('按 SHA 精确匹配'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text('加入收藏夹'), findsOneWidget);
    expect(find.text('画师一'), findsWidgets);
  });

  testWidgets('历史页仅 NSFW 遵循 matchesVerifiedRating，排除未确认成人、R-18G 与旧数据，保留已确认成人与合规 Hanime',
      (tester) async {
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'verified-r18',
        itemId: 'danbooru:r18',
        kind: MediaKind.image,
        source: SourceId.danbooru,
        title: '明确 R18',
        authorName: '画师',
        pageUrl: 'https://danbooru.donmai.us/posts/100',
        rating: ContentRating.adult,
        hasExplicitAdultRating: true,
        tags: const ['original'],
        viewedAt: DateTime.utc(2026, 12, 5),
      ),
    );
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'inferred-adult',
        itemId: 'browser:inferred',
        kind: MediaKind.image,
        source: SourceId.browser,
        title: '保守推断成人',
        authorName: '画师',
        pageUrl: 'https://example.org/p/1',
        rating: ContentRating.adult,
        hasExplicitAdultRating: false,
        tags: const ['original'],
        viewedAt: DateTime.utc(2026, 12, 4),
      ),
    );
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'legacy-adult',
        itemId: 'danbooru:legacy',
        kind: MediaKind.image,
        source: SourceId.danbooru,
        title: '无明确证据旧数据',
        authorName: '画师',
        pageUrl: 'https://danbooru.donmai.us/posts/101',
        rating: ContentRating.adult,
        tags: const ['original'],
        viewedAt: DateTime.utc(2026, 12, 3),
      ),
    );
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'r18g-work',
        itemId: 'pixiv:r18g',
        kind: MediaKind.image,
        source: SourceId.custom,
        title: 'R18G 排除项',
        authorName: '画师',
        pageUrl: 'https://www.pixiv.net/artworks/102',
        rating: ContentRating.adult,
        hasExplicitAdultRating: true,
        pixivXRestrict: 2,
        tags: const ['R-18G'],
        viewedAt: DateTime.utc(2026, 12, 2),
      ),
    );
    await store.recordEntry(
      BrowseHistoryEntry(
        id: 'hanime-valid',
        itemId: 'hanime:777',
        kind: MediaKind.video,
        source: SourceId.hanime,
        title: '合规 Hanime',
        authorName: '制作组',
        pageUrl: 'https://hanime1.me/watch?v=777',
        rating: ContentRating.adult,
        tags: const ['裏番', 'original'],
        viewedAt: DateTime.utc(2026, 12, 1),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: BrowseHistoryPage(
          store: store,
          initialNsfwFilter: NsfwFilter.nsfwOnly,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('明确 R18'), findsOneWidget);
    expect(find.text('合规 Hanime'), findsOneWidget);
    expect(find.text('保守推断成人'), findsNothing);
    expect(find.text('无明确证据旧数据'), findsNothing);
    expect(find.text('R18G 排除项'), findsNothing);
  });
}
