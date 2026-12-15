import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/channel_source_menu.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_browse_presets.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/hanime_browse_presets_bar.dart';
import 'package:hako/features/discover/model/feed_item.dart'
    show MediaKind, SourceId;
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/state/discover_feed_coordinator.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/channel_filter_popup.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

final _monthly =
    HanimeBrowseOptions(sort: HanimeSort.monthly, genres: [HanimeGenre.anime]);

class _MemoryPresets implements HanimeBrowsePresets {
  List<HanimeBrowseOptions> value = defaultHanimeBrowsePresets;
  int writes = 0;

  @override
  Future<List<HanimeBrowseOptions>> load() async => value;

  @override
  Future<void> save(Iterable<HanimeBrowseOptions> presets) async {
    writes++;
    value = presets.toList();
  }
}

class _OfflinePreferences extends SourcesPreferences {
  _OfflinePreferences(this.client) : super(enableHanime: true);

  final http.Client client;

  @override
  List<FeedSource> buildSources({
    http.Client? client,
    String? tagOverride,
    PixivHttpBridge? pixivBridge,
    Iterable<PixivRankingMode>? rankingModes,
  }) =>
      [
        HanimeFeedSource(
          client: this.client,
          query: DiscoverTagQuery.parse(tagOverride ?? '').includeQuery,
        ),
      ];
}

