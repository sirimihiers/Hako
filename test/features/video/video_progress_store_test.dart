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

  test('超过 500 条时淘汰最久未更新的条目', () async {
    final memory = VideoProgressStore();
    final keys = <VideoProgressKey>[];
    for (var i = 0; i < VideoProgressStore.maxEntries + 1; i++) {
      final key =
          VideoProgressKey.forWork(_work('secret-$i', id: 'danbooru:$i'));
      keys.add(key);
      await memory.update(
        key,
        Duration(seconds: i + 1),
        generation: memory.generation,
      );
    }

    expect(memory.positionFor(keys.first), isNull);
    expect(memory.positionFor(keys[1]), const Duration(seconds: 2));
    expect(memory.positionFor(keys.last),
        const Duration(seconds: VideoProgressStore.maxEntries + 1));

    final candidates = [
      for (var i = 0; i < keys.length; i++)
        _work('secret-$i', id: 'danbooru:$i'),
    ];
    expect(
      memory.recentWorks(candidates, limit: VideoProgressStore.maxEntries + 10),
      hasLength(VideoProgressStore.maxEntries),
    );
    expect(
      memory.recentWorks(candidates, limit: 1).single.item.id,
      'danbooru:${VideoProgressStore.maxEntries}',
    );
  });

  test('重新更新最旧条目会刷新其顺序并保留，落盘不超过 500 条', () async {
    final keys = [
      for (var i = 0; i < VideoProgressStore.maxEntries; i++)
        VideoProgressKey.forWork(_work('secret-$i', id: 'danbooru:$i')),
    ];
    final positions = <String, int>{
      for (var i = 0; i < keys.length; i++) keys[i].digest: (i + 1) * 1000,
    };
    await file
        .writeAsString(jsonEncode({'enabled': true, 'positions': positions}));

    final loaded = newStore();
    await loaded.load();
    expect(loaded.positionFor(keys.first), const Duration(seconds: 1));

    await loaded.update(
      keys.first,
      const Duration(seconds: 600),
      generation: loaded.generation,
    );
    final extra =
        VideoProgressKey.forWork(_work('secret-extra', id: 'danbooru:extra'));
    await loaded.update(
      extra,
      const Duration(seconds: 700),
      generation: loaded.generation,
    );

    expect(loaded.positionFor(keys.first), const Duration(seconds: 600));
    expect(loaded.positionFor(keys[1]), isNull);
    expect(loaded.positionFor(keys[2]), const Duration(seconds: 3));
    expect(loaded.positionFor(extra), const Duration(seconds: 700));

    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final stored = json['positions'] as Map<String, dynamic>;
    expect(stored, hasLength(VideoProgressStore.maxEntries));
    expect(stored.containsKey(keys.first.digest), isTrue);
    expect(stored.containsKey(keys[1].digest), isFalse);

    final recent = loaded.recentWorks(
      [
        _work('secret-0', id: 'danbooru:0'),
        _work('secret-2', id: 'danbooru:2'),
      ],
      limit: 1,
    );
    expect(recent.single.item.id, 'danbooru:0');
  });

  test('加载超过 500 条的旧文件时内存保留最新 500 条且读取不写盘', () async {
    const total = VideoProgressStore.maxEntries + 20;
    final keys = [
      for (var i = 0; i < total; i++)
        VideoProgressKey.forWork(_work('secret-$i', id: 'danbooru:$i')),
    ];
    final positions = <String, int>{
      for (var i = 0; i < total; i++) keys[i].digest: (i + 1) * 1000,
    };
    final original = jsonEncode({'enabled': true, 'positions': positions});
    await file.writeAsString(original);

    final loaded = newStore();
    await loaded.load();
    for (var i = 0; i < total - VideoProgressStore.maxEntries; i++) {
      expect(loaded.positionFor(keys[i]), isNull, reason: '第 $i 条应被淘汰');
    }
    expect(loaded.positionFor(keys[20]), const Duration(seconds: 21));
    expect(loaded.positionFor(keys.last), const Duration(seconds: total));
    expect(await file.readAsString(), original, reason: '只读加载不应写盘');

    final candidates = [
      for (var i = 0; i < total; i++) _work('secret-$i', id: 'danbooru:$i'),
    ];
    expect(
      loaded.recentWorks(candidates, limit: total),
      hasLength(VideoProgressStore.maxEntries),
    );

    await loaded.update(
      keys.last,
      const Duration(seconds: total + 1),
      generation: loaded.generation,
    );
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(
      (json['positions'] as Map<String, dynamic>).length,
      VideoProgressStore.maxEntries,
    );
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
