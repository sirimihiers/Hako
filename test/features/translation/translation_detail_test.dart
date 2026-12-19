import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/translation/translation_service.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/media/channel_media_detail.dart';
import 'package:hako/shared/media/local_author_follows.dart';
import 'package:hako/shared/media/translation_scope.dart';
import 'package:material_ui/material_ui.dart';

class _Service implements TranslationService {
  final calls = <List<String>>[];
  bool failTags = false;
  Completer<List<String>>? pending;

  @override
  Future<List<String>> translate({
    required Uri endpoint,
    required String target,
    required List<String> texts,
  }) async {
    calls.add(texts);
    if (failTags && texts.contains('sea')) {
      throw const FormatException('private');
    }
    if (pending != null) return pending!.future;
    return [for (final text in texts) '$target-$text'];
  }
}

final _endpoint = Uri.parse('https://translate.example/translate');
Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Widget _sheet(
  TranslationSettings settings, {
  required ChannelMediaDetail detail,
  ValueNotifier<ChannelMediaDetail>? changes,
}) =>
    DetailTranslationHost(
      controller: settings,
      child: MaterialApp(
        theme: HakoTheme.build(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showChannelMediaDetail(context, detail,
                  detailListenable: changes),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('全部来源共用详情，标签译文只影响显示，点击始终传递原标签', (tester) async {
    final service = _Service();
    final settings = TranslationSettings(service: service);
    await settings.configure(endpoint: _endpoint, enabled: true);
    for (final label in [
      for (final source in SourceId.values) source.label,
      'Pixiv',
      'X',
      'Booru',
    ]) {
      final tapped = <String>[];
      final detail = ChannelMediaDetail(
        authorName: 'author',
        isVideo: false,
        pageUrl: 'https://fixture.invalid/work',
        sourceLabel: label,
        tags: const ['sea', 'sky'],
        onTapTag: tapped.add,
        localFollows: LocalAuthorFollows.memory(),
      );
      await tester.pumpWidget(_sheet(settings, detail: detail));
      await _tap(tester, 'open');
      expect(find.text('#sea'), findsOneWidget);
      await _tap(tester, '翻译');
      expect(find.text('翻译标题'), findsNothing);
      expect(find.text('翻译简介'), findsNothing);
      await _tap(tester, '翻译标签');
      expect(detail.tags, ['sea', 'sky']);
      await _tap(tester, '#zh-sky');
      expect(tapped, ['sky'], reason: label);
    }
    expect(service.calls, [
      ['sea', 'sky']
    ]);
  });

  testWidgets('显式选择原始标题或整篇翻译，失败按字段重试且可切换原文', (tester) async {
    final service = _Service()..failTags = true;
    final settings = TranslationSettings(service: service);
    final detail = ChannelMediaDetail(
      authorName: 'author',
      isVideo: false,
      pageUrl: 'https://fixture.invalid/work',
      sourceLabel: 'Hanime1',
      title: '清洗过的标题',
      rawTitle: '[author] original',
      description: 'intro',
      tags: const ['sea'],
      localFollows: LocalAuthorFollows.memory(),
    );
    await tester.pumpWidget(_sheet(settings, detail: detail));
    await _tap(tester, 'open');
    expect(find.text('翻译'), findsNothing);
    await settings.configure(endpoint: _endpoint, enabled: true);
    await tester.pumpAndSettle();
    expect(service.calls, isEmpty);
    await _tap(tester, '翻译');
    await _tap(tester, '翻译标题');
    expect(service.calls, [
      ['[author] original']
    ]);
    expect(find.text('zh-[author] original'), findsOneWidget);
    await _tap(tester, '翻译');
    await _tap(tester, '翻译全部');
    expect(service.calls, [
      ['[author] original'],
      ['intro'],
      ['sea']
    ]);
    expect(find.text('zh-intro'), findsOneWidget);
    expect(find.text('#sea'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    service.failTags = false;
    await _tap(tester, '标签翻译失败，重试');
    expect(service.calls, hasLength(4));
    expect(find.text('#zh-sea'), findsOneWidget);
    await _tap(tester, '查看原文');
    expect(find.text('清洗过的标题'), findsOneWidget);
    expect(find.text('#sea'), findsOneWidget);
    expect(find.text('intro'), findsOneWidget);
    await _tap(tester, '查看译文');
    expect(find.text('#zh-sea'), findsOneWidget);
    await settings.configure(endpoint: _endpoint, enabled: false);
    await tester.pumpAndSettle();
    expect(find.text('清洗过的标题'), findsOneWidget);
    expect(find.text('翻译'), findsNothing);
    expect(find.text('#sea'), findsOneWidget);
  });

  testWidgets('切换语言、服务和作品后丢弃迟到响应', (tester) async {
    final service = _Service();
    final settings = TranslationSettings(service: service);
    await settings.configure(endpoint: _endpoint, enabled: true);
    ChannelMediaDetail make(String id) => ChannelMediaDetail(
          authorName: '',
          isVideo: false,
          pageUrl: 'https://fixture.invalid/$id',
          sourceLabel: 'Fixture',
          title: 'item-$id',
        );
    final changes = ValueNotifier(make('a'));
    await tester
        .pumpWidget(_sheet(settings, detail: changes.value, changes: changes));
    await _tap(tester, 'open');
    for (final operation in ['language', 'service', 'item']) {
      final pending = service.pending = Completer<List<String>>();
      await _tap(tester, '翻译');
      await _tap(tester, '翻译标题');
      switch (operation) {
        case 'language':
          await _tap(tester, '中文');
          await tester
              .tap(find.widgetWithText(CheckedPopupMenuItem<String>, '日语'));
          await tester.pumpAndSettle();
          expect(find.text('日语'), findsOneWidget);
        case 'service':
          await settings.configure(
              endpoint: Uri.parse('https://second.example/translate'),
              enabled: true);
        case 'item':
          changes.value = make('b');
      }
      await tester.pumpAndSettle();
      pending.complete(['late']);
      await tester.pumpAndSettle();
      expect(find.text('late'), findsNothing);
      expect(find.textContaining('失败'), findsNothing);
    }
    expect(find.text('item-b'), findsOneWidget);
    expect(service.calls, hasLength(3));
  });
}