void main() {
  test(
      'preset files round-trip, stay scoped to enum pairs and preserve empty lists',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('hako_presets_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/hanime-browse-presets.json');
    HanimeBrowsePresets open() =>
        HanimeBrowsePresets(resolveFile: () async => file);

    final store = open();
    expect(await store.load(), defaultHanimeBrowsePresets);
    await store.save([_monthly, _monthly]);
    expect(await open().load(), [_monthly]);
    expect(await file.readAsString(),
        '{"version":2,"presets":[{"sort":"monthly","genres":["anime"]}]}');
    final extraPresets = [
      for (final genre in [
        HanimeGenre.noodleAnime,
        HanimeGenre.motionAnime,
        HanimeGenre.animation2d,
        HanimeGenre.mmd,
        HanimeGenre.hybrid25d,
      ])
        HanimeBrowseOptions(sort: HanimeSort.daily, genres: [genre]),
    ];
    final combined = HanimeBrowseOptions(
      sort: HanimeSort.weekly,
      genres: [HanimeGenre.hybrid25d, HanimeGenre.cg3d],
    );
    await store
        .save([...defaultHanimeBrowsePresets, ...extraPresets, combined]);
    expect(await open().load(),
        [...defaultHanimeBrowsePresets, ...extraPresets, combined]);

    await store.save([]);
    expect(await open().load(), isEmpty);

    await file.writeAsString('{"version":1,"presets":['
        '{"sort":"daily","genre":"cg3d"},null,'
        '{"sort":"invalid","genre":"anime"},'
        '{"sort":"daily","genre":"cg3d"}]}');
    expect(await open().load(), [defaultHanimeBrowsePresets.first]);
    await file.writeAsString('{"version":2,"presets":['
        '{"sort":"daily","genres":[]},'
        '{"sort":"weekly","genres":["bogus"]},'
        '{"sort":"monthly","genres":"anime"},'
        '{"sort":"daily","genres":["mmd","all"]}]}');
    expect(await open().load(),
        [const HanimeBrowseOptions.all(sort: HanimeSort.daily)]);
    await file.writeAsString('{broken');
    expect(await open().load(), defaultHanimeBrowsePresets);
  });

  test('interrupted preference write does not prevent retry', () async {
    final directory =
        await Directory.systemTemp.createTemp('hako_presets_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/presets.json');
    var blocked = false;
    final store = HanimeBrowsePresets(resolveFile: () async {
      if (blocked) throw const FileSystemException('unavailable');
      return file;
    });
    await store.save(defaultHanimeBrowsePresets);
    blocked = true;
    await expectLater(
        store.save([_monthly]), throwsA(isA<FileSystemException>()));
    blocked = false;
    expect(await store.load(), defaultHanimeBrowsePresets);
    await store.save([_monthly]);
    expect(await store.load(), [_monthly]);
  });

  testWidgets('management can save/remove and close without changing browsing',
      (tester) async {
    final store = _MemoryPresets();
    final activated = <HanimeBrowseOptions>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HanimeBrowsePresetsBar(
          active: _monthly,
          onApply: activated.add,
          store: store,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('里番 · 周榜'));
    expect(activated, [defaultHanimeBrowsePresets.last]);

    Future<void> edit() async {
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存当前组合：里番 · 月榜'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除 3D · 日榜'));
      await tester.pumpAndSettle();
    }

    await edit();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(store.writes, 0);
    expect(find.text('3D · 日榜'), findsOneWidget);

    await edit();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    expect(store.value, [defaultHanimeBrowsePresets.last, _monthly]);
    expect(find.text('3D · 日榜'), findsNothing);
    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, '里番 · 月榜'))
          .selected,
      isTrue,
    );
    expect(activated, [defaultHanimeBrowsePresets.last]);
  });

  for (final initial in [
    const DiscoverFilterCriteria(),
    const DiscoverFilterCriteria(sortOrder: FeedSortOrder.oldest),
  ]) {
    test('重置浏览筛选保留显式频道、同步类型与画幅：${initial.sortOrder}', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('<div class="content-padding"></div>', 200,
            headers: {'content-type': 'text/html'});
      });
      addTearDown(client.close);
      final sources = SourcesStore.memory(initial: _OfflinePreferences(client));
      addTearDown(sources.dispose);
      final criteria = ValueNotifier(initial);
      addTearDown(criteria.dispose);
      final coordinator = DiscoverFeedCoordinator(
        sourcesStore: sources,
        filterCriteria: criteria,
        autoLoadInitial: false,
      );
      addTearDown(coordinator.dispose);
      final source = DiscoverSourceOption.builtIn(SourceId.hanime);
      coordinator.applySourcePickerSelection(
          sources: {source}, hanimeOptions: HanimeBrowseOptions.all());
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.showHanimeBrowse, isTrue);
      final before = calls;
      coordinator.setMediaKind(MediaKind.image);
      coordinator.applyDisplayFilters(
          aspect: AspectRatioFilter.landscape, sort: FeedSortOrder.highRes);
      expect(criteria.value.mediaKind, MediaKind.image);
      expect(criteria.value.aspectFilter, AspectRatioFilter.landscape);
      coordinator.resetHanimeBrowseFilters();
      await Future<void>.delayed(Duration.zero);
      expect(criteria.value, initial);
      expect(coordinator.browseState.selectedSources, {source});
      expect(coordinator.showHanimeBrowse, isTrue);
      expect(calls, before);
    });
  }

  testWidgets('Discover applies a preset in one tap only for Hanime1 browsing',
      (tester) async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(
        '<div class="content-padding"></div>',
        200,
        headers: {'content-type': 'text/html'},
      );
    });
    addTearDown(client.close);
    final sources = SourcesStore.memory(initial: _OfflinePreferences(client));
    addTearDown(sources.dispose);
    final store = _MemoryPresets();
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    final criteria = ValueNotifier(
      const DiscoverFilterCriteria(sortOrder: FeedSortOrder.oldest),
    );
    addTearDown(criteria.dispose);
    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(
          sourcesStore: sources,
          hanimeBrowsePresets: store,
          filterCriteria: criteria),
    ));
    await settle();
    expect(find.text('常用筛选'), findsNothing);

    Future<void> tap(Finder finder) async {
      if (finder.hitTestable().evaluate().isEmpty) {
        await Scrollable.ensureVisible(tester.element(finder), alignment: 0.25);
        await settle();
      }
      await tester.tap(finder);
      await settle();
    }

    bool filterActive() => tester
        .widget<ChannelFilterField>(find.byType(ChannelFilterField))
        .filterActive;
    expect(filterActive(), isTrue);
    await tap(find.byType(ChannelSourceSummary));
    await tap(find.descendant(
        of: find.byType(ChannelSourceMenu), matching: find.text('Hanime1')));
    await tap(find.text('显示 Hanime1'));
    expect(find.text('常用筛选'), findsNothing);
    expect(find.text('排序 · 最新'), findsOneWidget);
    await tap(find.text('完成'));
    expect(find.text('常用筛选'), findsOneWidget);

    // 独立榜单按来源顺序展示；隐藏的本地排序不能误亮筛选提示。
    final beforeLocalChanges = requests.length;
    expect(filterActive(), isFalse);
    await tap(find.byKey(const ValueKey('discover-filter')));
    expect(find.text('排序 · 已加载作品'), findsNothing);
    await tap(find.text('横图'));
    await tap(find.text('完成'));
    expect(filterActive(), isTrue);
    expect(criteria.value.aspectFilter, AspectRatioFilter.landscape);
    await tap(find.byKey(const ValueKey('discover-filter')));
    await tap(find.text('重置'));
    await tap(find.text('完成'));
    expect(filterActive(), isFalse);
    expect(criteria.value,
        const DiscoverFilterCriteria(sortOrder: FeedSortOrder.oldest));
    expect(requests.length, beforeLocalChanges);

    await tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.enterText(find.byType(TextField), 'fixture');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle();
    expect(
        requests
            .where((r) => r.path == '/search')
            .last
            .queryParameters['query'],
        'fixture');

    final before = requests.length;
    await tap(find.text('3D · 日榜'));
    expect(requests.length, before + 1);
    expect(requests.last.queryParameters, {
      'page': '1',
      'sort': '本日排行',
      'genre': '3DCG',
    });
    // 榜内过滤保留当前关键词，但它只在本地应用，不外发到站方榜单。
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'fixture');
    expect(find.byTooltip('NSFW：仅看 NSFW（点击隐藏）'), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, '3D · 日榜'))
          .selected,
      isTrue,
    );
    await tap(find.text('3D · 日榜'));
    expect(requests.length, before + 1);

    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    scrollView.controller!.jumpTo(0);
    await settle();
    await tap(find.widgetWithText(ChannelSourceSummary, 'Hanime1'));
    await tap(find.descendant(
        of: find.byType(ChannelSourceMenu), matching: find.text('Hanime1')));
    expect(find.text('排序 · 日榜'), findsOneWidget);
    expect(find.text('类型 · 3D动画'), findsOneWidget);
    await tap(find.text('类型 · 3D动画'));
    final beforeDraft = requests.length;
    await tap(find.text('MMD'));
    expect(requests.length, beforeDraft);
    await tap(find.text('完成'));
    expect(requests.length, beforeDraft + 1);
    expect(requests.last.queryParameters['genre'], '3DCG');
    expect(find.text('分类日榜'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'MMD'));
    expect(requests.length, beforeDraft + 2);
    expect(requests.last.queryParameters, {
      'page': '1',
      'sort': '本日排行',
      'genre': 'MMD',
    });

    scrollView.controller!.jumpTo(0);
    await settle();
    await tap(find.widgetWithText(ChannelSourceSummary, 'Hanime1'));
    await tap(find.descendant(
        of: find.byType(ChannelSourceMenu), matching: find.text('Hanime1')));
    await tap(find.text('类型 · 已选 2 项'));
    await tap(find.descendant(
      of: find.byType(ChannelFilterPanel),
      matching: find.text('全部'),
    ));
    expect(requests.length, beforeDraft + 2);
    await tap(find.text('完成'));
    expect(requests.length, beforeDraft + 3);
    expect(requests.last.queryParameters, {
      'page': '1',
      'sort': '本日排行',
    });
    expect(find.text('分类日榜'), findsNothing);

    scrollView.controller!.jumpTo(0);
    await settle();
    await tap(find.widgetWithText(ChannelSourceSummary, 'Hanime1'));
    await tap(find.descendant(
        of: find.byType(ChannelSourceMenu), matching: find.text('Hanime1')));
    await tap(find.text('显示 Hanime1'));
    await tap(find.text('完成'));
    expect(find.text('常用筛选'), findsNothing);
    expect(store.writes, 0);
  });
}
