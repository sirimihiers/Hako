import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:hako/features/discover/channel_source_menu.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';

void main() {
  testWidgets('榜单在原站二级菜单内；各站模式互斥、其他站保留，未验证入口不显示', (tester) async {
    const prefs =
        SourcesPreferences(enableDanbooru: true, enableSakugabooru: true);
    final options =
        collectDiscoverSourceOptions(prefs: prefs, includeBooruRankings: true);
    final draft = <DiscoverSourceOption>{};
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
      builder: (context, setState) => ChannelSourceMenu(
        options: options,
        selectedKeys: draft.map((o) => o.key).toSet(),
        onToggle: (option) => setState(() => option.toggleIn(draft)),
        onClear: () => setState(draft.clear),
      ),
    ))));
    Future<void> choose(String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
    }

    expect(find.text('日榜'), findsNothing);
    await choose('Danbooru');
    expect(find.text('近24小时'), findsNothing);
    expect(find.text('精选'), findsNothing);
    expect(find.textContaining('只筛选已加载'), findsOneWidget);
    await choose('最新');
    expect(draft.single.key, 'danbooru');
    await choose('日榜');
    expect(draft.single.booruRanking!.mode.label, '日榜');
    await choose('周榜');
    expect(draft.single.booruRanking!.mode.label, '周榜');
    await back();
    await choose('Sakugabooru');
    await choose('近24小时');
    expect(draft.map((o) => o.booruRanking!.mode.label),
        unorderedEquals(['周榜', '近24小时']));
    await back();
    await choose('Danbooru');
    await choose('最新');
    expect(draft.map((o) => o.key), contains('danbooru'));
    expect(draft, hasLength(2));
    await back();
    await choose('全部来源');
    expect(draft, isEmpty);
  });

  testWidgets(
      'Pixiv、排行榜与画师订阅支持根级左侧全选/半选与二级头部全选/取消全选',
      (tester) async {
    final options = [
      DiscoverSourceOption.pixivTagSearch(),
      DiscoverSourceOption.pixivFollowLatest(),
      DiscoverSourceOption.pixivTop(),
      DiscoverSourceOption.pixivRanking(mode: PixivRankingMode.daily),
      DiscoverSourceOption.pixivRanking(mode: PixivRankingMode.weekly),
      DiscoverSourceOption.pixivArtist(
        const FollowedArtist(
          id: 'pixiv:1',
          name: '画师A',
          platform: ArtistPlatform.pixiv,
          identifier: '1',
          profileUrl: 'https://www.pixiv.net/users/1',
          host: 'www.pixiv.net',
        ),
      ),
      DiscoverSourceOption.xArtist(
        const FollowedArtist(
          id: 'x:alice',
          name: '画师B',
          platform: ArtistPlatform.x,
          identifier: 'alice',
          profileUrl: 'https://x.com/alice',
          host: 'x.com',
        ),
      ),
    ];
    final draft = <DiscoverSourceOption>{};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => ChannelSourceMenu(
            options: options,
            selectedKeys: draft.map((o) => o.key).toSet(),
            onToggle: (option) => setState(() => option.toggleIn(draft)),
            onClear: () => setState(draft.clear),
          ),
        ),
      ),
    ));

    // Root Pixiv toggle-all: unchecked -> all 5 -> unchecked
    await tester.tap(find.byTooltip('全选 Pixiv'));
    await tester.pumpAndSettle();
    expect(draft.map((o) => o.key), unorderedEquals([
      'pixiv:tag_search',
      'pixiv:follow_latest',
      'pixiv:top',
      'pixiv:ranking:daily:sfw',
      'pixiv:ranking:weekly:sfw',
    ]));
    expect(find.byTooltip('取消全选 Pixiv'), findsOneWidget);

    await tester.tap(find.byTooltip('取消全选 Pixiv'));
    await tester.pumpAndSettle();
    expect(draft, isEmpty);

    // Drill into Pixiv -> header 全选 -> sub-branch Pixiv 排行榜 toggle-all
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '全选'));
    await tester.pumpAndSettle();
    expect(draft, hasLength(5));
    expect(find.widgetWithText(TextButton, '取消全选'), findsOneWidget);

    await tester.tap(find.byTooltip('取消全选 Pixiv 排行榜'));
    await tester.pumpAndSettle();
    expect(draft.map((o) => o.key), unorderedEquals([
      'pixiv:tag_search',
      'pixiv:follow_latest',
      'pixiv:top',
    ]));
    expect(find.widgetWithText(TextButton, '全选'), findsOneWidget);

    // Back to root -> Pixiv shows partial state, tapping toggle-all selects remaining rankings.
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.indeterminate_check_box_rounded), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.byTooltip('全选 Pixiv'));
    await tester.pumpAndSettle();
    expect(draft, hasLength(5));

    // Enter Pixiv -> Pixiv 排行榜 -> header 取消全选 / 全选
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pixiv 排行榜'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消全选'));
    await tester.pumpAndSettle();
    expect(draft, hasLength(3));
    await tester.tap(find.widgetWithText(TextButton, '全选'));
    await tester.pumpAndSettle();
    expect(draft, hasLength(5));

    // Back to root -> 画师订阅 root toggle-all & header action
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全选 画师订阅'));
    await tester.pumpAndSettle();
    expect(draft.map((o) => o.key),
        containsAll(['pixiv:artist:pixiv:1', 'x:artist:x:alice']));
    await tester.tap(find.byTooltip('取消全选 画师订阅'));
    await tester.pumpAndSettle();
    expect(draft.where((o) => o.key.contains(':artist:')), isEmpty);

    await tester.tap(find.text('画师订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '全选'));
    await tester.pumpAndSettle();
    expect(draft.where((o) => o.key.contains(':artist:')), hasLength(2));
    await tester.tap(find.widgetWithText(TextButton, '取消全选'));
    await tester.pumpAndSettle();
    expect(draft.where((o) => o.key.contains(':artist:')), isEmpty);
  });

  testWidgets('Booru 根级左侧快捷切换默认选中最新并支持一键取消，子级无全选',
      (tester) async {
    const prefs =
        SourcesPreferences(enableDanbooru: true, enableSakugabooru: true);
    final options =
        collectDiscoverSourceOptions(prefs: prefs, includeBooruRankings: true);
    final draft = <DiscoverSourceOption>{};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => ChannelSourceMenu(
            options: options,
            selectedKeys: draft.map((o) => o.key).toSet(),
            onToggle: (option) => setState(() => option.toggleIn(draft)),
            onClear: () => setState(draft.clear),
          ),
        ),
      ),
    ));

    // None selected -> left toggle selects latest ('danbooru')
    await tester.tap(find.byTooltip('全选 Danbooru'));
    await tester.pumpAndSettle();
    expect(draft.map((o) => o.key), ['danbooru']);
    expect(find.byTooltip('取消全选 Danbooru'), findsOneWidget);

    // Tap again -> deselects
    await tester.tap(find.byTooltip('取消全选 Danbooru'));
    await tester.pumpAndSettle();
    expect(draft, isEmpty);

    // Enter Danbooru -> no header 全选 button, pick 日榜, return to root -> left toggle clears 日榜
    await tester.tap(find.text('Danbooru'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '全选'), findsNothing);
    expect(find.widgetWithText(TextButton, '取消全选'), findsNothing);
    await tester.tap(find.text('日榜'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消全选 Danbooru'), findsOneWidget);

    await tester.tap(find.byTooltip('取消全选 Danbooru'));
    await tester.pumpAndSettle();
    expect(draft, isEmpty);
  });
}
