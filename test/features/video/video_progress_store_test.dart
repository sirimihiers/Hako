import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/video/video_progress_store.dart';

void main() {
  late Directory directory;
  late File file;
  late VideoProgressStore store;

  VideoProgressStore newStore() =>
      VideoProgressStore(resolveFile: () async => file);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hako_video_progress_');
    file = File('${directory.path}/progress.json');
    store = newStore();
  });

  tearDown(() => directory.delete(recursive: true));

  test('同一作品换直链仍能恢复，本地视频使用独立文件哈希，仅写摘要和时间', () async {
    final first = VideoProgressKey.forWork(_work('secret-expired'));
    final refreshed = VideoProgressKey.forWork(_work('secret-refreshed'));
    final local = VideoProgressKey.forFile('f' * 64)!;
    expect(first.digest, refreshed.digest);
    expect(local.digest, isNot(first.digest));
    expect(VideoProgressKey.forFile('/private/path.mp4'), isNull);

    await Future.wait([
      store.update(first, const Duration(seconds: 12), generation: 0),
      store.update(local, const Duration(seconds: 9), generation: 0),
    ]);
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(json, {
      'enabled': true,
      'positions': {first.digest: 12000, local.digest: 9000},
    });
    final reopened = newStore();
    await reopened.load();
    expect(reopened.positionFor(refreshed), const Duration(seconds: 12));
    expect(reopened.positionFor(local), const Duration(seconds: 9));
  });

  test('仅匹配当前作品，最近写入优先且跨重启保留顺序', () async {
    final a = _work('secret-a');
    final b = _work('secret-b', id: 'danbooru:235');
    final c = _work('secret-c', id: 'danbooru:236');
    Future<void> write(FeedItem item, int? seconds) => store.update(
          VideoProgressKey.forWork(item),
          seconds == null ? null : Duration(seconds: seconds),
          generation: store.generation,
        );
    await write(a, 10);
    await write(b, 11);
    await write(c, 12);
    await write(a, 13);
    final reopened = newStore();
    await reopened.load();
    expect(reopened.recentWorks([b, a], limit: 6).map((e) => e.item), [a, b]);
    expect(reopened.recentWorks([b, a], limit: 1).single.position,
        const Duration(seconds: 13));

    await write(a, null);
    expect(store.recentWorks([a, b], limit: 6).map((e) => e.item), [b]);
    await store.setEnabled(false);
    expect(store.recentWorks([a, b], limit: 6), isEmpty);
    await store.setEnabled(true);
    await store.clear();
    expect(store.recentWorks([a, b], limit: 6), isEmpty);
  });

  test('关闭跨重启生效，清除与延迟关闭播放器不会恢复旧记录', () async {
    final work = VideoProgressKey.forWork(_work('secret'));
    const checkpoint = Duration(seconds: 20);
    await store.update(work, checkpoint, generation: store.generation);
    expect(await store.setEnabled(false), isTrue);
    await store.update(work, const Duration(seconds: 30), generation: 0);
    final reopened = newStore();
    await reopened.load();
    expect(reopened.enabled, isFalse);
    expect(reopened.positionFor(work), isNull);

    expect(await reopened.setEnabled(true), isTrue);
    expect(reopened.positionFor(work), checkpoint);
    final previousGeneration = reopened.generation;
    await Future.wait([
      reopened.clear(),
      reopened.update(work, checkpoint, generation: previousGeneration),
    ]);
    final cleared = newStore();
    await cleared.load();
    expect(cleared.positionFor(work), isNull);
  });

  test('略过开头、未知时长和片尾，短片使用适当的片尾阈值', () {
    final checkpoint = VideoProgressStore.resumablePosition;
    const short = Duration(seconds: 4);
    const long = Duration(minutes: 10);
    expect(checkpoint(const Duration(milliseconds: 999), short), isNull);
    expect(checkpoint(const Duration(seconds: 2), Duration.zero), isNull);
    expect(checkpoint(const Duration(seconds: 2), short),
        const Duration(seconds: 2));
    expect(checkpoint(const Duration(milliseconds: 3799), short), isNotNull);
    expect(checkpoint(const Duration(milliseconds: 3800), short), isNull);
    expect(checkpoint(const Duration(seconds: 589), long), isNotNull);
    expect(checkpoint(const Duration(seconds: 590), long), isNull);
  });
}

FeedItem _work(String token, {String id = 'danbooru:234'}) => FeedItem(
      id: id,
      source: SourceId.danbooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/video.mp4?token=$token',
      pageUrl: 'https://example.test/posts/234',
      authorName: '测试作者',
      tags: const ['动画'],
      publishedAt: DateTime.utc(2026),
    );
