import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

DownloadTask _task({
  required String mediaUrl,
  required String pageUrl,
  List<String> tags = const ['anime'],
  MediaKind kind = MediaKind.image,
}) =>
    DownloadTask(
      id: 'd1',
      itemId: 'task:1',
      mediaUrl: mediaUrl,
      pageUrl: pageUrl,
      kind: kind,
      title: '下载测试',
      authorName: '画师',
      source: SourceId.bluesky,
      rating: ContentRating.general,
      tags: tags,
      status: DownloadTaskStatus.queued,
      createdAt: DateTime.utc(2026, 12, 13),
      updatedAt: DateTime.utc(2026, 12, 13),
    );

void main() {
  late Directory dir;
  late SavedRepository repository;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('download_executor_');
    final files = Directory(p.join(dir.path, 'saved_files'))..createSync();
    repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: files,
    );
  });

  tearDown(() async {
    await repository.database.close();
    await dir.delete(recursive: true);
  });

  test('默认执行器通过图片安全链路保存原文件', () async {
    final client = MockClient((request) async {
      expect(request.headers['User-Agent'], isNotEmpty);
      return http.Response.bytes(
        Uint8List.fromList([1, 2, 3, 4]),
        200,
        headers: {'content-type': 'image/png'},
      );
    });
    final executor = LibraryDownloadExecutor(
      repository: () async => repository,
      client: client,
    );
    final task = _task(
      mediaUrl: 'https://example.test/photo.png',
      pageUrl: 'https://example.test/post/1',
    );

    final result = await executor.download(
      task,
      DownloadTaskControl(onProgress: (_, __) {}),
    );

    expect(result.alreadySaved, isFalse);
    expect(result.savedItemId, isNotNull);
    expect(await repository.isSaved(task.mediaUrl), isTrue);
    expect(await executor.isAlreadySaved(task), isTrue);
    client.close();
  });

  test('黑名单与流媒体三站被拒绝，不会发起下载', () async {
    var requested = 0;
    final client = MockClient((request) async {
      requested++;
      return http.Response('', 500);
    });
    final executor = LibraryDownloadExecutor(
      repository: () async => repository,
      client: client,
    );

    await expectLater(
      executor.download(
        _task(
          mediaUrl: 'https://example.test/photo.png',
          pageUrl: 'https://example.test/post/1',
          tags: [ContentRules.blockedTags.first],
        ),
        DownloadTaskControl(onProgress: (_, __) {}),
      ),
      throwsA(isA<DownloadTaskFailure>()),
    );

    await expectLater(
      executor.download(
        _task(
          mediaUrl: 'https://www.youtube.com/watch?v=abc',
          pageUrl: 'https://www.youtube.com/watch?v=abc',
        ),
        DownloadTaskControl(onProgress: (_, __) {}),
      ),
      throwsA(isA<DownloadTaskFailure>()),
    );
    expect(requested, 0);
    client.close();
  });

  test('取消后的任务不再写入收藏库', () async {
    final client = MockClient(
      (request) async => http.Response.bytes(
        Uint8List.fromList([1, 2, 3]),
        200,
        headers: {'content-type': 'image/png'},
      ),
    );
    final executor = LibraryDownloadExecutor(
      repository: () async => repository,
      client: client,
    );
    final control = DownloadTaskControl(onProgress: (_, __) {})..cancel();

    await expectLater(
      executor.download(
        _task(
          mediaUrl: 'https://example.test/photo.png',
          pageUrl: 'https://example.test/post/1',
        ),
        control,
      ),
      throwsA(isA<DownloadCancelledException>()),
    );
    expect(await repository.isSaved('https://example.test/photo.png'), isFalse);
    client.close();
  });
}
