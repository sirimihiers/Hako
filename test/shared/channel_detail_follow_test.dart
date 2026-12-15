import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/media/channel_detail_sheet.dart';
import 'package:hako/shared/media/local_author_follows.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('local follow keeps exact names distinct by source', () async {
    final folder = Directory.systemTemp.createTempSync('hako-author-test-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/prefs/follows.json');
    LocalAuthorFollows open() =>
        LocalAuthorFollows(resolveFile: () async => file);
    final first = localAuthorFor(
      pageUrl: 'https://www.example.test/artworks/123?secret=ignored',
      authorName: ' Alice ',
      sourceLabel: 'Site',
    )!;
    expect(first, (host: 'example.test', name: 'Alice'));
    expect(
        localAuthorFor(
          pageUrl: 'https://example.test/2',
          authorName: '未知作者',
          sourceLabel: 'Site',
        ),
        isNull);
    expect(
        localAuthorFor(
          pageUrl: 'https://private@example.test/2',
          authorName: 'Alice',
          sourceLabel: 'Site',
        ),
        isNull);
    final store = open();
    final second = (host: 'different.test', name: 'Alice');
    await Future.wait(
        [store.setFollowing(first, true), store.setFollowing(second, true)]);
    expect(await open().contains(first), isTrue);
    expect(await open().contains(second), isTrue);
    await store.setFollowing(first, false);
    expect(await open().contains(first), isFalse);
    expect(await open().contains(second), isTrue);
    expect(await file.readAsString(), isNot(contains('secret')));
  });

  testWidgets('image/video sheets share local follow, copy and compact layout',
      (tester) async {
    final store = LocalAuthorFollows.memory();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final messenger = tester.binding.defaultBinaryMessenger;
    var copied = '';
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    var showVideo = false;
    const name = 'Very Long Name With Many Words For Compact Layout';
    const source = 'Fixture Site';
    const title = 'Copyable title';
    const url = 'https://example.test/work/1';
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: Scaffold(
          body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showChannelDetailSheet(
            context,
            isVideo: showVideo,
            authorName: name,
            sourceLabel: source,
            pageUrl: url,
            title: title,
            localFollows: store,
          ),
          child: const Text('Show'),
        ),
      )),
    ));

    Future<void> open() async {
      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('作者：$name'), findsNothing);
    expect(find.text('来源：$source'), findsNothing);
    expect(find.text(url), findsOneWidget);
    expect(tester.getRect(find.text(name)).right,
        lessThan(tester.getRect(find.text('关注')).left));
    final target =
        tester.getRect(find.byKey(const ValueKey('detail-follow-target')));
    final pill =
        tester.getRect(find.byKey(const ValueKey('detail-follow-pill')));
    final byline = tester.getRect(find.byKey(const ValueKey('detail-byline')));
    expect(target.height, 44);
    expect(pill.height, 32);
    expect(pill.center.dy, closeTo(byline.center.dy, .01));
    expect(byline.right - pill.right, closeTo(12.75, .01));
    expect(tester.takeException(), isNull);

    Future<void> assertCopy(String text, {bool startAtLeft = false}) async {
      copied = '';
      final finder = find.text(text);
      if (startAtLeft) {
        await tester
            .longPressAt(tester.getTopLeft(finder) + const Offset(5, 10));
      } else {
        await tester.longPress(finder);
      }
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, isNotEmpty);
      expect(text, contains(copied));
    }

    await assertCopy(title);
    await assertCopy(name, startAtLeft: true);
    await assertCopy(source, startAtLeft: true);

    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(await store.contains((host: 'example.test', name: name)), isTrue);
    expect(find.text('已关注'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    showVideo = true;
    await open();
    expect(find.text('Vid.'), findsOneWidget);
    expect(find.text('已关注'), findsOneWidget);
    await tester.tap(find.text('已关注'));
    await tester.pumpAndSettle();
    expect(await store.contains((host: 'example.test', name: name)), isFalse);
    expect(find.text('关注'), findsOneWidget);
  });
}
