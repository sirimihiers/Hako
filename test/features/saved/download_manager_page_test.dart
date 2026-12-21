import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/download_manager_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

FeedItem _item(int index, {MediaKind kind = MediaKind.image}) {
  return FeedItem(
    id: 'danbooru:$index',
    source: SourceId.danbooru,
    kind: kind,
    rating: ContentRating.general,
    mediaUrl: 'https://cdn.example.test/$index.jpg',
    pageUrl: 'https://danbooru.example.test/posts/$index',
    authorName: '画师 $index',
    tags: const ['landscape'],
    publishedAt: DateTime.utc(2026, 12, 1),
    title: '作品 $index',
  );
}

DownloadTask _interruptedTask({SourceId source = SourceId.danbooru}) {
  final now = DateTime(2026, 12, 13, 10);
  return DownloadTask(
    id: 'd-restart',
    itemId: 'danbooru:1',
    mediaUrl: 'https://cdn.example.test/1.jpg',
    pageUrl: 'https://danbooru.example.test/posts/1',
    kind: MediaKind.image,
    title: '中断的作品',
    authorName: '画师 1',
    source: source,
    rating: ContentRating.general,
    tags: const ['landscape'],
    status: DownloadTaskStatus.downloading,
    createdAt: now,
    updatedAt: now,
  );
}

class _FakeExecutor implements DownloadTaskExecutor {
  final List<String> started = [];
  final List<DownloadTaskControl> controls = [];
  Future<DownloadExecutionResult> Function(
    DownloadTask task,
    DownloadTaskControl control,
  )? onDownload;

  @override
  Future<bool> isAlreadySaved(DownloadTask task) async => false;

  @override
  Future<DownloadExecutionResult> download(
    DownloadTask task,
    DownloadTaskControl control,
  ) {
    started.add(task.id);
    controls.add(control);
    return onDownload?.call(task, control) ??
        Future.value(const DownloadExecutionResult(savedItemId: '42'));
  }
}

