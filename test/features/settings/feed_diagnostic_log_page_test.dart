import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/settings/feed_diagnostic_log_page.dart';
import 'package:hako/features/settings/feed_diagnostic_export.dart';
import 'package:hako/design_system/tokens/hako_colors.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('log settings fit narrow dark layouts with large text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final log = FeedDiagnosticLog();
    log.add(FeedDiagnosticEntry(
      time: DateTime(2026, 12, 13, 10, 50, 1),
      sourceLabel: 'Danbooru 订阅源名称变长时需要换行',
      operation: '搜索 · 首次加载',
      statusLabel: '站点拒绝请求',
      elapsedMs: 320,
      httpStatus: 403,
      isFailure: true,
    ));

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.75)),
        child: child!,
      ),
      home: FeedDiagnosticLogPage(log: log),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.textContaining('HTTP 403'));
    expect(tester.takeException(), isNull);
    final failureIcon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
    expect(failureIcon.color, channelDanger);
  });

  testWidgets('subscribed feed log updates, filters and clears locally',
      (tester) async {
    final log = FeedDiagnosticLog();
    await tester.pumpWidget(MaterialApp(home: FeedDiagnosticLogPage(log: log)));

    expect(find.textContaining('暂无日志。'), findsOneWidget);
    expect(find.byTooltip('清除日志'), findsNothing);
    log.add(FeedDiagnosticEntry(
      time: DateTime(2026, 12, 13, 10, 49, 59),
      sourceLabel: 'Pixiv',
      operation: '发现 · 刷新',
      statusLabel: '结果为空',
      elapsedMs: 150,
      itemCount: 0,
    ));
    log.add(FeedDiagnosticEntry(
      time: DateTime(2026, 12, 13, 10, 50, 1),
      sourceLabel: 'Danbooru',
      operation: '搜索 · 首次加载',
      statusLabel: '站点拒绝请求',
      elapsedMs: 320,
      httpStatus: 403,
      isFailure: true,
    ));
    await tester.pump();
    final empty = find.text('Pixiv · 结果为空');
    final denied = find.text('Danbooru · 站点拒绝请求');
    expect(tester.getTopLeft(denied).dy, lessThan(tester.getTopLeft(empty).dy));
    expect(find.textContaining('150 毫秒 · 返回 0 条'), findsOneWidget);
    expect(find.textContaining('320 毫秒 · HTTP 403'), findsOneWidget);
    expect(
      find.ancestor(of: denied, matching: find.byType(InkWell)),
      findsNothing,
    );

    await tester.tap(find.text('INFO'));
    await tester.pumpAndSettle();
    expect(empty, findsNothing);
    expect(denied, findsOneWidget);

    await tester.tap(find.text('ERROR'));
    await tester.pumpAndSettle();
    expect(find.text('所选级别暂无记录。'), findsOneWidget);
    await tester.tap(find.text('INFO'));
    await tester.pumpAndSettle();
    expect(empty, findsOneWidget);
    expect(denied, findsNothing);
    await tester.tap(find.text('ERROR'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('清除日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(denied, findsOneWidget);

    await tester.tap(find.byTooltip('清除日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(log.entries, isEmpty);
    expect(find.textContaining('暂无日志。'), findsOneWidget);
    expect(find.byTooltip('清除日志'), findsNothing);
  });

  testWidgets('exports exactly the visible or explicitly selected records',
      (tester) async {
    final log = FeedDiagnosticLog();
    final exports = <String>[];
    final time = DateTime.utc(2026);
    log.add(FeedDiagnosticEntry(
      time: time,
      sourceLabel: 'Danbooru',
      operation: '发现 · 第一页',
      statusLabel: '已取得结果',
      itemCount: 2,
      elapsedMs: 10,
    ));
    log.add(FeedDiagnosticEntry(
      time: time,
      sourceLabel: 'Bluesky',
      operation: '搜索 · 重试',
      statusLabel: '连接超时',
      elapsedMs: 11,
      isFailure: true,
    ));
    log.add(FeedDiagnosticEntry(
      time: time,
      sourceLabel: 'Sakugabooru',
      operation: '发现 · 下一页',
      statusLabel: '请求过于频繁',
      elapsedMs: 12,
      httpStatus: 429,
      isFailure: true,
    ));
    await tester.pumpWidget(MaterialApp(
      home: FeedDiagnosticLogPage(
        log: log,
        saveLog: (text) async {
          exports.add(text);
          return false; // Native dialog was cancelled.
        },
      ),
    ));
    expect(exports, isEmpty);
    await tester.tap(find.text('INFO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出筛选结果'));
    await tester.pumpAndSettle();
    expect(exports.single, contains('WARNING | Sakugabooru'));
    expect(exports.single, contains('ERROR | Bluesky'));
    expect(exports.single, isNot(contains('Danbooru')));
    expect(find.textContaining('已保存'), findsNothing);

    await tester.tap(find.text('选择记录'));
    await tester.pumpAndSettle();
    expect(find.text('导出所选'), findsNothing);
    final warning = find.byTooltip('选择 Sakugabooru · 请求过于频繁');
    await tester.ensureVisible(warning);
    await tester.tap(warning);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('导出所选'));
    await tester.tap(find.text('导出所选'));
    await tester.pumpAndSettle();
    expect(exports.last, contains('Sakugabooru'));
    expect(exports.last, isNot(contains('Bluesky')));

    await tester.ensureVisible(find.text('全选筛选结果'));
    await tester.tap(find.text('全选筛选结果'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 条'), findsOneWidget);
    await tester.tap(find.text('WARNING'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 条'), findsOneWidget);
    await tester.tap(find.text('导出所选'));
    await tester.pumpAndSettle();
    expect(exports.last, contains('Bluesky'));
    expect(exports.last, isNot(contains('Sakugabooru')));

    await tester.tap(find.text('ERROR'));
    await tester.pumpAndSettle();
    expect(find.text('没有勾选日志级别。'), findsOneWidget);
    expect(find.text('导出所选'), findsNothing);
    expect(exports, hasLength(3));
  });

  test('plugin diagnostic label is exported with fixed whitelist name', () {
    final result = formatFeedDiagnosticExport([
      FeedDiagnosticEntry(
        time: DateTime.utc(2026),
        sourceLabel: '本地来源插件',
        operation: '发现 · 第一页',
        statusLabel: '已取得结果',
        elapsedMs: 12,
      ),
    ]);
    expect(result, contains('本地来源插件 | 发现 · 第一页 | 已取得结果'));
    expect(result, isNot(contains('未知来源')));
  });

  test('export uses local time with an explicit UTC offset', () {
    final time = DateTime(2026, 12, 13, 20, 31, 7);
    final offset = time.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    String two(int value) => value.toString().padLeft(2, '0');
    final expectedOffset =
        '${offset.isNegative ? '-' : '+'}${two(minutes ~/ 60)}:${two(minutes % 60)}';

    expect(
      formatFeedDiagnosticTimestamp(time),
      '2026-12-13 20:31:07$expectedOffset',
    );

    final result = formatFeedDiagnosticExport([
      FeedDiagnosticEntry(
        time: time,
        sourceLabel: 'Pixiv 原图',
        operation: '发现 · 解析原图',
        statusLabel: '站点拒绝访问',
        elapsedMs: 42,
        httpStatus: 403,
      ),
    ]);
    expect(result, contains('2026-12-13 20:31:07$expectedOffset'));
    expect(result, isNot(contains('T20:31:07')));
    expect(result, isNot(contains('Z |')));
    // 新增的固定标签也在白名单里，导出不会被降级成「未知来源 / 读取列表」。
    expect(result, contains('Pixiv 原图 | 发现 · 解析原图 | 站点拒绝访问'));
    expect(result, isNot(contains('未知来源')));
  });

  test('export only includes stable labels even for injected values', () {
    final result = formatFeedDiagnosticExport([
      FeedDiagnosticEntry(
        time: DateTime.utc(2026),
        sourceLabel: 'https://example.invalid/private-token',
        operation: '搜索 · private-query',
        statusLabel: 'Cookie=credential',
        elapsedMs: 19,
        httpStatus: 799,
        itemCount: 1,
      ),
    ]);
    expect(result, contains('未知来源 | 读取列表 | 未知结果'));
    expect(result, contains('19 ms | 返回 1 条'));
    expect(result, isNot(contains('private')));
    expect(result, isNot(contains('credential')));
    expect(result, isNot(contains('HTTP 799')));

    final hanimeVerifyExport = formatFeedDiagnosticExport([
      FeedDiagnosticEntry(
        time: DateTime.utc(2026),
        sourceLabel: 'Hanime1',
        operation: '发现 · 第一页',
        statusLabel: '站点要求手动验证',
        elapsedMs: 88,
        httpStatus: 403,
        isFailure: true,
      ),
      FeedDiagnosticEntry(
        time: DateTime.utc(2026),
        sourceLabel: 'Hanime1 · 在线书签',
        operation: '搜索 · 重试',
        statusLabel: '站点要求手动验证',
        elapsedMs: 99,
        httpStatus: 503,
        isFailure: true,
      ),
    ]);
    expect(
      hanimeVerifyExport,
      contains('ERROR | Hanime1 | 发现 · 第一页 | 站点要求手动验证 | 88 ms | HTTP 403'),
    );
    expect(
      hanimeVerifyExport,
      contains(
          'ERROR | Hanime1 · 在线书签 | 搜索 · 重试 | 站点要求手动验证 | 99 ms | HTTP 503'),
    );
    expect(hanimeVerifyExport, isNot(contains('未知结果')));
    expect(hanimeVerifyExport, isNot(contains('未知来源')));
  });

  testWidgets('passes UTF-8 as a bounded typed byte payload to native save',
      (tester) async {
    const channel = MethodChannel('hako/backup_document');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'exportDiagnosticLog');
      final bytes = call.arguments['bytes'];
      expect(bytes, isA<Uint8List>());
      expect(utf8.decode(bytes as Uint8List), '日志内容');
      expect(call.arguments['path'], isNull);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await saveFeedDiagnosticLog('日志内容'), isTrue);
  });
}
