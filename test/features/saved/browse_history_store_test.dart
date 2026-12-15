import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:path/path.dart' as p;

FeedItem _imageItem({
  String id = 'danbooru:1',
  String title = '海边的少女',
  String author = '画师甲',
  List<String> tags = const ['landscape'],
  ContentRating rating = ContentRating.general,
}) {
  return FeedItem(
    id: id,
    source: SourceId.danbooru,
    kind: MediaKind.image,
    rating: rating,
    mediaUrl: 'https://cdn.example.test/$id.jpg',
    pageUrl: 'https://danbooru.example.test/posts/$id',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 1),
    title: title,
    thumbnailUrl: 'https://cdn.example.test/$id-thumb.jpg',
  );
}

FeedItem _videoItem({
  String id = 'bluesky:2',
  String title = '夜间飞行',
  String author = '画师乙',
  List<String> tags = const ['sakuga'],
}) {
  return FeedItem(
    id: id,
    source: SourceId.bluesky,
    kind: MediaKind.video,
    rating: ContentRating.general,
    mediaUrl: 'https://video.example.test/$id.m3u8',
    pageUrl: 'https://bsky.example.test/post/$id',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 2),
    title: title,
    thumbnailUrl: 'https://cdn.example.test/$id-thumb.jpg',
  );
}

void main() {
  late Directory directory;
  late File file;
  late DateTime now;

  DateTime clock() => now;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('hako_history_');
    file = File(p.join(directory.path, BrowseHistoryStore.fileName));
    now = DateTime(2026, 12, 13, 9);
  });

  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  BrowseHistoryStore createStore({bool persistent = true}) {
    return BrowseHistoryStore(
      resolveFile: persistent ? () async => file : () async => null,
      clock: clock,
    );
  }

  test('图片与视频按 itemId 去重并把最近一次置顶', () async {
    final store = createStore();
    await store.record(_imageItem());
    now = now.add(const Duration(minutes: 5));
    await store.record(_videoItem());
    expect(store.length, 2);
    expect(store.entries.first.itemId, 'bluesky:2');

    now = now.add(const Duration(minutes: 5));
    await store.record(
      _imageItem(title: '海边的少女 · 修订'),
      videoPosition: const Duration(seconds: 42),
      videoDuration: const Duration(minutes: 3),
    );

    expect(store.length, 2);
    final first = store.entries.first;
    expect(first.itemId, 'danbooru:1');
    expect(first.title, '海边的少女 · 修订');
    expect(first.viewedAt, now);
    expect(store.entries.last.itemId, 'bluesky:2');
  });

  test('搜索支持关键词、媒体类型与来源筛选', () async {
    final store = createStore(persistent: false);
    await store.record(_imageItem());
    now = now.add(const Duration(minutes: 1));
    await store.record(_videoItem());
    now = now.add(const Duration(minutes: 1));
    await store.record(
      _imageItem(id: 'danbooru:3', title: '海边循环', author: '画师丙'),
    );

    expect(store.search(query: '海边'), hasLength(2));
    expect(store.search(query: 'sakuga'), hasLength(1));
    expect(store.search(query: '画师丙'), hasLength(1));
    expect(store.search(query: 'bluesky:2'), hasLength(1));
    expect(store.search(kind: MediaKind.video), hasLength(1));
    expect(store.search(source: SourceId.danbooru), hasLength(2));
    expect(
      store.search(query: '海边', source: SourceId.bluesky),
      isEmpty,
    );
    expect(store.search(query: '  '), hasLength(3));
  });

  test('批量删除与清空会同步落盘', () async {
    final store = createStore();
    await store.record(_imageItem());
    await store.record(_videoItem());
    final removedId = store.entries.first.id;

    await store.removeIds({removedId});
    expect(store.length, 1);

    final reloaded = createStore();
    await reloaded.load();
    expect(reloaded.length, 1);
    expect(reloaded.entries.single.itemId, 'danbooru:1');

    await store.clear();
    expect(store.length, 0);
    final afterClear = createStore();
    await afterClear.load();
    expect(afterClear.length, 0);
  });

  test('关闭记录后既不追加内存也不落盘', () async {
    final store = createStore();
    await store.record(_imageItem());
    await store.setRecordingEnabled(false);
    await store.record(_videoItem());
    expect(store.length, 1);

    final reloaded = createStore();
    await reloaded.load();
    expect(reloaded.recordingEnabled, isFalse);
    expect(reloaded.length, 1);

    await reloaded.record(_videoItem(id: 'bluesky:9'));
    expect(reloaded.length, 1);

    await reloaded.setRecordingEnabled(true);
    await reloaded.record(_videoItem(id: 'bluesky:9'));
    expect(reloaded.length, 2);
  });

  test('原子持久化重启后保留字段并清理临时文件', () async {
    final store = createStore();
    await store.record(
      _videoItem(),
      videoPosition: const Duration(seconds: 90),
      videoDuration: const Duration(minutes: 4),
    );
    expect(File('${file.path}.tmp').existsSync(), isFalse);

    final reloaded = createStore();
    await reloaded.load();
    final entry = reloaded.entries.single;
    expect(entry.id, isNotEmpty);
    expect(entry.itemId, 'bluesky:2');
    expect(entry.kind, MediaKind.video);
    expect(entry.source, SourceId.bluesky);
    expect(entry.title, '夜间飞行');
    expect(entry.authorName, '画师乙');
    expect(entry.pageUrl, 'https://bsky.example.test/post/bluesky:2');
    expect(entry.thumbnailUrl, contains('bluesky:2-thumb'));
    expect(entry.tags, ['sakuga']);
    expect(entry.videoPositionSeconds, 90);
    expect(entry.videoDurationSeconds, 240);
  });

  test('容量上限自动淘汰最旧记录', () async {
    final store = createStore(persistent: false);
    for (var index = 0; index < BrowseHistoryStore.maxEntries + 5; index++) {
      now = now.add(const Duration(seconds: 1));
      await store.record(
        _imageItem(id: 'danbooru:$index', title: '作品 $index'),
      );
    }
    expect(store.length, BrowseHistoryStore.maxEntries);
    expect(store.entries.first.itemId,
        'danbooru:${BrowseHistoryStore.maxEntries + 4}');
    expect(
      store.entries.any((entry) => entry.itemId == 'danbooru:0'),
      isFalse,
    );
    expect(
      store.entries.any((entry) => entry.itemId == 'danbooru:5'),
      isTrue,
    );
  });

  test('黑名单与自定义屏蔽词不会写入历史', () async {
    final store = createStore(persistent: false);
    await store.record(
      _imageItem(id: 'danbooru:blocked', tags: const ['loli']),
    );
    await store.record(
      _imageItem(id: 'danbooru:custom', tags: const ['自定义屏蔽词']),
      rules: const ContentRules(customBlockedTags: {'自定义屏蔽词'}),
    );
    expect(store.length, 0);
  });

  test('损坏的历史文件按空历史启动', () async {
    await file.writeAsString('{not json');
    final store = createStore();
    await store.load();
    expect(store.length, 0);
    await store.record(_imageItem());
    expect(store.length, 1);
    final data = jsonDecode(await file.readAsString());
    expect(data, isA<Map<String, dynamic>>());
  });
}