void main() {
  late Directory directory;
  late File file;
  late _FakeExecutor executor;
  final managers = <DownloadManager>[];

  setUp(() {
    directory = Directory.systemTemp.createTempSync('hako_download_page_');
    file = File(p.join(directory.path, DownloadManager.fileName));
    executor = _FakeExecutor();
  });

  tearDown(() {
    for (final manager in managers) {
      manager.dispose();
    }
    managers.clear();
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  DownloadManager createManager({bool persistent = false}) {
    final manager = DownloadManager(
      resolveFile: persistent ? () async => file : () async => null,
      executor: executor,
      clock: () => DateTime(2026, 12, 13, 10),
    );
    managers.add(manager);
    return manager;
  }

  Widget app(DownloadManager manager) =>
      MaterialApp(home: DownloadManagerPage(manager: manager));

  testWidgets('重启后按下载任务作品页展示自定义站名', (tester) async {
    final manager = createManager(persistent: true);
    await tester.runAsync(() async {
      await file.writeAsString(jsonEncode({
        'version': 1,
        'maxConcurrent': 2,
        'tasks': [_interruptedTask(source: SourceId.custom).toJson()],
      }));
      await manager.load();
    });
    await tester.pumpWidget(MaterialApp(
        home: DownloadManagerPage(
            manager: manager,
            customSourceNames: const {'danbooru.example.test': '我的画集'})));
    await tester.pump();
    expect(find.text('我的画集 · 画师 1'), findsOneWidget);
  });

  testWidgets('空队列显示空态，并发芯片可切换', (tester) async {
    final manager = createManager();
    await tester.pumpWidget(app(manager));
    await tester.pumpAndSettle();

    expect(find.textContaining('还没有下载任务'), findsOneWidget);
    expect(manager.maxConcurrent, DownloadManager.defaultMaxConcurrent);

    await tester.tap(find.widgetWithText(ChoiceChip, '3'));
    await tester.pump();
    expect(manager.maxConcurrent, 3);

    await tester.tap(find.widgetWithText(ChoiceChip, '1'));
    await tester.pump();
    expect(manager.maxConcurrent, 1);
  });

  testWidgets('异常中断横幅可一键恢复全部任务', (tester) async {
    final manager = createManager(persistent: true);
    // 真实文件 IO 不能在 FakeAsync 里等待，放到 runAsync。
    await tester.runAsync(() async {
      await file.writeAsString(jsonEncode({
        'version': 1,
        'maxConcurrent': 2,
        'tasks': [_interruptedTask().toJson()],
      }));
      await manager.load();
    });
    expect(manager.interruptedCount, 1);

    await tester.pumpWidget(app(manager));
    await tester.pump();
    expect(find.textContaining('任务中断'), findsOneWidget);
    expect(find.text('已中断'), findsOneWidget);

    await tester.tap(find.text('全部继续'));
    await tester.pump();
    await tester.pump();
    expect(manager.interruptedCount, 0);
    expect(manager.tasks.single.status, DownloadTaskStatus.completed);
    expect(find.textContaining('收藏 #42'), findsOneWidget);
  });

  testWidgets('暂停、继续与删除任务', (tester) async {
    final gates = <Completer<DownloadExecutionResult>>[];
    executor.onDownload = (task, control) {
      final gate = Completer<DownloadExecutionResult>();
      gates.add(gate);
      return gate.future;
    };
    final manager = createManager();
    await manager.enqueue(_item(1));

    await tester.pumpWidget(app(manager));
    await tester.pump();
    expect(find.text('作品 1'), findsOneWidget);
    expect(find.text('下载中'), findsOneWidget);

    await tester.tap(find.byTooltip('暂停'));
    await tester.pump();
    expect(find.text('已暂停').last, findsOneWidget);

    gates.first.completeError(const DownloadCancelledException());
    await tester.pump();
    await tester.tap(find.byTooltip('继续'));
    await tester.pump();
    await tester.pump();
    expect(find.text('下载中'), findsOneWidget);

    gates.last.complete(const DownloadExecutionResult(savedItemId: '42'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('收藏 #42'), findsOneWidget);

    await tester.tap(find.byTooltip('删除'));
    await tester.pump();
    expect(find.textContaining('还没有下载任务'), findsOneWidget);
  });

  testWidgets('状态筛选与清理已完成', (tester) async {
    executor.onDownload = (task, control) async {
      if (task.mediaUrl.endsWith('2.jpg')) {
        throw const DownloadTaskFailure('网络中断');
      }
      return const DownloadExecutionResult(savedItemId: '1');
    };
    final manager = createManager();
    await manager.enqueue(_item(1));
    await manager.enqueue(_item(2));
    await tester.pumpWidget(app(manager));
    await tester.pump();
    await tester.pump();

    expect(find.text('作品 1'), findsOneWidget);
    expect(find.text('作品 2'), findsOneWidget);
    expect(find.text('网络中断'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '失败'));
    await tester.pump();
    expect(find.text('作品 2'), findsOneWidget);
    expect(find.text('作品 1'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '已完成'));
    await tester.pump();
    expect(find.text('作品 1'), findsOneWidget);
    expect(find.text('作品 2'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, '清理'));
    await tester.pump();
    expect(manager.completedCount, 0);
    expect(find.textContaining('当前筛选下没有任务'), findsOneWidget);
  });

  testWidgets('失败任务可以逐条重试', (tester) async {
    var failing = true;
    executor.onDownload = (task, control) async {
      if (failing) throw const DownloadTaskFailure('网络中断');
      return const DownloadExecutionResult(savedItemId: '5');
    };
    final manager = createManager();
    await manager.enqueue(_item(1));
    await tester.pumpWidget(app(manager));
    await tester.pump();
    await tester.pump();
    expect(find.text('失败').last, findsOneWidget);

    failing = false;
    await tester.tap(find.byTooltip('重试'));
    await tester.pump();
    await tester.pump();
    expect(manager.tasks.single.status, DownloadTaskStatus.completed);
    expect(find.textContaining('收藏 #5'), findsOneWidget);
  });

  testWidgets('非 retryable 失败项隐藏重试按钮并显示分类提示，批量重试仅重试可重试项', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime(2026, 12, 13, 10);
    DownloadTask failed(
      String id,
      DownloadFailureKind kind,
      String message,
    ) =>
        DownloadTask(
          id: id,
          itemId: 'danbooru:$id',
          mediaUrl: 'https://cdn.example.test/$id.jpg',
          pageUrl: 'https://danbooru.example.test/posts/$id',
          kind: MediaKind.image,
          title: '任务-$id',
          authorName: '画师',
          source: SourceId.danbooru,
          rating: ContentRating.general,
          tags: const ['landscape'],
          status: DownloadTaskStatus.failed,
          errorMessage: message,
          failureKind: kind,
          createdAt: now,
          updatedAt: now,
        );

    final manager = createManager(persistent: true);
    await tester.runAsync(() async {
      await file.writeAsString(jsonEncode({
        'version': 1,
        'maxConcurrent': 2,
        'tasks': [
          failed('retry', DownloadFailureKind.retryable, '临时网络波动').toJson(),
          failed(
            'reconfirm',
            DownloadFailureKind.reconfirmRequired,
            '插件授权已失效，请回到作品重新下载。',
          ).toJson(),
          failed(
            'source',
            DownloadFailureKind.sourceUnavailable,
            '当前来源已停用或卸载，无法继续下载。',
          ).toJson(),
          failed(
            'policy',
            DownloadFailureKind.policyBlocked,
            '这条内容未通过屏蔽规则检查，不能保存。',
          ).toJson(),
        ],
      }));
      await manager.load();
    });

    await tester.pumpWidget(app(manager));
    await tester.pumpAndSettle();

    expect(find.text('需重新确认'), findsOneWidget);
    expect(find.text('来源不可用'), findsOneWidget);
    expect(find.text('规则限制'), findsOneWidget);
    expect(find.text('插件授权已失效，请回到作品重新下载。'), findsOneWidget);
    expect(find.text('当前来源已停用或卸载，无法继续下载。'), findsOneWidget);
    expect(find.text('这条内容未通过屏蔽规则检查，不能保存。'), findsOneWidget);
    expect(find.byTooltip('重试'), findsOneWidget);

    await tester.tap(find.text('重试可重试项'));
    await tester.pump();
    await tester.pump();
    expect(executor.started, ['retry']);
    expect(manager.completedCount, 1);
    expect(manager.failedCount, 3);
    expect(find.byTooltip('重试'), findsNothing);
    expect(find.text('重试可重试项'), findsNothing);
  });
}
