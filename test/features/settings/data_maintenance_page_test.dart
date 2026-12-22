import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:hako/features/settings/data_maintenance_page.dart';
import 'package:hako/features/settings/widgets/settings_components.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
      'clear actions are independent, cancel does nothing, history only clears here',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = BrowseHistoryStore(isIncognito: () => false);
    addTearDown(history.dispose);
    await history.record(FeedItem(
      id: 'test:item',
      kind: MediaKind.image,
      source: SourceId.bluesky,
      mediaUrl: 'https://example.test/p.jpg',
      pageUrl: 'https://example.test/p',
      authorName: '测试',
      publishedAt: DateTime.utc(2026),
      rating: ContentRating.general,
      tags: const [],
    ));
    final calls = <String>[];
    const browser = ['清除内置网页缓存', '清除网页存储', '清除 Cookie'];
    await tester.pumpWidget(MaterialApp(
        home: DataMaintenancePage(
      inspect: () async => const CacheUsageDetails(
        encodedImageBytes: 4096,
        decodedImageBytes: 1024,
        metadataDiskBytes: 2097152,
      ),
      browseHistoryStore: history,
      inspectArchive: () async => 1 << 30,
      clearImageCache: () async => calls.add('image'),
      clearMetadataCache: () async => calls.add('metadata'),
      browserActions: [
        for (final name in browser)
          DataMaintenanceAction(
              title: name,
              destructive: name != browser.first,
              description: '',
              icon: Icons.language,
              confirmation: '确定：$name？',
              run: () async {
                calls.add(name);
                return null;
              }),
      ],
    )));
    await tester.pumpAndSettle();
    expect(find.text('1.0 GB'), findsOneWidget);
    expect(find.text('5.0 KB'), findsOneWidget);
    expect(find.text('2.0 MB'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(
        find.descendant(
            of: find.byType(SettingsReadout),
            matching: find.byType(SettingsAction)),
        findsNothing);
    Future<void> confirm(String name, bool accept) async {
      final action = find.byTooltip(name);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      final destructive = ['清除浏览历史', '清除网页存储', '清除 Cookie'].contains(name);
      final button = tester.widget<SettingsAction>(
        find.ancestor(of: action, matching: find.byType(SettingsAction)),
      );
      expect(button.danger, destructive, reason: name);
      await tester.tap(action);
      await tester.pumpAndSettle();
      final confirmButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '确认清除'),
      );
      final bg = confirmButton.style!.backgroundColor!.resolve({})!;
      final fg = confirmButton.style!.foregroundColor!.resolve({})!;
      expect(
        bg,
        destructive ? HakoColors.dangerFill : channelAccent,
        reason: name,
      );
      expect(
        fg,
        destructive ? Colors.white : HakoColors.onAccent,
        reason: name,
      );
      final l1 = fg.computeLuminance();
      final l2 = bg.computeLuminance();
      final ratio = ((l1 > l2 ? l1 : l2) + 0.05) / ((l1 > l2 ? l2 : l1) + 0.05);
      expect(ratio, greaterThanOrEqualTo(4.5), reason: name);
      await tester.tap(find.text(accept ? '确认清除' : '取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    for (final name in ['清除图片缓存', '清除 Hanime1 列表缓存', '清除浏览历史', ...browser]) {
      await confirm(name, false);
      expect(calls, isEmpty);
      expect(history.length, 1);
    }
    expect(find.textContaining('占用无法单独统计'), findsOneWidget);
    for (final (index, name) in browser.indexed) {
      await confirm(name, true);
      expect(calls, browser.take(index + 1).toList());
      expect(history.length, 1);
    }
    await confirm('清除浏览历史', true);
    expect(history.length, 0);
    expect(calls, browser);
    expect(find.text('0 条'), findsOneWidget);
  });

  testWidgets('cleanup buttons remain available while statistics load',
      (tester) async {
    final usage = Completer<CacheUsageDetails>();
    final activeClear = Completer<void>();
    var imageClears = 0;
    var metadataClears = 0;
    var readCount = 0;
    await tester.pumpWidget(MaterialApp(
      home: DataMaintenancePage(
        inspect: () => ++readCount == 1
            ? usage.future
            : Future.value(const CacheUsageDetails(
                encodedImageBytes: 0,
                decodedImageBytes: 0,
                metadataDiskBytes: 0,
              )),
        clearImageCache: () {
          imageClears++;
          return activeClear.future;
        },
        clearMetadataCache: () async => metadataClears++,
        browserActions: const [],
      ),
    ));

    final clearImage = find.byTooltip('清除图片缓存');
    final clearMetadata = find.byTooltip('清除 Hanime1 列表缓存');
    await tester.ensureVisible(clearImage);
    expect(find.text('正在统计…'), findsWidgets);
    await tester.tap(clearImage);
    await tester.pumpAndSettle();
    expect(imageClears, 0);
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(imageClears, 1);
    expect(find.text('清除中'), findsOneWidget);
    await tester.ensureVisible(clearMetadata);
    await tester.tap(clearMetadata);
    expect(metadataClears, 0);

    activeClear.complete();
    await tester.pumpAndSettle();
    usage.complete(const CacheUsageDetails(
      encodedImageBytes: 4096,
      decodedImageBytes: 0,
      metadataDiskBytes: 0,
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('下载数据 0 B'), findsOneWidget);
    expect(find.textContaining('4.0 KB'), findsNothing);
    await tester.ensureVisible(clearMetadata);
    await tester.tap(clearMetadata);
    await tester.pumpAndSettle();
    expect(metadataClears, 0);
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(metadataClears, 1);

    await tester.scrollUntilVisible(find.text('无法清理内置网页数据'), 140);
    expect(find.byTooltip('清除 Cookie'), findsNothing);
  });

  testWidgets('cache cleanup updates sizes without clearing browser login',
      (tester) async {
    var size = 4096;
    var cookieClears = 0;
    await tester.pumpWidget(MaterialApp(
        home: DataMaintenancePage(
      inspect: () async => CacheUsageDetails(
        encodedImageBytes: size,
        decodedImageBytes: 0,
        metadataDiskBytes: null,
      ),
      clearImageCache: () async {
        size = 0;
      },
      clearMetadataCache: () async {},
      browserActions: [
        DataMaintenanceAction(
          title: '清除 Cookie',
          description: '可能需要重新登录',
          icon: Icons.cookie_outlined,
          confirmation: '此操作会退出内置浏览器中的网站账号。',
          run: () async {
            cookieClears++;
            return null;
          },
        )
      ],
    )));
    await tester.pumpAndSettle();
    expect(find.text('4.0 KB'), findsOneWidget);
    expect(find.textContaining('下载数据 4.0 KB'), findsOneWidget);
    expect(find.text('暂时无法统计'), findsOneWidget);
    await tester.ensureVisible(find.text('图片内存缓存'));
    await tester.tap(find.byTooltip('清除图片缓存'));
    await tester.pumpAndSettle();
    expect(size, 4096);
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(size, 0);
    expect(cookieClears, 0);
    expect(find.textContaining('下载数据 0 B'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('清除 Cookie'), 180);
    await tester.tap(find.byTooltip('清除 Cookie'));
    await tester.pumpAndSettle();
    expect(find.text('此操作会退出内置浏览器中的网站账号。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(cookieClears, 0);
    await tester.tap(find.byTooltip('清除 Cookie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(cookieClears, 1);
  });
}
