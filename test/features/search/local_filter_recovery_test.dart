import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/search/local/local_search_view.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/incognito_preference.dart';

SavedItem _image(int id,
        {bool adult = false, SourceId source = SourceId.bluesky}) =>
    SavedItem(
      id: id,
      sha256: 'fixture-$id',
      authorName: '画师$id',
      kind: MediaKind.image.name,
      source: source.name,
      rating: (adult ? ContentRating.adult : ContentRating.general).name,
      pageUrl: 'https://fixture.invalid/$id',
      mediaUrl: 'hako://fixture/$id',
      isOnlineReference: true,
      tags: '["灯塔"]',
      width: 800,
      height: 600,
      savedAt: DateTime(2026, 12, id),
    );

class _Library implements SavedDatabase {
  final coast = [_image(2), _image(1)];
  final other = [_image(3, source: SourceId.danbooru)];
  int collectionWatches = 0;

  @override
  Stream<List<SavedItem>> watchActive({int? collectionId}) =>
      switch (collectionId) {
        1 => Stream.value(coast),
        2 => Stream.value([_image(4, adult: true)]),
        3 => Stream.value([]),
        4 => Stream.error(StateError('private location')),
        _ => Stream.value([...other, ...coast, _image(4, adult: true)]),
      };

  @override
  Stream<List<SavedItem>> watchUncategorized() => Stream.value(other);

  @override
  Stream<List<CollectionSummary>> watchCollectionsWithCount() {
    collectionWatches++;
    return Stream.value([
      for (final (id, name, count) in [
        (1, '海岸', 2),
        (2, '山间', 1),
        (3, '空夹', 0),
        (4, '离线', 0)
      ])
        CollectionSummary(
          collection:
              Collection(id: id, name: name, createdAt: DateTime(2026, 12, id)),
          itemCount: count,
        ),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Library> _open(WidgetTester tester,
    {required bool search,
    CustomBlockedTagsStore? blocks,
    IncognitoPreference? privacy,
    double scale = 1}) async {
  final db = _Library();
  final repository =
      SavedRepository(database: db, filesDirectory: Directory.systemTemp);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    // 与 HomeShell 一样，外层 Scaffold 会先消费一次键盘高度。
    home: Scaffold(
        body: search
            ? SearchPage(
                repository: repository,
                customBlockedTagsStore: blocks,
                incognitoPreference: privacy)
            : SavedPage(
                repository: repository, customBlockedTagsStore: blocks)),
  ));
  await tester.pumpAndSettle();
  if (search) await _tap(tester, '收藏库');
  return db;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).first;
  // 头部悬浮于列表顶部，滚动至中间再检查目标能否真实命中。
  if (target.hitTestable().evaluate().isEmpty) {
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pumpAndSettle();
  }
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  for (final search in [true, false]) {
    final page = search ? '搜索收藏库' : '收藏库';
    testWidgets('$page：显示全部类型只恢复当前夹内两张图，保留排序和查询', (tester) async {
      final db = await _open(tester, search: search);
      await _tap(tester, '海岸 (2)');
      if (search) {
        await _tap(tester, 'Bluesky');
        await tester.enterText(find.byType(TextField), '灯塔 -#草稿');
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.tune));
        await tester.pumpAndSettle();
        await _tap(tester, '规格');
        await _tap(tester, '横图');
        await _tap(tester, '最早优先');
        await _tap(tester, '应用筛选');
      } else {
        await _tap(tester, '最新');
      }
      await _tap(tester, '视频');
      expect(find.byType(SavedChannelCard), findsNothing);
      expect(find.byTooltip('重置筛选'), findsNothing);
      expect(find.text('重置筛选'), findsNothing);
      await _tap(tester, '显示全部类型');
      expect(
          tester
              .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
              .selected,
          isNull);
      expect(
          tester
              .widgetList<SavedChannelCard>(find.byType(SavedChannelCard))
              .map((c) => c.item.id),
          [1, 2]);
      expect(find.text('显示全部类型'), findsNothing);
      expect(db.collectionWatches, 1);
      if (search) {
        final view =
            tester.widget<LocalSearchView>(find.byType(LocalSearchView));
        expect(view.collectionId, 1);
        expect(view.selectedSourceKeys, {SourceId.bluesky.name});
        expect(view.aspectFilter.label, '横图');
        expect(view.sortOrder.label, '最早优先');
        expect(view.searchText, '灯塔 -#草稿');
        await _tap(tester, '视频');
        await tester.enterText(find.byType(TextField), '雨天');
        await tester.pumpAndSettle();
        expect(find.text('显示全部类型'), findsNothing);
        expect(find.text('没有符合当前条件的作品。'), findsOneWidget);
      } else {
        expect(find.text('最早'), findsOneWidget);
        await _tap(tester, '未分类');
        await _tap(tester, '视频');
        await _tap(tester, '显示全部类型');
        expect(
            tester
                .widget<SavedChannelCard>(find.byType(SavedChannelCard))
                .item
                .id,
            3);
      }
    });

    testWidgets('$page：恢复类型保留用户选择的分级且不揭开模糊', (tester) async {
      await _open(tester, search: search);
      await _tap(tester, '山间 (1)');
      await _tap(tester, '视频');
      expect(find.text('显示全部类型'), findsNothing);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pumpAndSettle();
      await _tap(tester, '显示全部类型');
      expect(find.text('恢复隐藏'), findsOneWidget);
      final card =
          tester.widget<SavedChannelCard>(find.byType(SavedChannelCard));
      expect(card.item.id, 4);
      expect(card.blurred, isTrue);
      await _tap(tester, '恢复隐藏');
      expect(find.byType(SavedChannelCard), findsNothing);
    });

