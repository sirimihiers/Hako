import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/video_downloader.dart';

import '../../support/plugin_save_fixture.dart';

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

const _mp4Header = [
  0,
  0,
  0,
  24,
  0x66,
  0x74,
  0x79,
  0x70,
  0x69,
  0x73,
  0x6f,
  0x6d,
  1,
  2,
  3,
  4,
  5,
  6,
  7,
  8,
];

const _danbooruPage = 'https://danbooru.donmai.us/posts/41';

String _danbooruPost({
  String tags = 'sky',
  String rating = 'g',
  String links =
      '<a download href="https://cdn.donmai.us/clip.mp4">Download</a>',
}) =>
    '''
<section class="image-container" data-id="41" data-width="1280" data-height="720"
 data-rating="$rating" data-tags="$tags"></section>
<li id="post-option-download">$links</li>
''';

DownloadTask _danbooruTask({
  String? quality = 'mp4:1280x720',
  String mediaUrl = 'https://cdn.donmai.us/clip.mp4',
}) =>
    DownloadTask(
      id: 'dt1',
      itemId: 'danbooru:41',
      mediaUrl: mediaUrl,
      pageUrl: _danbooruPage,
      kind: MediaKind.video,
      title: '长空',
      authorName: '画师',
      source: SourceId.danbooru,
      rating: ContentRating.general,
      tags: const ['anime'],
      status: DownloadTaskStatus.queued,
      createdAt: DateTime.utc(2026, 12, 13),
      updatedAt: DateTime.utc(2026, 12, 13),
      videoQuality: quality,
    );

