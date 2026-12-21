import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:path/path.dart' as p;

FeedItem _item(
  int index, {
  String? mediaUrl,
  MediaKind kind = MediaKind.image,
  String? title,
}) {
  final id = 'danbooru:$index';
  return FeedItem(
    id: id,
    source: SourceId.danbooru,
    kind: kind,
    rating: ContentRating.general,
    mediaUrl: mediaUrl ?? 'https://cdn.example.test/$index.jpg',
    pageUrl: 'https://danbooru.example.test/posts/$index',
    authorName: '画师 $index',
    tags: const ['landscape'],
    publishedAt: DateTime.utc(2026, 12, 1),
    title: title ?? '作品 $index',
  );
}

DownloadTask _downloadingTask({
  String id = 'd1',
  String mediaUrl = 'https://cdn.example.test/1.jpg',
  DownloadTaskStatus status = DownloadTaskStatus.downloading,
}) {
  final now = DateTime(2026, 12, 13, 10);
  return DownloadTask(
    id: id,
    itemId: 'danbooru:1',
    mediaUrl: mediaUrl,
    pageUrl: 'https://danbooru.example.test/posts/1',
    kind: MediaKind.image,
    title: '作品 1',
    authorName: '画师 1',
    source: SourceId.danbooru,
    rating: ContentRating.general,
    tags: const ['landscape'],
    status: status,
    createdAt: now,
    updatedAt: now,
  );
}

class _FakeExecutor implements DownloadTaskExecutor {
  bool alreadySaved = false;
  int alreadySavedChecks = 0;
  final List<String> started = [];
  final List<DownloadTaskControl> controls = [];
  Future<DownloadExecutionResult> Function(
    DownloadTask task,
    DownloadTaskControl control,
  )? onDownload;

  @override
  Future<bool> isAlreadySaved(DownloadTask task) async {
    alreadySavedChecks++;
    return alreadySaved;
  }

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

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  late Directory directory;
  late File file;
  late _FakeExecutor executor;
  final managers = <DownloadManager>[];