    testWidgets('$page：分级隐藏、空夹、读取错误和屏蔽后均不提示恢复类型', (tester) async {
      final blocks = CustomBlockedTagsStore.memory();
      addTearDown(blocks.dispose);
      await _open(tester, search: search, blocks: blocks);
      await _tap(tester, '视频');
      expect(find.text('显示全部类型'), findsOneWidget);
      for (final folder in ['山间 (1)', '空夹 (0)', '离线 (0)']) {
        await _tap(tester, folder);
        expect(find.text('显示全部类型'), findsNothing);
        expect(find.text('重置筛选'), findsNothing);
        expect(find.byType(SavedChannelCard), findsNothing);
        if (folder == '空夹 (0)') expect(find.text('这个收藏夹还是空的。'), findsOneWidget);
        if (folder == '离线 (0)') {
          expect(find.text('无法读取收藏，请稍后再试。'), findsOneWidget);
          expect(find.textContaining('private location'), findsNothing);
        }
      }
      await _tap(tester, '海岸 (2)');
      expect(find.text('显示全部类型'), findsOneWidget);
      await blocks.add('灯塔');
      await tester.pumpAndSettle();
      expect(find.text('显示全部类型'), findsNothing);
      await _tap(tester, '全部');
      expect(find.byType(SavedChannelCard), findsNothing);
    });
  }

  testWidgets('换夹后不存在已选来源时，不能把来源无匹配误判为类型无匹配', (tester) async {
    await _open(tester, search: true);
    await _tap(tester, 'Danbooru');
    await _tap(tester, '视频');
    expect(find.text('显示全部类型'), findsOneWidget);
    await _tap(tester, '海岸 (2)');
    expect(find.text('显示全部类型'), findsNothing);
    await _tap(tester, '清除来源 (1)');
    expect(find.text('显示全部类型'), findsOneWidget);
    await _tap(tester, '显示全部类型');
    expect(
        tester
            .widget<LocalSearchView>(find.byType(LocalSearchView))
            .collectionId,
        1);
    expect(find.byType(SavedChannelCard), findsNWidgets(2));
  });

  for (final width in [320.0, 390.0]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('本地键盘 $width / $scale：来源不重复，多选可清除，排除标签可撤销', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 760);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        await _open(tester, search: true, scale: scale);
        await _tap(tester, 'Danbooru');
        await _tap(tester, 'Bluesky');
        await _tap(tester, '视频');
        final field = find.byType(TextField);
        await tester.ensureVisible(field);
        await tester.enterText(field, '灯塔 -#草稿');
        await tester.pumpAndSettle();
        expect(find.text('标签 1 · 来源 2'), findsOneWidget);
        expect(find.textContaining('来源: '), findsNWidgets(2));
        tester.view.viewInsets = const FakeViewPadding(bottom: 310);
        await tester.pumpAndSettle();
        expect(find.textContaining('来源: '), findsNothing);
        expect(find.text('标签 1 · 来源 2'), findsNothing);
        expect(find.text('清除来源 (2)'), findsOneWidget);
        expect(find.text('排除 -草稿'), findsOneWidget);
        expect(find.text('0 项'), findsOneWidget);
        expect(find.text('海岸 (2)'), findsOneWidget);
        final recovery = find.text('显示全部类型');
        await tester.ensureVisible(recovery);
        await tester.pumpAndSettle();
        expect(recovery.hitTestable(), findsOneWidget);
        expect(tester.getBottomRight(recovery).dy, lessThanOrEqualTo(450));
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(find.text('标签 1 · 来源 2'), findsOneWidget);
        expect(find.textContaining('来源: '), findsNWidgets(2));
        tester.view.viewInsets = const FakeViewPadding(bottom: 310);
        await tester.pumpAndSettle();
        await _tap(tester, '清除来源 (2)');
        expect(
            tester
                .widget<LocalSearchView>(find.byType(LocalSearchView))
                .selectedSourceKeys,
            isEmpty);
        await _tap(tester, '排除 -草稿');
        expect(tester.widget<TextField>(field).controller!.text, '灯塔');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('双模式各自保留选区，不保留组词；无痕切换清除两个草稿', (tester) async {
    final privacy = IncognitoPreference();
    addTearDown(privacy.dispose);
    await _open(tester, search: true, privacy: privacy);
    TextEditingController input() =>
        tester.widget<TextField>(find.byType(TextField)).controller!;
    await tester.enterText(find.byType(TextField), '本地灯塔');
    input().selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    await _tap(tester, '在线搜索');
    await tester.enterText(find.byType(TextField), 'ocean');
    input().value = const TextEditingValue(
        text: 'ocean',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 4));
    await _tap(tester, '收藏库');
    expect(
        input().selection, const TextSelection(baseOffset: 0, extentOffset: 2));
    await _tap(tester, '在线搜索');
    expect(input().selection, const TextSelection.collapsed(offset: 2));
    expect(input().value.composing, TextRange.empty);
    await privacy.setEnabled(true);
    await tester.pumpAndSettle();
    expect(input().text, isEmpty);
    await _tap(tester, '收藏库');
    expect(input().text, isEmpty);
  });
}
