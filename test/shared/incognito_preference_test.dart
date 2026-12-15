import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:hako/features/search/local/recent_search_store.dart';
import 'package:hako/features/search/search_models.dart';
import 'package:hako/shared/incognito_preference.dart';

FeedItem _item(String id) => FeedItem(
      id: id,
      source: SourceId.bluesky,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://example.test/$id.jpg',
      pageUrl: 'https://example.test/$id',
      authorName: '画师',
      tags: const ['anime'],
      publishedAt: DateTime.utc(2026, 12, 13),
    );

void main() {
  group('IncognitoPreference', () {
    test('默认关闭，开启与关闭都会原子持久化并可在重启后恢复', () async {
      final dir = await Directory.systemTemp.createTemp('incognito_pref_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, IncognitoPreference.fileName));

      final preference = IncognitoPreference(resolveFile: () async => file);
      await preference.load();
      expect(preference.enabled, isFalse);
      expect(await file.exists(), isFalse);

      await preference.setEnabled(true);
      expect(preference.enabled, isTrue);
      expect((await file.readAsString()).trim(), 'on');

      final reloaded = IncognitoPreference(resolveFile: () async => file);
      await reloaded.load();
      expect(reloaded.enabled, isTrue);

      await reloaded.setEnabled(false);
      expect(reloaded.enabled, isFalse);
      expect((await file.readAsString()).trim(), 'off');

      preference.dispose();
      reloaded.dispose();
    });

    test('文件损坏时按关闭启动，不影响会话', () async {
      final dir = await Directory.systemTemp.createTemp('incognito_bad_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, IncognitoPreference.fileName))
        ..writeAsStringSync('\u0000broken');
      final preference = IncognitoPreference(resolveFile: () async => file);
      await preference.load();
      expect(preference.enabled, isFalse);
      preference.dispose();
    });
  });

  test('无痕开启时不写浏览历史，也不落盘；关闭后恢复记录', () async {
    final dir = await Directory.systemTemp.createTemp('incognito_history_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, BrowseHistoryStore.fileName));
    var incognito = true;
    final store = BrowseHistoryStore(
      resolveFile: () async => file,
      isIncognito: () => incognito,
    );

    await store.record(_item('private-1'), rules: const ContentRules());
    expect(store.length, 0);
    expect(await file.exists(), isFalse);

    incognito = false;
    await store.record(_item('private-1'), rules: const ContentRules());
    expect(store.length, 1);
    expect(await file.exists(), isTrue);
    final json = await file.readAsString();
    expect(json, contains('private-1'));

    // 再次开启无痕，已有记录保留但不再追加。
    incognito = true;
    await store.record(_item('private-2'), rules: const ContentRules());
    expect(store.length, 1);
    expect(await file.readAsString(), isNot(contains('private-2')));

    store.dispose();
  });

  test('无痕开启时不写视频观看进度；关闭后恢复正常写入', () async {
    final dir = await Directory.systemTemp.createTemp('incognito_progress_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'video_playback_progress.json'));
    var incognito = true;
    final store = VideoProgressStore(
      resolveFile: () async => file,
      isIncognito: () => incognito,
    );
    final key = VideoProgressKey.forWork(_item('video-1'));

    await store.update(
      key,
      const Duration(seconds: 42),
      generation: store.generation,
    );
    expect(store.positionFor(key), isNull);
    expect(await file.exists(), isFalse);

    incognito = false;
    await store.update(
      key,
      const Duration(seconds: 42),
      generation: store.generation,
    );
    expect(store.positionFor(key), const Duration(seconds: 42));
    expect(await file.exists(), isTrue);
    expect(
        jsonDecode(await file.readAsString()), containsPair('enabled', true));
    expect(await file.readAsString(), contains(key.digest));

    store.dispose();
  });

  testWidgets(
    '无痕开启时搜索不追加近期标签，关闭后恢复',
    (tester) async {
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('incognito_search_'),
      );
      final temp = directory!;
      addTearDown(() => temp.delete(recursive: true));
      final repository = await tester.runAsync(() async {
        final files = Directory(p.join(temp.path, 'files'))..createSync();
        return SavedRepository(
          database: SavedDatabase(NativeDatabase.memory()),
          filesDirectory: files,
        );
      });
      final repo = repository!;
      final preference = IncognitoPreference();
      await preference.setEnabled(true);
      var accesses = 0;
      final history = RecentSearchStore(resolveFile: () async {
        accesses++;
        return null;
      });
      await history.remember(SearchMode.online, 'old-tag', allowed: () => true);
      final before = accesses;

      await tester.pumpWidget(
        MaterialApp(
          home: SearchPage(
            repository: repo,
            incognitoPreference: preference,
            recentSearchStore: history,
          ),
        ),
      );
      await _settle(tester);

      Future<void> search(String query) async {
        await tester.enterText(find.byType(TextField), query);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _settle(tester);
      }

      Future<void> clearField() async {
        await tester.tap(find.byTooltip('清空搜索'));
        await tester.pumpAndSettle();
      }

      expect(find.text('最近搜索'), findsNothing);
      expect(find.text('old-tag'), findsNothing);
      await search('incognito-tag');
      await clearField();
      expect(find.text('incognito-tag'), findsNothing);
      expect(accesses, before);
      expect(history.queries(SearchMode.online), ['old-tag']);
      await preference.setEnabled(false);
      await tester.pumpAndSettle();
      expect(find.text('old-tag'), findsOneWidget);
      await search('visible-tag');
      expect(find.text('最近搜索'), findsNothing);
      await clearField();
      expect(find.text('visible-tag'), findsOneWidget);
      expect(find.text('incognito-tag'), findsNothing);
      expect(history.queries(SearchMode.online), ['visible-tag', 'old-tag']);
      await tester.tap(find.byTooltip('选择标签与来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标签').last);
      await tester.pumpAndSettle();
      expect(find.text('#visible-tag'), findsOneWidget);
      await preference.setEnabled(true);
      await tester.pumpAndSettle();
      expect(find.text('visible-tag'), findsNothing);
      expect(find.text('最近搜索'), findsNothing);
      expect(find.text('#visible-tag'), findsNothing);
      await tester.tap(find.text('标签').last);
      await tester.pumpAndSettle();
      expect(find.text('最近'), findsNothing);
      expect(find.text('#old-tag'), findsNothing);
      expect(find.text('#visible-tag'), findsNothing);
      Navigator.of(tester.element(find.text('应用筛选'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏库'));
      await _settle(tester);
      final privateStart = accesses;
      await search('secret #"blue sky"');
      await preference.setEnabled(false);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
      expect(find.text('最近搜索'), findsNothing);
      expect(history.queries(SearchMode.local), isEmpty);
      expect(accesses, privateStart);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => repo.database.close());
      preference.dispose();
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}