const _masterPlaylist = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=1280x720
high.m3u8
''';

const _vodPlaylist = '''
#EXTM3U
#EXTINF:3.0,
seg.ts
#EXT-X-ENDLIST
''';

class _DanbooruFixture {
  _DanbooruFixture(this.repository) {
    executor = LibraryDownloadExecutor(
      repository: () async => repository,
      sourcesStore: sources,
      customBlockedTagsStore: blocked,
      client: MockClient.streaming((request, _) => _serve(request)),
    );
  }

  final SavedRepository repository;
  final sources = SourcesStore.memory(
    initial: const SourcesPreferences(enableDanbooru: true),
  );
  final blocked = CustomBlockedTagsStore.memory();
  late final LibraryDownloadExecutor executor;
  final requested = <String>[];
  final playlists = <String, String>{};
  final playlistSequences = <String, List<String>>{};
  String post = _danbooruPost();
  int? pageStatus;
  Object? pageError;
  int videoStatus = 200;
  String videoType = 'video/mp4';
  int? videoContentLength;
  List<int> videoBytes = const [0x47, 1, 2, 3];
  Object? transferError;
  Future<void> Function()? beforeTransfer;

  void dispose() {
    executor.close();
    sources.dispose();
    blocked.dispose();
  }

  Future<http.StreamedResponse> _serve(http.BaseRequest request) async {
    requested.add(request.url.toString());
    if (request.url.toString() == _danbooruPage) {
      final error = pageError;
      if (error != null) throw error;
      final status = pageStatus;
      if (status != null) {
        return http.StreamedResponse(const Stream.empty(), status);
      }
      return _streamed(http.Response(post, 200));
    }
    final sequence = playlistSequences[request.url.path];
    if (sequence != null && sequence.isNotEmpty) {
      final text = sequence.length > 1 ? sequence.removeAt(0) : sequence.first;
      return _streamed(http.Response(
        text,
        200,
        headers: {'content-type': 'application/vnd.apple.mpegurl'},
      ));
    }
    final playlist = playlists[request.url.path];
    if (playlist != null) {
      return _streamed(http.Response(
        playlist,
        200,
        headers: {'content-type': 'application/vnd.apple.mpegurl'},
      ));
    }
    await beforeTransfer?.call();
    final error = transferError;
    if (error != null) throw error;
    return http.StreamedResponse(
      Stream.value(videoBytes),
      videoStatus,
      contentLength: videoContentLength ?? videoBytes.length,
      headers: {'content-type': videoType},
    );
  }

  static http.StreamedResponse _streamed(http.Response response) {
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      contentLength: response.bodyBytes.length,
      headers: response.headers,
    );
  }
}

class _FakeAccess implements PluginWorkAccess {
  _FakeAccess({
    required this.workId,
    this.galleryPages = const ['page-1'],
    this.imageBytes,
  });

  @override
  final String workId;
  @override
  bool canSaveLocally = true;
  @override
  bool active = true;
  @override
  final List<String> detailTags = const [];
  final List<String> galleryPages;
  final String? imageUrl = 'https://image.example/original.png';
  Uint8List? imageBytes;
  final String mediaUrl = 'https://video.example/movie.mp4';
  Object? galleryError;
  Object? readError;
  Object? Function(int call)? verifyErrorFor;
  void Function(int call)? onVerify;
  void Function()? onGallery;
  void Function()? onRead;
  int verifyCalls = 0;
  http.Client? videoClient;

  @override
  bool get canBookmark => false;
  @override
  Object get cacheScope => Object();
  @override
  bool get hasGallery => true;
  @override
  String? originalImageUrl(String handle) =>
      galleryPages.contains(handle) ? imageUrl : null;
  @override
  String? get reusableMediaUrl => mediaUrl;
  @override
  String? get reusablePreviewUrl => null;

  @override
  Future<void> verifyVideoDownload() async {
    verifyCalls++;
    onVerify?.call(verifyCalls);
    final error = verifyErrorFor?.call(verifyCalls);
    if (error != null) throw error;
  }

  @override
  http.Client openVideoClient() {
    return videoClient ??
        MockClient((request) async => http.Response.bytes(
              _mp4Header,
              200,
              headers: {'content-type': 'video/mp4'},
            ));
  }

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) async {
    onGallery?.call();
    final error = galleryError;
    if (error != null) throw error;
    return galleryPages;
  }

  @override
  Future<Uint8List> readImage(
    String handle,
    bool Function() stillNeeded,
  ) async {
    onRead?.call();
    final error = readError;
    if (error != null) throw error;
    return imageBytes ?? samplePluginImage;
  }
}

FeedItem _pluginImageItem(_FakeAccess access) {
  return FeedItem(
    id: access.workId,
    source: SourceId.custom,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'hako-plugin-image:cover',
    pageUrl: 'https://image.example/works/42',
    authorName: '画师',
    tags: const ['sky'],
    publishedAt: DateTime.utc(2026, 12, 13),
    pluginAccess: access,
  );
}

FeedItem _pluginVideoItem(_FakeAccess access) {
  return FeedItem(
    id: access.workId,
    source: SourceId.custom,
    kind: MediaKind.video,
    rating: ContentRating.general,
    mediaUrl: access.mediaUrl,
    pageUrl: 'https://video.example/works/42',
    authorName: '画师',
    tags: const ['sky'],
    publishedAt: DateTime.utc(2026, 12, 13),
    pluginAccess: access,
  );
}

DownloadTask _pluginTask(
  FeedItem item, {
  String? quality,
}) =>
    DownloadTask(
      id: 'pt1',
      itemId: item.id,
      mediaUrl: item.mediaUrl,
      pageUrl: item.pageUrl,
      kind: item.kind,
      title: '插件作品',
      authorName: item.authorName,
      source: SourceId.custom,
      rating: ContentRating.general,
      tags: item.tags,
      status: DownloadTaskStatus.queued,
      createdAt: DateTime.utc(2026, 12, 13),
      updatedAt: DateTime.utc(2026, 12, 13),
      videoQuality: quality,
      pluginAccess: item.pluginAccess,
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

  DownloadTaskControl control() => DownloadTaskControl(onProgress: (_, __) {});

  Future<void> expectFailureKind(
    Future<Object?> Function() action,
    DownloadFailureKind kind,
  ) async {
    await expectLater(
      action(),
      throwsA(isA<DownloadTaskFailure>().having((e) => e.kind, 'kind', kind)),
    );
  }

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

  test('失败分类准确区分 policyBlocked、reconfirmRequired、sourceUnavailable 与 retryable',
      () async {
    final client = MockClient((request) async => http.Response('', 500));
    final fixture = PluginFixture();
    addTearDown(fixture.store.dispose);
    await fixture.install('image');
    final executor = LibraryDownloadExecutor(
      repository: () async => repository,
      sourcesStore: fixture.store,
      client: client,
    );
    DownloadTaskControl control() =>
        DownloadTaskControl(onProgress: (_, __) {});

    // 1. 黑名单 / 流媒体三站 / 仅在线播放 -> policyBlocked
    for (final blockedTask in [
      _task(
        mediaUrl: 'https://example.test/photo.png',
        pageUrl: 'https://example.test/post/1',
        tags: [ContentRules.blockedTags.first],
      ),
      _task(
        mediaUrl: 'https://www.youtube.com/watch?v=abc',
        pageUrl: 'https://www.youtube.com/watch?v=abc',
      ),
      DownloadTask(
        id: 'h1',
        itemId: 'hanime:1',
        mediaUrl: 'https://example.test/h.mp4',
        pageUrl: 'https://hanime1.me/watch?v=1',
        kind: MediaKind.video,
        title: 'H',
        authorName: 'A',
        source: SourceId.hanime,
        rating: ContentRating.general,
        tags: const ['anime'],
        status: DownloadTaskStatus.queued,
        createdAt: DateTime.utc(2026, 12, 13),
        updatedAt: DateTime.utc(2026, 12, 13),
      ),
    ]) {
      await expectLater(
        executor.download(blockedTask, control()),
        throwsA(isA<DownloadTaskFailure>()
            .having((e) => e.kind, 'kind', DownloadFailureKind.policyBlocked)),
      );
    }

    // 2. 插件已启用但任务无实时授权 -> reconfirmRequired
    final pluginTask = DownloadTask(
      id: 'p1',
      itemId: 'plugin:org.example.image:image.example:NDI',
      mediaUrl: 'https://image.example/original.png',
      pageUrl: 'https://image.example/works/42',
      kind: MediaKind.image,
      title: '插件图',
      authorName: '画师',
      source: SourceId.custom,
      rating: ContentRating.general,
      tags: const ['sky'],
      status: DownloadTaskStatus.queued,
      createdAt: DateTime.utc(2026, 12, 13),
      updatedAt: DateTime.utc(2026, 12, 13),
    );
    await expectLater(
      executor.download(pluginTask, control()),
      throwsA(isA<DownloadTaskFailure>().having(
          (e) => e.kind, 'kind', DownloadFailureKind.reconfirmRequired)),
    );

    // 3. 插件停用 / Danbooru 视频来源停用 -> sourceUnavailable
    await fixture.store.enablePlugin('org.example.image', false);
    await expectLater(
      executor.download(pluginTask, control()),
      throwsA(isA<DownloadTaskFailure>().having(
          (e) => e.kind, 'kind', DownloadFailureKind.sourceUnavailable)),
    );
    final danbooruDisabled = SourcesStore.memory(
      initial: const SourcesPreferences(enableDanbooru: false),
    );
    addTearDown(danbooruDisabled.dispose);
    final videoExecutor = LibraryDownloadExecutor(
      repository: () async => repository,
      sourcesStore: danbooruDisabled,
      client: client,
    );
    await expectLater(
      videoExecutor.download(
        DownloadTask(
          id: 'v1',
          itemId: 'danbooru:1',
          mediaUrl: 'https://cdn.donmai.us/original/1.mp4',
          pageUrl: 'https://danbooru.donmai.us/posts/1',
          kind: MediaKind.video,
          title: '视频',
          authorName: '画师',
          source: SourceId.danbooru,
          rating: ContentRating.general,
          tags: const ['animated'],
          status: DownloadTaskStatus.queued,
          createdAt: DateTime.utc(2026, 12, 13),
          updatedAt: DateTime.utc(2026, 12, 13),
          videoQuality: 'mp4:original',
        ),
        control(),
      ),
      throwsA(isA<DownloadTaskFailure>().having(
          (e) => e.kind, 'kind', DownloadFailureKind.sourceUnavailable)),
    );

    // 4. 临时服务端 500 错误 -> retryable
    await expectLater(
      executor.download(
        _task(
          mediaUrl: 'https://example.test/retry.png',
          pageUrl: 'https://example.test/post/retry',
        ),
        control(),
      ),
      throwsA(isA<DownloadTaskFailure>()
          .having((e) => e.kind, 'kind', DownloadFailureKind.retryable)),
    );
    client.close();
  });

  group('许可核验阶段结构化分类', () {
    test('图片 HTTP 状态、格式、超限与网络错误分类', () async {
      final client = MockClient.streaming((request, _) async {
        switch (request.url.path) {
          case '/401.png':
            return http.StreamedResponse(const Stream.empty(), 401);
          case '/403.png':
            return http.StreamedResponse(const Stream.empty(), 403);
          case '/404.png':
            return http.StreamedResponse(const Stream.empty(), 404);
          case '/410.png':
            return http.StreamedResponse(const Stream.empty(), 410);
          case '/500.png':
            return http.StreamedResponse(const Stream.empty(), 500);
          case '/429.png':
            return http.StreamedResponse(const Stream.empty(), 429);
          case '/html.png':
            return http.StreamedResponse(
              Stream.value(utf8.encode('<html>')),
              200,
              headers: {'content-type': 'text/html'},
            );
          case '/huge.png':
            return http.StreamedResponse(
              const Stream.empty(),
              200,
              contentLength: FeedImageSaver.maxBytes + 1,
              headers: {'content-type': 'image/png'},
            );
          case '/timeout.png':
            throw TimeoutException('x');
          case '/network.png':
            throw http.ClientException('x');
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        client: client,
      );
      addTearDown(executor.close);

      final cases = <(String, DownloadFailureKind)>[
        ('/401.png', DownloadFailureKind.reconfirmRequired),
        ('/403.png', DownloadFailureKind.reconfirmRequired),
        ('/404.png', DownloadFailureKind.reconfirmRequired),
        ('/410.png', DownloadFailureKind.reconfirmRequired),
        ('/500.png', DownloadFailureKind.retryable),
        ('/429.png', DownloadFailureKind.retryable),
        ('/html.png', DownloadFailureKind.reconfirmRequired),
        ('/huge.png', DownloadFailureKind.policyBlocked),
        ('/timeout.png', DownloadFailureKind.retryable),
        ('/network.png', DownloadFailureKind.retryable),
      ];
      for (final (path, kind) in cases) {
        await expectFailureKind(
          () => executor.download(
            _task(
              mediaUrl: 'https://example.test$path',
              pageUrl: 'https://example.test/post/1',
            ),
            control(),
          ),
          kind,
        );
      }
      expect(await repository.database.watchActive().first, isEmpty);
    });

    test('视频许可核验按页面状态、内容拒绝、超时与档位缺失分类', () async {
      final fixture = _DanbooruFixture(repository);
      addTearDown(fixture.dispose);

      for (final (status, kind) in <(int, DownloadFailureKind)>[
        (401, DownloadFailureKind.reconfirmRequired),
        (403, DownloadFailureKind.reconfirmRequired),
        (404, DownloadFailureKind.reconfirmRequired),
        (410, DownloadFailureKind.reconfirmRequired),
        (500, DownloadFailureKind.retryable),
        (429, DownloadFailureKind.retryable),
        (503, DownloadFailureKind.retryable),
      ]) {
        fixture.pageStatus = status;
        await expectFailureKind(
          () => fixture.executor.download(_danbooruTask(), control()),
          kind,
        );
      }
      fixture.pageStatus = null;

      for (final (error, kind) in <(Object, DownloadFailureKind)>[
        (TimeoutException('x'), DownloadFailureKind.retryable),
        (http.ClientException('x'), DownloadFailureKind.retryable),
      ]) {
        fixture.pageError = error;
        await expectFailureKind(
          () => fixture.executor.download(_danbooruTask(), control()),
          kind,
        );
      }
      fixture.pageError = null;

      for (final post in [
        _danbooruPost(rating: 'e'),
        _danbooruPost(tags: 'child'),
        _danbooruPost(
          links: '<a href="https://cdn.donmai.us/clip.mp4">Play</a>',
        ),
        _danbooruPost().replaceFirst('data-id="41"', 'data-id="42"'),
      ]) {
        fixture.post = post;
        await expectFailureKind(
          () => fixture.executor.download(_danbooruTask(), control()),
          DownloadFailureKind.policyBlocked,
        );
      }
      fixture.post = _danbooruPost();
      await expectFailureKind(
        () => fixture.executor.download(
          _danbooruTask(quality: 'mp4:999x999'),
          control(),
        ),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(await repository.database.watchActive().first, isEmpty);
    });

    test('插件视频详情核验错误按结构化原因分类，撤销授权优先 policyBlocked', () async {
      final client = MockClient((request) async => fail('不应下载视频'));
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        client: client,
      );
      addTearDown(executor.close);

      for (final (kind, expected) in <(FeedFailureKind, DownloadFailureKind)>[
        (FeedFailureKind.timeout, DownloadFailureKind.retryable),
        (FeedFailureKind.network, DownloadFailureKind.retryable),
        (FeedFailureKind.rateLimited, DownloadFailureKind.retryable),
        (FeedFailureKind.serverError, DownloadFailureKind.retryable),
        (FeedFailureKind.parseError, DownloadFailureKind.reconfirmRequired),
      ]) {
        final access = _FakeAccess(
          workId: 'plugin:org.example.video:video.example:42',
        )..verifyErrorFor = (call) =>
            call == 1 ? FeedSourceException('详情核验失败', failureKind: kind) : null;
        final item = _pluginVideoItem(access);
        await expectFailureKind(
          () => executor.download(
            _pluginTask(item, quality: 'mp4:original'),
            control(),
          ),
          expected,
        );
      }

      final revoked =
          _FakeAccess(workId: 'plugin:org.example.video:video.example:42');
      revoked.onVerify = (call) {
        if (call == 1) revoked.canSaveLocally = false;
      };
      revoked.verifyErrorFor = (call) => call == 1
          ? FeedSourceException(
              '详情身份或内容规则复核失败。',
              failureKind: FeedFailureKind.parseError,
            )
          : null;
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginVideoItem(revoked), quality: 'mp4:original'),
          control(),
        ),
        DownloadFailureKind.policyBlocked,
      );
      expect(await repository.database.watchActive().first, isEmpty);
    });

    test('插件图片许可核验与读取错误按结构化原因分类', () async {
      final client = MockClient((request) async => fail('不应使用普通客户端'));
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        client: client,
      );
      addTearDown(executor.close);

      for (final (kind, expected) in <(FeedFailureKind, DownloadFailureKind)>[
        (FeedFailureKind.timeout, DownloadFailureKind.retryable),
        (FeedFailureKind.network, DownloadFailureKind.retryable),
        (FeedFailureKind.rateLimited, DownloadFailureKind.retryable),
        (FeedFailureKind.serverError, DownloadFailureKind.retryable),
        (FeedFailureKind.parseError, DownloadFailureKind.reconfirmRequired),
      ]) {
        final access = _FakeAccess(
          workId: 'plugin:org.example.image:image.example:42',
        )..galleryError = FeedSourceException('插件来源失败', failureKind: kind);
        await expectFailureKind(
          () => executor.download(
            _pluginTask(_pluginImageItem(access)),
            control(),
          ),
          expected,
        );
      }

      final readAccess = _FakeAccess(
        workId: 'plugin:org.example.image:image.example:42',
      )..readError = FeedSourceException(
          '插件读取超时',
          failureKind: FeedFailureKind.timeout,
        );
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginImageItem(readAccess)),
          control(),
        ),
        DownloadFailureKind.retryable,
      );

      final unavailable = _FakeAccess(
        workId: 'plugin:org.example.image:image.example:42',
        galleryPages: const [],
      );
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginImageItem(unavailable)),
          control(),
        ),
        DownloadFailureKind.sourceUnavailable,
      );

      final badFormat = _FakeAccess(
        workId: 'plugin:org.example.image:image.example:42',
        imageBytes: Uint8List.fromList([1, 2, 3]),
      );
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginImageItem(badFormat)),
          control(),
        ),
        DownloadFailureKind.reconfirmRequired,
      );

      final revoked =
          _FakeAccess(workId: 'plugin:org.example.image:image.example:42');
      revoked.onGallery = () => revoked.canSaveLocally = false;
      revoked.galleryError = FeedSourceException(
        '详情身份或内容规则复核失败。',
        failureKind: FeedFailureKind.parseError,
      );
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginImageItem(revoked)),
          control(),
        ),
        DownloadFailureKind.policyBlocked,
      );
      expect(await repository.database.watchActive().first, isEmpty);
    });
  });

  group('文件传输阶段结构化分类', () {
    test('视频传输按状态、格式、超限、网络与档位变化分类', () async {
      final fixture = _DanbooruFixture(repository);
      addTearDown(fixture.dispose);

      for (final (status, kind) in <(int, DownloadFailureKind)>[
        (401, DownloadFailureKind.reconfirmRequired),
        (403, DownloadFailureKind.reconfirmRequired),
        (404, DownloadFailureKind.reconfirmRequired),
        (410, DownloadFailureKind.reconfirmRequired),
        (429, DownloadFailureKind.retryable),
        (500, DownloadFailureKind.retryable),
      ]) {
        fixture.videoStatus = status;
        await expectFailureKind(
          () => fixture.executor.download(_danbooruTask(), control()),
          kind,
        );
      }
      fixture.videoStatus = 200;

      fixture.videoType = 'text/html';
      await expectFailureKind(
        () => fixture.executor.download(_danbooruTask(), control()),
        DownloadFailureKind.reconfirmRequired,
      );
      fixture.videoType = 'video/mp4';

      for (final (error, kind) in <(Object, DownloadFailureKind)>[
        (TimeoutException('x'), DownloadFailureKind.retryable),
        (http.ClientException('x'), DownloadFailureKind.retryable),
      ]) {
        fixture.transferError = error;
        await expectFailureKind(
          () => fixture.executor.download(_danbooruTask(), control()),
          kind,
        );
      }
      fixture.transferError = null;

      fixture.videoContentLength = maxVideoBytes + 1;
      await expectFailureKind(
        () => fixture.executor.download(_danbooruTask(), control()),
        DownloadFailureKind.policyBlocked,
      );
      fixture.videoContentLength = null;

      // 选中 HLS 档位后服务器改为返回主清单：原档位不可用。
      fixture.post = _danbooruPost(
        links:
            '<a download href="https://cdn.donmai.us/master.m3u8">Download</a>',
      );
      fixture.playlists
        ..['/master.m3u8'] = _masterPlaylist
        ..['/low.m3u8'] = _vodPlaylist;
      fixture.playlistSequences['/high.m3u8'] = [_vodPlaylist, _masterPlaylist];
      await expectFailureKind(
        () => fixture.executor.download(
          _danbooruTask(quality: 'hls:1280x720'),
          control(),
        ),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(await repository.database.watchActive().first, isEmpty);
    });

    test('插件视频传输错误与传输后复核撤销授权分类', () async {
      final client = MockClient((request) async => fail('不应使用普通客户端'));
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        client: client,
      );
      addTearDown(executor.close);

      Future<http.Client> videoClient({
        int status = 200,
        String contentType = 'video/mp4',
        List<int> bytes = _mp4Header,
      }) async {
        return MockClient((request) async => http.Response.bytes(
              bytes,
              status,
              headers: {'content-type': contentType},
            ));
      }

      final cases = <(http.Client, DownloadFailureKind)>[
        (await videoClient(status: 404), DownloadFailureKind.reconfirmRequired),
        (await videoClient(status: 403), DownloadFailureKind.reconfirmRequired),
        (await videoClient(status: 500), DownloadFailureKind.retryable),
        (await videoClient(status: 429), DownloadFailureKind.retryable),
        (
          await videoClient(contentType: 'text/html'),
          DownloadFailureKind.reconfirmRequired
        ),
        (
          await videoClient(bytes: List.filled(20, 1)),
          DownloadFailureKind.reconfirmRequired
        ),
        (
          MockClient.streaming(
            (request, _) async => http.StreamedResponse(
              const Stream.empty(),
              200,
              contentLength: maxVideoBytes + 1,
              headers: {'content-type': 'video/mp4'},
            ),
          ),
          DownloadFailureKind.policyBlocked,
        ),
        (
          MockClient.streaming(
            (request, _) =>
                Future<http.StreamedResponse>.error(TimeoutException('x')),
          ),
          DownloadFailureKind.retryable,
        ),
        (
          MockClient.streaming(
            (request, _) =>
                Future<http.StreamedResponse>.error(http.ClientException('x')),
          ),
          DownloadFailureKind.retryable,
        ),
      ];
      for (final (video, kind) in cases) {
        addTearDown(video.close);
        final access = _FakeAccess(
          workId: 'plugin:org.example.video:video.example:42',
        )..videoClient = video;
        final item = _pluginVideoItem(access);
        await expectFailureKind(
          () => executor.download(
            _pluginTask(item, quality: 'mp4:original'),
            control(),
          ),
          kind,
        );
      }

      // 传输完成后的复核发现禁用内容并撤销授权。
      final revoked =
          _FakeAccess(workId: 'plugin:org.example.video:video.example:42')
            ..videoClient = await videoClient();
      revoked.onVerify = (call) {
        if (call == 2) revoked.canSaveLocally = false;
      };
      revoked.verifyErrorFor = (call) => call == 2
          ? FeedSourceException(
              '详情身份或内容规则复核失败。',
              failureKind: FeedFailureKind.parseError,
            )
          : null;
      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginVideoItem(revoked), quality: 'mp4:original'),
          control(),
        ),
        DownloadFailureKind.policyBlocked,
      );
      expect(await repository.database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
    });
  });

  group('落盘复核阶段结构化分类', () {
    test('图片下载期间新增屏蔽标签时归为 policyBlocked', () async {
      final blocked = CustomBlockedTagsStore.memory();
      addTearDown(blocked.dispose);
      final client = MockClient((request) async {
        await blocked.add('sky');
        return http.Response.bytes(
          Uint8List.fromList([1, 2, 3]),
          200,
          headers: {'content-type': 'image/png'},
        );
      });
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        customBlockedTagsStore: blocked,
        client: client,
      );
      addTearDown(executor.close);

      await expectFailureKind(
        () => executor.download(
          _task(
            mediaUrl: 'https://example.test/late.png',
            pageUrl: 'https://example.test/post/1',
            tags: const ['sky'],
          ),
          control(),
        ),
        DownloadFailureKind.policyBlocked,
      );
      expect(await repository.database.watchActive().first, isEmpty);
    });

    test('视频传输期间新增屏蔽标签时归为 policyBlocked', () async {
      final blocked = CustomBlockedTagsStore.memory();
      addTearDown(blocked.dispose);
      final access = _FakeAccess(
        workId: 'plugin:org.example.video:video.example:42',
      )..videoClient = MockClient((request) async {
          await blocked.add('sky');
          return http.Response.bytes(
            _mp4Header,
            200,
            headers: {'content-type': 'video/mp4'},
          );
        });
      final client = MockClient((request) async => fail('不应使用普通客户端'));
      addTearDown(client.close);
      final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        customBlockedTagsStore: blocked,
        client: client,
      );
      addTearDown(executor.close);

      await expectFailureKind(
        () => executor.download(
          _pluginTask(_pluginVideoItem(access), quality: 'mp4:original'),
          control(),
        ),
        DownloadFailureKind.policyBlocked,
      );
      expect(await repository.database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
    });

    test('视频落盘前复核发现作品文件已变化时要求重新确认', () async {
      final fixture = _DanbooruFixture(repository);
      addTearDown(fixture.dispose);
      var transferred = false;
      fixture.beforeTransfer = () async {
        if (!transferred) {
          transferred = true;
          fixture.post = _danbooruPost(
            links:
                '<a download href="https://cdn.donmai.us/other.mp4">Download</a>',
          );
        }
      };

      await expectFailureKind(
        () => fixture.executor.download(_danbooruTask(), control()),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(await repository.database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
    });

    test('HLS 初次核验通过但落盘前复核变为不支持格式时归为 reconfirmRequired', () async {
      final fixture = _DanbooruFixture(repository);
      addTearDown(fixture.dispose);
      fixture.post = _danbooruPost(
        links: '<a download href="https://cdn.donmai.us/low.m3u8">Download</a>',
      );
      fixture.playlistSequences['/low.m3u8'] = [
        _vodPlaylist,
        _vodPlaylist,
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:3.0,\nseg.ts\n#EXT-X-ENDLIST',
      ];
      fixture.videoType = 'video/mp2t';

      await expectFailureKind(
        () => fixture.executor.download(
          _danbooruTask(
            quality: 'hls:1280x720',
            mediaUrl: 'https://cdn.donmai.us/low.m3u8',
          ),
          control(),
        ),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(await repository.database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
    });

    test('HLS 主清单唯一子档位在落盘复核时变为加密格式归为 reconfirmRequired', () async {
      final fixture = _DanbooruFixture(repository);
      addTearDown(fixture.dispose);
      fixture.post = _danbooruPost(
        links:
            '<a download href="https://cdn.donmai.us/master.m3u8">Download</a>',
      );
      fixture.playlists['/master.m3u8'] = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
''';
      fixture.playlistSequences['/low.m3u8'] = [
        _vodPlaylist,
        _vodPlaylist,
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:3.0,\nseg.ts\n#EXT-X-ENDLIST',
      ];
      fixture.videoType = 'video/mp2t';

      await expectFailureKind(
        () => fixture.executor.download(
          _danbooruTask(
            quality: 'hls:640x360',
            mediaUrl: 'https://cdn.donmai.us/low.m3u8',
          ),
          control(),
        ),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(await repository.database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
    });

    test('HLS 主清单混合失败（加密与禁用站分片双顺序）策略拒绝优先于格式变化', () async {
      const encrypted =
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:3.0,\nseg.ts\n#EXT-X-ENDLIST';
      const forbidden =
          '#EXTM3U\n#EXTINF:3.0,\nhttps://nico.ms/seg.ts\n#EXT-X-ENDLIST';
      for (final (firstVariant, secondVariant) in [
        (encrypted, forbidden),
        (forbidden, encrypted),
      ]) {
        final fixture = _DanbooruFixture(repository);
        addTearDown(fixture.dispose);
        fixture.post = _danbooruPost(
          links:
              '<a download href="https://cdn.donmai.us/master.m3u8">Download</a>',
        );
        fixture.playlists['/master.m3u8'] = _masterPlaylist;
        fixture.playlistSequences['/low.m3u8'] = [
          _vodPlaylist,
          _vodPlaylist,
          firstVariant,
        ];
        fixture.playlistSequences['/high.m3u8'] = [
          _vodPlaylist,
          secondVariant,
        ];
        fixture.videoType = 'video/mp2t';

        await expectFailureKind(
          () => fixture.executor.download(
            _danbooruTask(
              quality: 'hls:640x360',
              mediaUrl: 'https://cdn.donmai.us/low.m3u8',
            ),
            control(),
          ),
          DownloadFailureKind.policyBlocked,
        );
        expect(await repository.database.watchActive().first, isEmpty);
        expect(repository.filesDirectory.listSync(), isEmpty);
      }
    });

    test('HLS 主清单含无分辨率禁用域档位与加密档位（双顺序）仍优先归为 policyBlocked', () async {
      const encrypted =
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:3.0,\nseg.ts\n#EXT-X-ENDLIST';
      const encryptedFirst = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900
https://nico.ms/high.m3u8
''';
      const forbiddenFirst = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900
https://nico.ms/high.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
''';
      for (final recheckMaster in [encryptedFirst, forbiddenFirst]) {
        final fixture = _DanbooruFixture(repository);
        addTearDown(fixture.dispose);
        fixture.post = _danbooruPost(
          links:
              '<a download href="https://cdn.donmai.us/master.m3u8">Download</a>',
        );
        fixture.playlistSequences['/master.m3u8'] = [
          '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=640x360
low.m3u8
''',
          recheckMaster,
        ];
        fixture.playlistSequences['/low.m3u8'] = [
          _vodPlaylist,
          _vodPlaylist,
          encrypted,
        ];
        fixture.videoType = 'video/mp2t';

        await expectFailureKind(
          () => fixture.executor.download(
            _danbooruTask(
              quality: 'hls:640x360',
              mediaUrl: 'https://cdn.donmai.us/low.m3u8',
            ),
            control(),
          ),
          DownloadFailureKind.policyBlocked,
        );
        expect(await repository.database.watchActive().first, isEmpty);
        expect(repository.filesDirectory.listSync(), isEmpty);
      }
    });

    test('视频许可核验遇到非 200 挂起流或超限正文时快速终止不挂起', () async {
      var cancelledNon200 = false;
      final non200Client = MockClient.streaming((request, _) async {
        final controller = StreamController<List<int>>(
          onCancel: () {
            cancelledNon200 = true;
          },
        );
        return http.StreamedResponse(controller.stream, 403);
      });
      addTearDown(non200Client.close);
      final sources = SourcesStore.memory(
        initial: const SourcesPreferences(enableDanbooru: true),
      );
      addTearDown(sources.dispose);
      final non200Executor = LibraryDownloadExecutor(
        repository: () async => repository,
        sourcesStore: sources,
        client: non200Client,
      );
      addTearDown(non200Executor.close);

      await expectFailureKind(
        () => non200Executor.download(_danbooruTask(), control()),
        DownloadFailureKind.reconfirmRequired,
      );
      expect(cancelledNon200, isTrue);

      var cancelledTooLarge = false;
      final tooLargeClient = MockClient.streaming((request, _) async {
        final controller = StreamController<List<int>>(
          onCancel: () {
            cancelledTooLarge = true;
          },
        );
        return http.StreamedResponse(
          controller.stream,
          200,
          contentLength: 3 * 1024 * 1024,
        );
      });
      addTearDown(tooLargeClient.close);
      final tooLargeExecutor = LibraryDownloadExecutor(
        repository: () async => repository,
        sourcesStore: sources,
        client: tooLargeClient,
      );
      addTearDown(tooLargeExecutor.close);

      await expectFailureKind(
        () => tooLargeExecutor.download(_danbooruTask(), control()),
        DownloadFailureKind.policyBlocked,
      );
      expect(cancelledTooLarge, isTrue);
    });
  });
}
