import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/browse_history_page.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:material_ui/material_ui.dart';

FeedItem _imageItem({
  String id = 'danbooru:1',
  SourceId source = SourceId.danbooru,
  String title = '海边的少女',
  String author = '画师甲',
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['landscape'],
}) {
  return FeedItem(
    id: id,
    source: source,
    kind: MediaKind.image,
    rating: rating,
    mediaUrl: 'https://cdn.example.test/$id.jpg',
    pageUrl: 'https://danbooru.example.test/posts/$id',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 1),
    title: title,
  );
}

FeedItem _videoItem({
  String id = 'bluesky:2',
  String title = '夜间飞行',
  String author = '画师乙',
}) {
  return FeedItem(
    id: id,
    source: SourceId.bluesky,
    kind: MediaKind.video,
    rating: ContentRating.general,
    mediaUrl: 'https://video.example.test/$id.m3u8',
    pageUrl: 'https://bsky.example.test/post/$id',
    authorName: author,
    tags: const ['sakuga'],
    publishedAt: DateTime.utc(2026, 12, 2),
    title: title,
  );
}

void main() {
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
    expect(find.textContaining('没有符合当前搜索'), findsOneWidget);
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
    expect(find.textContaining('还没有浏览记录'), findsOneWidget);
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
    expect(find.textContaining('还没有浏览记录'), findsOneWidget);
  });

  testWidgets('成人记录保留分级角标', (tester) async {
    await store.record(
      _imageItem(
        rating: ContentRating.adult,
        tags: const ['r-18'],
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('NSFW'), findsOneWidget);
    expect(find.text('海边的少女'), findsOneWidget);
  });
}
