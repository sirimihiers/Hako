import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/app.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/features/settings/settings_page.dart';

import '../support/fake_inappwebview_platform.dart';

/// iOS 26 及以上，原生液态玻璃标签栏浮在页面下面，页面要自己让出这块高度。
/// 这里用 [MediaQuery] 的底部安全区模拟 `Scaffold(extendBody: true)` 给页面的底栏高度。
const _barHeight = 97.0;

Widget _withBottomInset(double inset, Widget child) {
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(padding: EdgeInsets.only(bottom: inset)),
        child: child,
      ),
    ),
  );
}

double _maxScrollExtent(WidgetTester tester, Finder scrollable) {
  return tester
      .state<ScrollableState>(scrollable.first)
      .position
      .maxScrollExtent;
}

FeedItem _feedItem(int index) {
  return FeedItem(
    id: 'test:$index',
    source: SourceId.bluesky,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'https://cdn.example.test/$index.jpg',
    pageUrl: 'https://example.test/$index',
    authorName: 'artist-$index',
    tags: const ['anime'],
    publishedAt: DateTime.utc(2026, 12, 9),
  );
}

class _FakeSource extends FeedSource {
  _FakeSource(this.items);

  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.bluesky;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  testWidgets('已保存页：网格底部多出底栏的高度，滚到底时最后一行不被盖住', (tester) async {
    final repository = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('bottom_inset_test_');
      final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
      final repo = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: filesDir,
      );
      for (var i = 0; i < 24; i++) {
        await repo.save(
          item: _feedItem(i),
          bytes: Uint8List.fromList(utf8.encode('content-$i')),
        );
      }
      return repo;
    }))!;

    Future<double> extentWithInset(double inset) async {
      await tester.pumpWidget(
        _withBottomInset(inset, SavedPage(repository: repository)),
      );
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      return _maxScrollExtent(tester, find.byType(Scrollable));
    }

    final without = await extentWithInset(0);
    final withInset = await extentWithInset(_barHeight);

    expect(without, greaterThan(0), reason: '条目要多到能滚动，比较才有意义');
    expect(withInset - without, closeTo(_barHeight, 0.01));
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('发现页：列表尾部多出底栏的高度，滚到底时尾部不被盖住', (tester) async {
    Future<double> extentWithInset(double inset) async {
      final controller = FeedController(
        sources: [
          _FakeSource([for (var i = 0; i < 40; i++) _feedItem(i)])
        ],
      );
      await tester.pumpWidget(
        _withBottomInset(inset, DiscoverPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      return _maxScrollExtent(
        tester,
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
    }

    final without = await extentWithInset(0);
    final withInset = await extentWithInset(_barHeight);

    expect(without, greaterThan(0), reason: '条目要多到能滚动，比较才有意义');
    expect(withInset - without, closeTo(_barHeight, 0.01));
  });

  testWidgets('网页页：浏览区底部和「扫描媒体」按钮都让到底栏上面', (tester) async {
    Future<double> fabBottomWithInset(double inset) async {
      await tester.pumpWidget(_withBottomInset(inset, const BrowserPage()));
      await tester.pump();
      return tester.getBottomLeft(find.widgetWithText(TextButton, '扫描媒体')).dy;
    }

    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;

    final fabWithout = await fabBottomWithInset(0);
    expect(fabWithout, greaterThan(screenHeight - _barHeight),
        reason: '没有底栏时按钮贴近屏幕底部，下面的对比才有意义');

    final fabWith = await fabBottomWithInset(_barHeight);
    expect(fabWith, lessThanOrEqualTo(screenHeight - _barHeight));

    final bodyPadding = tester.widget<Padding>(
      find
          .ancestor(
            of: find.byType(InAppWebView),
            matching: find.byType(Padding),
          )
          .first,
    );
    expect(bodyPadding.padding, const EdgeInsets.only(bottom: _barHeight));
  });

  testWidgets('用 Flutter 底部导航时（非 iOS 26），页面拿到的底部留白是 0，布局和以前一样', (tester) async {
    // 模拟有底部横条的 iPhone：Scaffold 自带的底部导航会处理它，页面不该再多留白。
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const HakoApp());
    await tester.pump();

    expect(find.byType(NavigationBar), findsOneWidget);
    for (final page in [DiscoverPage, SearchPage, SavedPage, SettingsPage]) {
      // 切到别的标签后页面被 IndexedStack 藏起来，要把藏着的也找出来。
      final element = tester.element(find.byType(page, skipOffstage: false));
      expect(MediaQuery.paddingOf(element).bottom, 0, reason: '$page');
    }
  });
}