  setUp(() {
    directory = Directory.systemTemp.createTempSync('hako_download_');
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

  DownloadManager createManager({
    bool persistent = false,
    int maxConcurrent = DownloadManager.defaultMaxConcurrent,
    Directory? partialDirectory,
    bool withExecutor = true,
  }) {
    final manager = DownloadManager(
      resolveFile: persistent ? () async => file : () async => null,
      executor: withExecutor ? executor : null,
      maxConcurrent: maxConcurrent,
      partialDirectory: partialDirectory,
      clock: () => DateTime(2026, 12, 13, 10),
    );
    managers.add(manager);
    return manager;
  }

  test('并发上限为 2 时只启动两个任务，完成后自动补位', () async {
    final gates = <Completer<DownloadExecutionResult>>[];
    executor.onDownload = (task, control) {
      final gate = Completer<DownloadExecutionResult>();
      gates.add(gate);
      return gate.future;
    };
    final manager = createManager(maxConcurrent: 2);

    await manager.enqueue(_item(1));
    await manager.enqueue(_item(2));
    await manager.enqueue(_item(3));
    await _flush();

    expect(manager.downloadingCount, 2);
    expect(executor.started, hasLength(2));
    expect(
      manager.tasks.where((task) => task.status == DownloadTaskStatus.queued),
      hasLength(1),
    );

    gates.first.complete(const DownloadExecutionResult(savedItemId: '1'));
    await _flush();
    expect(executor.started, hasLength(3));
    expect(manager.downloadingCount, 2);

    for (final gate in gates.skip(1)) {
      if (!gate.isCompleted) {
        gate.complete(const DownloadExecutionResult(savedItemId: '1'));
      }
    }
    await _flush();
    expect(manager.completedCount, 3);
  });

  test('暂停会取消执行并可继续；继续后重新下载', () async {
    final gates = <Completer<DownloadExecutionResult>>[];
    executor.onDownload = (task, control) {
      final gate = Completer<DownloadExecutionResult>();
      gates.add(gate);
      return gate.future;
    };
    final manager = createManager();
    final task = await manager.enqueue(_item(1));
    await _flush();
    expect(manager.downloadingCount, 1);
    expect(executor.controls.single.isCancelled, isFalse);

    await manager.pause(task.id);
    expect(manager.tasks.single.status, DownloadTaskStatus.paused);
    expect(executor.controls.single.isCancelled, isTrue);

    gates.first.completeError(const DownloadCancelledException());
    await _flush();
    expect(manager.tasks.single.status, DownloadTaskStatus.paused);

    await manager.resume(task.id);
    await _flush();
    expect(executor.started, hasLength(2));
    expect(manager.tasks.single.status, DownloadTaskStatus.downloading);

    gates.last.complete(const DownloadExecutionResult(savedItemId: '7'));
    await _flush();
    expect(manager.tasks.single.status, DownloadTaskStatus.completed);
    expect(manager.tasks.single.savedItemId, '7');
  });

  test('取消后任务留在已取消状态，可手动重试', () async {
    final gates = <Completer<DownloadExecutionResult>>[];
    executor.onDownload = (task, control) {
      final gate = Completer<DownloadExecutionResult>();
      gates.add(gate);
      return gate.future;
    };
    final manager = createManager();
    final task = await manager.enqueue(_item(1));
    await _flush();

    await manager.cancel(task.id);
    expect(manager.tasks.single.status, DownloadTaskStatus.cancelled);
    expect(executor.controls.single.isCancelled, isTrue);

    gates.first.completeError(const DownloadCancelledException());
    await _flush();
    expect(manager.tasks.single.status, DownloadTaskStatus.cancelled);

    await manager.retry(task.id);
    await _flush();
    expect(executor.started, hasLength(2));
    gates.last.complete(const DownloadExecutionResult(savedItemId: '9'));
    await _flush();
    expect(manager.tasks.single.status, DownloadTaskStatus.completed);
  });

  test('失败任务记录可展示原因，重试全部失败任务', () async {
    var failing = true;
    executor.onDownload = (task, control) async {
      if (failing) throw const DownloadTaskFailure('网络中断');
      return const DownloadExecutionResult(savedItemId: '11');
    };
    final manager = createManager(maxConcurrent: 2);
    final first = await manager.enqueue(_item(1));
    final second = await manager.enqueue(_item(2));
    await _flush();

    expect(manager.failedCount, 2);
    expect(
        manager.tasks.every((task) => task.status == DownloadTaskStatus.failed),
        isTrue);
    expect(
      manager.tasks.firstWhere((task) => task.id == first.id).errorMessage,
      '网络中断',
    );
    expect(
      manager.tasks.firstWhere((task) => task.id == second.id).errorMessage,
      '网络中断',
    );

    failing = false;
    await manager.retryAllFailed();
    await _flush();
    expect(manager.completedCount, 2);
    expect(manager.failedCount, 0);
  });

  test('同 mediaUrl 不重复入队，已入库任务直接完成', () async {
    final gates = <Completer<DownloadExecutionResult>>[];
    executor.onDownload = (task, control) {
      final gate = Completer<DownloadExecutionResult>();
      gates.add(gate);
      return gate.future;
    };
    final manager = createManager();
    final first = await manager.enqueue(_item(1));
    final duplicate = await manager.enqueue(
      _item(2, mediaUrl: 'https://cdn.example.test/1.jpg'),
    );
    expect(duplicate.id, first.id);
    expect(manager.tasks, hasLength(1));
    expect(executor.started, hasLength(1));

    executor.alreadySaved = true;
    final saved = await manager.enqueue(_item(3));
    expect(executor.alreadySavedChecks, greaterThan(0));
    expect(
      manager.tasks.firstWhere((task) => task.id == saved.id).status,
      DownloadTaskStatus.completed,
    );
    expect(executor.started, hasLength(1));
  });

  test('异常退出后下载中任务自动暂停并标记中断，同时清理 .part', () async {
    await file.writeAsString(jsonEncode({
      'version': 1,
      'maxConcurrent': 3,
      'tasks': [_downloadingTask().toJson()],
    }));
    final partialDirectory = Directory(p.join(directory.path, 'tmp'))
      ..createSync();
    final part = File(p.join(partialDirectory.path, 'video.part'))
      ..writeAsStringSync('partial');
    final keep = File(p.join(partialDirectory.path, 'keep.tmp'))
      ..writeAsStringSync('keep');

    final manager = createManager(
      persistent: true,
      partialDirectory: partialDirectory,
    );
    await manager.load();

    expect(manager.maxConcurrent, 3);
    final task = manager.tasks.single;
    expect(task.status, DownloadTaskStatus.paused);
    expect(task.interruptedByRestart, isTrue);
    expect(manager.interruptedCount, 1);
    expect(part.existsSync(), isFalse);
    expect(keep.existsSync(), isTrue);

    await manager.resumeInterrupted();
    await _flush();
    expect(manager.interruptedCount, 0);
    expect(manager.tasks.single.status, DownloadTaskStatus.completed);
    expect(executor.started, hasLength(1));
    expect(task.updatedAt, isNotNull);
  });

  test('队列与并发数原子持久化，重启后恢复', () async {
    final manager = createManager(persistent: true, withExecutor: false);
    await manager.enqueue(_item(1));
    await manager.setMaxConcurrent(4);

    expect(File('${file.path}.tmp').existsSync(), isFalse);
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(data['maxConcurrent'], 4);
    expect(data['tasks'], hasLength(1));

    final reloaded = createManager(persistent: true, withExecutor: false);
    await reloaded.load();
    expect(reloaded.maxConcurrent, 4);
    expect(reloaded.tasks, hasLength(1));
    expect(reloaded.tasks.single.status, DownloadTaskStatus.queued);
    expect(reloaded.tasks.single.title, '作品 1');
  });

  test('并发数限制在 1 到 4 之间', () async {
    final manager = createManager();
    await manager.setMaxConcurrent(9);
    expect(manager.maxConcurrent, 4);
    await manager.setMaxConcurrent(0);
    expect(manager.maxConcurrent, 1);
  });

  test('已完成的清理只移除记录', () async {
    final manager = createManager();
    await manager.enqueue(_item(1));
    await _flush();
    expect(manager.completedCount, 1);

    await manager.clearCompleted();
    expect(manager.tasks, isEmpty);
  });

  test('损坏的队列文件按空队列启动', () async {
    await file.writeAsString('{broken');
    final manager = createManager(persistent: true);
    await manager.load();
    expect(manager.tasks, isEmpty);
    await manager.enqueue(_item(1));
    expect(manager.tasks, hasLength(1));
  });

  test('失败分类往返持久化、兼容旧 JSON，且仅 retryable 允许单条与批量重试', () async {
    final now = DateTime(2026, 12, 13, 10);
    DownloadTask failedTask(
      String id, {
      String itemId = 'danbooru:1',
      DownloadFailureKind? kind,
      String? errorMessage,
    }) =>
        DownloadTask(
          id: id,
          itemId: itemId,
          mediaUrl: 'https://cdn.example.test/$id.jpg',
          pageUrl: 'https://danbooru.example.test/posts/$id',
          kind: MediaKind.image,
          title: '任务 $id',
          authorName: '画师',
          source: SourceId.danbooru,
          rating: ContentRating.general,
          tags: const ['landscape'],
          status: DownloadTaskStatus.failed,
          errorMessage: errorMessage,
          failureKind: kind,
          createdAt: now,
          updatedAt: now,
        );

    final legacyNormal = failedTask('legacy-normal').toJson();
    final legacyPlugin = failedTask(
      'legacy-plugin',
      itemId: 'plugin:org.example.image:image.example:NDI',
    ).toJson();
    final pausedPlugin = DownloadTask(
      id: 'paused-plugin',
      itemId: 'plugin:org.example.video:video.example:NDI',
      mediaUrl: 'https://video.example/movie.mp4',
      pageUrl: 'https://video.example/works/42',
      kind: MediaKind.video,
      title: '插件视频',
      authorName: '画师',
      source: SourceId.custom,
      rating: ContentRating.general,
      tags: const ['sky'],
      status: DownloadTaskStatus.paused,
      createdAt: now,
      updatedAt: now,
    ).toJson();

    await file.writeAsString(jsonEncode({
      'version': 1,
      'maxConcurrent': 2,
      'tasks': [
        legacyNormal,
        legacyPlugin,
        pausedPlugin,
        failedTask('source-off', kind: DownloadFailureKind.sourceUnavailable)
            .toJson(),
        failedTask('blocked', kind: DownloadFailureKind.policyBlocked).toJson(),
        failedTask('reconfirm', kind: DownloadFailureKind.reconfirmRequired)
            .toJson(),
      ],
    }));

    final manager = createManager(persistent: true);
    await manager.load();

    final byId = {for (final task in manager.tasks) task.id: task};
    expect(
      byId['legacy-normal']!.effectiveFailureKind,
      DownloadFailureKind.retryable,
    );
    expect(byId['legacy-normal']!.canRetry, isTrue);
    expect(
      byId['legacy-plugin']!.effectiveFailureKind,
      DownloadFailureKind.reconfirmRequired,
    );
    expect(byId['legacy-plugin']!.canRetry, isFalse);
    expect(byId['paused-plugin']!.status, DownloadTaskStatus.failed);
    expect(
      byId['paused-plugin']!.effectiveFailureKind,
      DownloadFailureKind.reconfirmRequired,
    );
    expect(byId['paused-plugin']!.canRetry, isFalse);
    expect(
      byId['source-off']!.effectiveFailureKind,
      DownloadFailureKind.sourceUnavailable,
    );
    expect(byId['source-off']!.canRetry, isFalse);
    expect(
      byId['blocked']!.effectiveFailureKind,
      DownloadFailureKind.policyBlocked,
    );
    expect(byId['blocked']!.canRetry, isFalse);
    expect(
      byId['reconfirm']!.effectiveFailureKind,
      DownloadFailureKind.reconfirmRequired,
    );
    expect(byId['reconfirm']!.canRetry, isFalse);
    expect(manager.retryableFailedCount, 1);

    // 单条重试必须拦截非 retryable 任务。
    await manager.retry('legacy-plugin');
    await manager.retry('paused-plugin');
    await manager.retry('source-off');
    await manager.retry('blocked');
    await manager.retry('reconfirm');
    await _flush();
    expect(executor.started, isEmpty);

    // 批量重试仅重排 retryable 项。
    await manager.retryAllFailed();
    await _flush();
    expect(executor.started, ['legacy-normal']);
    expect(manager.completedCount, 1);
    expect(manager.failedCount, 5);
  });
}
