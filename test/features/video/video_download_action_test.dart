import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/video_download_action.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _page = 'https://danbooru.donmai.us/posts/41';
const _cdn = 'https://cdn.donmai.us';
const _direct =
    '<a download href="$_cdn/clip.mp4?signature=private">Download</a>';
const _hls = '<a download href="$_cdn/master.m3u8">Download</a>';
const _master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=1280x720
high.m3u8
''';

String _vod(String segment) => '''
#EXTM3U
#EXTINF:3.0,
$segment
#EXT-X-ENDLIST
''';

String _post(
        {String tags = 'sky', String rating = 'g', String links = _direct}) =>
    '''
<section class="image-container" data-id="41" data-width="1280" data-height="720"
 data-rating="$rating" data-tags="$tags"></section>
<li id="post-option-download">$links</li>''';

FeedItem _item({
  SourceId source = SourceId.danbooru,
  List<String> tags = const ['anime'],
  ContentRating rating = ContentRating.general,
  String mediaUrl = '$_cdn/play.mp4?signature=playonly',
}) =>
    FeedItem(
      source: source,
      kind: MediaKind.video,
      rating: rating,
      id: 'danbooru:41',
      pageUrl: _page,
      authorName: '画师',
      tags: tags,
      mediaUrl: mediaUrl,
      publishedAt: DateTime.utc(2026),
    );

DownloadTask _task(
        {String? quality = 'mp4:1280x720',
        String mediaUrl = '$_cdn/clip.mp4'}) =>
    DownloadTask(
      id: 't1',
      itemId: 'danbooru:41',
      mediaUrl: mediaUrl,
      pageUrl: _page,
      kind: MediaKind.video,
      title: '长空',
      authorName: '画师',
      source: SourceId.danbooru,
      rating: ContentRating.general,
      tags: const ['anime'],
      status: DownloadTaskStatus.queued,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      videoQuality: quality,
    );

DownloadTaskControl _control() => DownloadTaskControl(onProgress: (_, __) {});

class _Fixture {
  final sources = SourcesStore.memory(
      initial: const SourcesPreferences(enableDanbooru: true));
  final blocked = CustomBlockedTagsStore.memory();
  final requested = <String>[];
  String post = _post();
  final playlists = <String, String>{
    '/master.m3u8': _master,
    '/low.m3u8': _vod('low.ts'),
    '/high.m3u8': _vod('high.ts')
  };
  Future<void> Function()? beforeTransfer;
  late final executor = LibraryDownloadExecutor(
    repository: () async => repository!,
    sourcesStore: sources,
    customBlockedTagsStore: blocked,
    client: MockClient(_serve),
  );
  SavedRepository? repository;

  Future<http.Response> _serve(http.Request request) async {
    expect(request.followRedirects, isFalse);
    expect(request.headers.containsKey('Cookie'), isFalse);
    requested.add(request.url.path);
    if (request.url.toString() == _page) return http.Response(post, 200);
    final playlist = playlists[request.url.path];
    if (playlist != null) return http.Response(playlist, 200);
    await beforeTransfer?.call();
    return http.Response.bytes([0x47, 1, 2, 3], 200,
        headers: {'content-type': 'video/mp4'});
  }
}

void main() {
  late _Fixture fixture;
  setUp(() {
    fixture = _Fixture();
  });

  test('只有逐作品的下载入口生效，播放地址、外站、成人、缺标签与屏蔽内容均不可下载', () async {
    for (final item in [
      _item(mediaUrl: 'https://b23.tv/test'),
      _item(source: SourceId.hanime),
      _item(source: SourceId.hanimeBookmarks),
      _item(source: SourceId.bluesky),
      _item(tags: const []),
      _item(tags: const ['child']),
      _item(rating: ContentRating.adult),
    ]) {
      await expectLater(fixture.executor.videoOptions(item),
          throwsA(isA<DownloadTaskFailure>()));
    }
    expect(fixture.requested, isEmpty);
    await fixture.blocked.add('blocked');
    for (final post in [
      _post(links: '<a href="$_cdn/video.mp4">Play</a>'),
      _post(links: '<a download href="https://youtu.be/test.mp4">Download</a>'),
      _post(links: '<a download href="$_cdn/video.mp4" data-drm>Download</a>'),
      _post(rating: 'e'),
      _post(tags: 'child'),
      _post(tags: 'blocked'),
      _post(tags: ''),
      _post().replaceFirst('data-id="41"', 'data-id="42"'),
    ]) {
      fixture.post = post;
      await expectLater(fixture.executor.videoOptions(_item()),
          throwsA(isA<DownloadTaskFailure>()));
    }
    expect(fixture.requested.toSet(), {'/posts/41'});
  });

  group('队列与离线入库', () {
    late Directory directory;
    late SavedRepository repo;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('video_gate_');
      repo = SavedRepository(
          database: SavedDatabase(NativeDatabase.memory()),
          filesDirectory: Directory('${directory.path}/library')..createSync());
      fixture.repository = repo;
    });
    tearDown(() async {
      await repo.database.close();
      await directory.delete(recursive: true);
    });

    test('并发入队去重，丢弃播放和下载签名，恢复档位偏好并核实文件', () async {
      final file = File('${directory.path}/queue.json');
      final manager = DownloadManager(
          executor: fixture.executor, resolveFile: () async => file);
      addTearDown(manager.dispose);
      final pending = Completer<void>();
      fixture.beforeTransfer = () => pending.future;
      final tasks = await Future.wait([
        for (var i = 0; i < 2; i++)
          manager.enqueue(_item(), videoQuality: 'mp4:1280x720')
      ]);
      expect(tasks.first.id, tasks.last.id);
      expect(manager.tasks, hasLength(1));
      final complete = Completer<void>();
      manager.addListener(() {
        if (manager.completedCount == 1 && !complete.isCompleted) {
          complete.complete();
        }
      });
      pending.complete();
      await complete.future.timeout(const Duration(seconds: 5));
      await manager.setMaxConcurrent(1);
      final persisted = await file.readAsString();
      expect(persisted, isNot(contains('private')));
      expect(persisted, isNot(contains('playonly')));
      expect(persisted, isNot(contains('signature')));
      final restored = DownloadManager(resolveFile: () async => file);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.tasks.single.videoQuality, 'mp4:1280x720');
      expect(restored.preferredVideoQuality, 'mp4:1280x720');
      final row = (await repo.database.watchActive().first).single;
      expect(row.mediaUrl, restored.tasks.single.mediaUrl);
      expect(File(repo.filePathOf(row)).readAsBytesSync(), [0x47, 1, 2, 3]);
      expect(jsonDecode(row.tags), ['anime', 'sky']);
      expect(fixture.requested.where((p) => p.endsWith('.mp4')), ['/clip.mp4']);
    });

    test('禁用来源后直接调用和旧任务重试均不再发起请求', () async {
      await fixture.sources.update(const SourcesPreferences());
      await expectLater(fixture.executor.download(_task(), _control()),
          throwsA(isA<DownloadTaskFailure>()));
      final file = File('${directory.path}/queue.json');
      final oldTask = _task(quality: null)
          .copyWith(status: DownloadTaskStatus.failed)
          .toJson();
      expect(oldTask.containsKey('videoQuality'), isFalse);
      await file.writeAsString(jsonEncode({
        'version': 1,
        'tasks': [oldTask]
      }));
      final manager = DownloadManager(
          resolveFile: () async => file, executor: fixture.executor);
      addTearDown(manager.dispose);
      await manager.load();
      await manager.retry('t1');
      await manager.setMaxConcurrent(1);
      expect(manager.failedCount, 1);
      expect(fixture.requested, isEmpty);
      expect(await repo.database.watchActive().first, isEmpty);
    });

    test('下载完成时确认许可撤销或新增黑名单均销毁临时文件', () async {
      for (final change in [
        () async {
          fixture.post = _post(links: '');
        },
        () async {
          await fixture.blocked.add('sky');
        },
      ]) {
        fixture.post = _post();
        fixture.beforeTransfer = change;
        await expectLater(
            fixture.executor.download(_task(), _control()),
            throwsA(isA<DownloadTaskFailure>()));
        expect(await repo.database.watchActive().first, isEmpty);
        expect(repo.tempDirectory.listSync(), isEmpty);
      }
      expect(fixture.requested.where((p) => p.endsWith('.mp4')), hasLength(2));
    });

    test('传输中取消时即便已收到完整媒体也不会入库', () async {
      final control = _control();
      fixture.beforeTransfer = () async {
        control.cancel();
      };
      await expectLater(fixture.executor.download(_task(), control),
          throwsA(isA<Exception>()));
      expect(await repo.database.watchActive().first, isEmpty);
      expect(repo.tempDirectory.listSync(), isEmpty);
    });

    test('选中的 HLS 档位不会切到更高画质，删除档位后提示重选', () async {
      fixture.post = _post(links: _hls);
      final options = await fixture.executor.videoOptions(_item());
      expect(options.map((o) => o.quality), ['hls:640x360', 'hls:1280x720']);
      final task = _task(quality: 'hls:640x360');
      await fixture.executor.download(task, _control());
      expect(fixture.requested.where((p) => p.endsWith('.ts')), ['/low.ts']);
      fixture.playlists['/master.m3u8'] = _master.replaceFirst(
          '#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360\nlow.m3u8\n', '');
      await expectLater(
          fixture.executor.download(task, _control()),
          throwsA(isA<DownloadTaskFailure>()
              .having((e) => e.message, '提示', contains('重新选择'))));
      expect(fixture.requested.where((p) => p.endsWith('.ts')), ['/low.ts']);
    });

    test('清单中的直播、加密和禁用站分片均不列为可下载档位', () async {
      fixture.post = _post(links: _hls);
      for (final low in [
        '#EXTM3U\n#EXTINF:3,\nlow.ts\n',
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:3,\nlow.ts\n#EXT-X-ENDLIST',
        _vod('https://nico.ms/1.ts'),
      ]) {
        fixture.playlists['/low.m3u8'] = low;
        final options = await fixture.executor.videoOptions(_item());
        expect(options.single.quality, 'hls:1280x720');
      }
      expect(fixture.requested.where((p) => p.endsWith('.ts')), isEmpty);
    });
  });

  for (final compact in [false, true]) {
    testWidgets('下载入口按站方许可显隐，多档手动选，窄屏不溢出 compact=$compact', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 660));
      fixture = _Fixture();
      addTearDown(() => tester.binding.setSurfaceSize(null));
      fixture.post = _post(links: _hls);
      final manager = DownloadManager(executor: fixture.executor);
      addTearDown(manager.dispose);
      await tester.pumpWidget(MaterialApp(
          home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
        child: Scaffold(
            body: VideoDownloadAction(
                item: _item(), manager: manager, compact: compact)),
      )));
      await tester.pumpAndSettle();
      await tester.tap(compact ? find.byTooltip('下载视频') : find.text('下载视频'));
      await tester.pumpAndSettle();
      expect(find.text('640 × 360 · HLS'), findsOneWidget);
      expect(find.text('1280 × 720 · HLS'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(manager.tasks, isEmpty);
      await fixture.sources.update(const SourcesPreferences());
      await tester.pumpAndSettle();
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byTooltip('下载视频'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
