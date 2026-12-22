import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/video_download_exception.dart';
import 'package:hako/features/video/video_saver.dart';
import 'package:hako/shared/media_headers.dart';

const _playlistUrl = 'https://video.example.test/v/playlist.m3u8';
const _mp4Url = 'https://video.example.test/v/clip.mp4';
const _thumbUrl = 'https://video.example.test/v/thumb.jpg';

final _seg0 = [0x47, ...List.filled(49, 1)];
final _seg1 = [0x47, ...List.filled(29, 2)];
final _mp4 = List<int>.generate(500, (i) => i % 253);
final _thumb = [0xff, 0xd8, 0xff, 0xe0, 1, 2, 3];

const _mediaText = '''
#EXTM3U
#EXTINF:6.0,
seg0.ts
#EXTINF:4.0,
seg1.ts
#EXT-X-ENDLIST
''';

FeedItem _video({
  String mediaUrl = _playlistUrl,
  String? thumbnailUrl = _thumbUrl,
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['anime'],
  MediaKind kind = MediaKind.video,
  SourceId source = SourceId.bluesky,
  String pageUrl = 'https://bsky.app/profile/artist/post/1',
}) {
  return FeedItem(
    id: 'bluesky:$mediaUrl',
    source: source,
    kind: kind,
    rating: rating,
    mediaUrl: mediaUrl,
    thumbnailUrl: thumbnailUrl,
    pageUrl: pageUrl,
    authorName: '画师甲',
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 9),
    width: 1080,
    height: 1620,
  );
}

final _pluginMp4 = [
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
  ...List.filled(20, 1),
];

class _FakeVideoAccess implements PluginWorkAccess {
  _FakeVideoAccess();

  @override
  final String workId = 'plugin:org.example.video:video.example:42';
  @override
  bool canSaveLocally = true;
  @override
  bool active = true;
  @override
  final List<String> detailTags = const [];
  http.Client? videoClient;
  Object? Function(int call)? verifyError;
  void Function(int call)? onVerify;
  int verifyCalls = 0;

  @override
  bool get canBookmark => false;
  @override
  Object get cacheScope => Object();
  @override
  bool get hasGallery => false;
  @override
  String? originalImageUrl(String handle) => null;
  @override
  String? get reusableMediaUrl => 'https://video.example/movie.mp4';
  @override
  String? get reusablePreviewUrl => null;

  @override
  Future<void> verifyVideoDownload() async {
    verifyCalls++;
    onVerify?.call(verifyCalls);
    final error = verifyError?.call(verifyCalls);
    if (error != null) throw error;
  }

  @override
  http.Client openVideoClient() {
    return videoClient ??
        MockClient((request) async => http.Response.bytes(
              _pluginMp4,
              200,
              headers: {'content-type': 'video/mp4'},
            ));
  }

  @override
  Future<Uint8List> readImage(
          String handle, bool Function() stillNeeded) async =>
      Uint8List(0);

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) async => const [];
}

FeedItem _pluginVideo(PluginWorkAccess access) {
  return FeedItem(
    id: 'plugin:org.example.video:video.example:42',
    source: SourceId.custom,
    kind: MediaKind.video,
    rating: ContentRating.general,
    mediaUrl: 'https://video.example/movie.mp4',
    pageUrl: 'https://video.example/works/42',
    authorName: '画师甲',
    tags: const ['anime'],
    publishedAt: DateTime.utc(2026, 12, 9),
    pluginAccess: access,
  );
}

void main() {
  late Directory tempDir;
  late SavedDatabase database;
  late SavedRepository repository;
  late List<String> requested;
  late Map<String, http.Response> routes;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('video_saver_test_');
    final filesDir = Directory(p.join(tempDir.path, 'saved_files'))
      ..createSync(recursive: true);
    database = SavedDatabase(NativeDatabase.memory());
    repository = SavedRepository(database: database, filesDirectory: filesDir);
    requested = [];
    routes = {
      '/v/playlist.m3u8': http.Response(
        _mediaText,
        200,
        headers: {'content-type': 'application/vnd.apple.mpegurl'},
      ),
      '/v/seg0.ts': http.Response.bytes(_seg0, 200),
      '/v/seg1.ts': http.Response.bytes(_seg1, 200),
      '/v/clip.mp4': http.Response.bytes(
        _mp4,
        200,
        headers: {'content-type': 'video/mp4'},
      ),
      '/v/thumb.jpg': http.Response.bytes(
        _thumb,
        200,
        headers: {'content-type': 'image/jpeg'},
      ),
    };
  });

  tearDown(() async {
    await database.close();
    await tempDir.delete(recursive: true);
  });

  VideoSaver saver() {
    final client = MockClient((request) async {
      requested.add(request.url.toString());
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    return VideoSaver(repository: repository, client: client);
  }

  List<FileSystemEntity> savedFiles() =>
      Directory(p.join(tempDir.path, 'saved_files')).listSync();

  /// 下载用的临时目录里没有残留文件。
  void expectNoTempFiles() {
    final dir = repository.tempDirectory;
    expect(dir.existsSync() ? dir.listSync() : <FileSystemEntity>[], isEmpty);
  }

  test('保存 HLS 视频：分片拼成一个文件，写入记录，缩略图存在旁边', () async {
    final outcome = await saver().save(_video());

    expect(outcome, SaveOutcome.saved);
    final rows = await database.watchActive().first;
    final row = rows.single;
    expect(row.kind, 'video');
    expect(row.mediaUrl, _playlistUrl);
    expect(row.authorName, '画师甲');
    expect(row.source, 'bluesky');
    expect(row.rating, 'general');
    expect(row.width, 1080);
    expect(row.height, 1620);
    expect(jsonDecode(row.tags), ['anime']);

    final expected = [..._seg0, ..._seg1];
    expect(row.sha256, sha256.convert(expected).toString());
    expect(File(repository.filePathOf(row)).readAsBytesSync(), expected);
    expect(File(repository.thumbnailPathOf(row)).readAsBytesSync(), _thumb);
    expectNoTempFiles();
  });

  test('保存直链 mp4 视频', () async {
    final outcome = await saver().save(_video(mediaUrl: _mp4Url));

    expect(outcome, SaveOutcome.saved);
    final row = (await database.watchActive().first).single;
    expect(row.sha256, sha256.convert(_mp4).toString());
    expect(File(repository.filePathOf(row)).readAsBytesSync(), _mp4);
    expectNoTempFiles();
  });

  test('视频命中自定义标签时，保存前拦截且不会下载', () async {
    final rules = CustomBlockedTagsStore.memory(initial: [' #Anime ']);
    addTearDown(rules.dispose);
    final client = MockClient((request) async {
      fail('保存门禁不应发出 HTTP 请求');
    });
    addTearDown(client.close);
    final restricted = VideoSaver(
      repository: repository,
      client: client,
      customBlockedTagsStore: rules,
    );

    await expectLater(
        restricted.save(_video(mediaUrl: _mp4Url)),
        throwsA(isA<VideoDownloadException>().having(
          (e) => e.reason,
          'reason',
          VideoDownloadFailureReason.policyBlocked,
        )));
    expect(await database.watchActive().first, isEmpty);
    expectNoTempFiles();
  });

  test('下载期间新增屏蔽标签时，已有临时视频也不能落盘', () async {
    final rules = CustomBlockedTagsStore.memory();
    addTearDown(rules.dispose);
    final client = MockClient((request) async {
      requested.add(request.url.path);
      if (request.url.path == '/v/thumb.jpg') await rules.add('anime');
      return routes[request.url.path]!;
    });
    addTearDown(client.close);
    final restricted = VideoSaver(
      repository: repository,
      client: client,
      customBlockedTagsStore: rules,
    );

    await expectLater(restricted.save(_video(mediaUrl: _mp4Url)),
        throwsA(isA<VideoDownloadException>()));
    expect(requested, ['/v/clip.mp4', '/v/thumb.jpg']);
    expect(await database.watchActive().first, isEmpty);
    expect(savedFiles(), isEmpty);
    expectNoTempFiles();
  });

  test('网络连接异常不会将签名地址传给可显示的错误', () async {
    final client = MockClient((request) async {
      throw http.ClientException('Could not connect to ${request.url}');
    });
    addTearDown(client.close);
    final failing = VideoSaver(repository: repository, client: client);

    await expectLater(
      failing.save(_video(mediaUrl: '$_mp4Url?token=signed-value')),
      throwsA(isA<VideoDownloadException>().having(
        (error) => error.message,
        '提示',
        '连接失败，请检查网络后重试。',
      )),
    );
    expectNoTempFiles();
  });

  test('地址已经保存过时直接返回，不再下载', () async {
    await saver().save(_video());
    requested.clear();

    final outcome = await saver().save(_video());

    expect(outcome, SaveOutcome.alreadySaved);
    expect(requested, isEmpty);
    expect(await database.watchActive().first, hasLength(1));
  });

  test('内容相同但地址不同时，不重复保存，并删除刚下载的临时文件', () async {
    await saver().save(_video(mediaUrl: _mp4Url));
    // 另一个地址，同样的内容。
    routes['/v/copy.mp4'] = routes['/v/clip.mp4']!;

    final outcome = await saver().save(
      _video(mediaUrl: 'https://video.example.test/v/copy.mp4'),
    );

    expect(outcome, SaveOutcome.alreadySaved);
    expect(await database.watchActive().first, hasLength(1));
    // 收藏目录里只有第一次保存的视频和它的缩略图。
    expect(savedFiles(), hasLength(2));
    expectNoTempFiles();
  });

  test('缩略图取不到时，视频照常保存，只是没有缩略图', () async {
    routes.remove('/v/thumb.jpg');

    final outcome = await saver().save(_video());

    expect(outcome, SaveOutcome.saved);
    final row = (await database.watchActive().first).single;
    expect(File(repository.filePathOf(row)).existsSync(), isTrue);
    expect(File(repository.thumbnailPathOf(row)).existsSync(), isFalse);
  });

  test('缩略图不是图片时不保存缩略图', () async {
    routes['/v/thumb.jpg'] = http.Response(
      '<html>',
      200,
      headers: {'content-type': 'text/html'},
    );

    await saver().save(_video());

    final row = (await database.watchActive().first).single;
    expect(File(repository.thumbnailPathOf(row)).existsSync(), isFalse);
  });

  test('缩略图声明的体积超过上限时不保存缩略图，视频照常保存', () async {
    final client = MockClient.streaming((request, bodyStream) async {
      if (request.url.path == '/v/thumb.jpg') {
        return http.StreamedResponse(
          const Stream.empty(),
          200,
          contentLength: 5 * 1024 * 1024 + 1,
          headers: {'content-type': 'image/jpeg'},
        );
      }
      final response = routes[request.url.path];
      if (response == null) {
        return http.StreamedResponse(const Stream.empty(), 404);
      }
      return http.StreamedResponse(
        Stream.value(response.bodyBytes),
        response.statusCode,
        contentLength: response.bodyBytes.length,
        headers: response.headers,
      );
    });
    addTearDown(client.close);

    final outcome =
        await VideoSaver(repository: repository, client: client).save(_video());

    expect(outcome, SaveOutcome.saved);
    final row = (await database.watchActive().first).single;
    expect(File(repository.filePathOf(row)).existsSync(), isTrue);
    expect(File(repository.thumbnailPathOf(row)).existsSync(), isFalse);
  });

  test('缩略图请求超时或异常时静默跳过，不泄露原始异常', () async {
    final client = MockClient.streaming((request, bodyStream) async {
      if (request.url.path == '/v/thumb.jpg') {
        throw TimeoutException('127.0.0.1:7890 private-contract-token');
      }
      final response = routes[request.url.path]!;
      return http.StreamedResponse(
        Stream.value(response.bodyBytes),
        response.statusCode,
        contentLength: response.bodyBytes.length,
        headers: response.headers,
      );
    });
    addTearDown(client.close);

    final outcome =
        await VideoSaver(repository: repository, client: client).save(_video());

    expect(outcome, SaveOutcome.saved);
    final row = (await database.watchActive().first).single;
    expect(File(repository.thumbnailPathOf(row)).existsSync(), isFalse);
    expect(row.mediaUrl, _playlistUrl);
  });

  test('条目没有缩略图地址时不请求缩略图', () async {
    await saver().save(_video(thumbnailUrl: null));

    expect(requested.any((url) => url.contains('thumb')), isFalse);
  });

  test('成人内容和命中黑名单标签的内容不保存，也不发任何请求', () async {
    for (final item in [
      _video(rating: ContentRating.adult),
      _video(tags: const ['anime', 'LOLI']),
    ]) {
      await expectLater(
        saver().save(item),
        throwsA(isA<VideoDownloadException>().having(
          (e) => e.reason,
          'reason',
          VideoDownloadFailureReason.policyBlocked,
        )),
      );
    }

    expect(requested, isEmpty);
    expect(await database.watchActive().first, isEmpty);
  });

  test('敏感内容可以保存，分级原样记录', () async {
    await saver().save(_video(rating: ContentRating.sensitive));

    final row = (await database.watchActive().first).single;
    expect(row.rating, 'sensitive');
  });

  test('图片条目不能用视频保存器保存', () async {
    await expectLater(
      saver().save(_video(kind: MediaKind.image)),
      throwsA(isA<ArgumentError>()),
    );
    expect(requested, isEmpty);
  });

  test('下载失败时库里没有记录，也没有残留文件', () async {
    routes.remove('/v/seg1.ts');

    await expectLater(
      saver().save(_video()),
      throwsA(isA<VideoDownloadException>()),
    );

    expect(await database.watchActive().first, isEmpty);
    expect(savedFiles(), isEmpty);
    expectNoTempFiles();
  });

  test('取消后库里没有记录，也没有残留文件', () async {
    final token = VideoDownloadCancelToken();

    await expectLater(
      saver().save(
        _video(),
        cancelToken: token,
        onProgress: (_) => token.cancel(),
      ),
      throwsA(isA<VideoDownloadCancelled>()),
    );

    expect(await database.watchActive().first, isEmpty);
    expect(savedFiles(), isEmpty);
    expectNoTempFiles();
  });

  test('浏览器网页视频的封面按自身地址与页面独立计算请求头', () async {
    final captured = <String, Map<String, String>>{};
    final client = MockClient((request) async {
      captured[request.url.toString()] =
          Map<String, String>.of(request.headers);
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    addTearDown(client.close);
    final pageUrl = 'https://page.example.test/watch/1?token=page-secret#part';
    final item = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4',
      thumbnailUrl: 'https://page.example.test/v/thumb.jpg?token=thumb-secret',
      source: SourceId.browser,
      pageUrl: pageUrl,
    );

    final outcome =
        await VideoSaver(repository: repository, client: client).save(
      item,
      headers: browserMediaHeaders(
        mediaUrl: item.mediaUrl,
        pageUrl: pageUrl,
      ),
    );

    expect(outcome, SaveOutcome.saved);
    expect(
      captured['https://video.example.test/v/clip.mp4']?['Referer'],
      'https://page.example.test/',
    );
    // 封面与页面同源：独立计算保留路径并去掉查询、片段和用户信息。
    expect(
      captured['https://page.example.test/v/thumb.jpg?token=thumb-secret']
          ?['Referer'],
      'https://page.example.test/watch/1',
    );
    final referers =
        captured.values.map((headers) => headers['Referer'] ?? '').join('\n');
    expect(referers, isNot(contains('secret')));
    expect(referers, isNot(contains('#')));
  });

  test('浏览器跨域封面只带页面 origin，私有页面不发送 Referer', () async {
    final captured = <String, Map<String, String>>{};
    final client = MockClient((request) async {
      captured[request.url.toString()] =
          Map<String, String>.of(request.headers);
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    addTearDown(client.close);
    final saver = VideoSaver(repository: repository, client: client);

    final crossOrigin = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4',
      thumbnailUrl: 'https://cdn.example.test/v/thumb.jpg',
      source: SourceId.browser,
      pageUrl: 'https://page.example.test/watch/1?token=secret#part',
    );
    await saver.save(
      crossOrigin,
      headers: browserMediaHeaders(
        mediaUrl: crossOrigin.mediaUrl,
        pageUrl: crossOrigin.pageUrl,
      ),
    );
    expect(
      captured['https://cdn.example.test/v/thumb.jpg']?['Referer'],
      'https://page.example.test/',
    );
    expect(
      captured['https://cdn.example.test/v/thumb.jpg']?['Referer'],
      isNot(contains('watch')),
    );

    final privatePage = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4?private=1',
      thumbnailUrl: 'https://cdn.example.test/v/thumb.jpg?private=1',
      source: SourceId.browser,
      pageUrl: 'http://192.168.1.5/watch/1',
    );
    await saver.save(
      privatePage,
      headers: browserMediaHeaders(
        mediaUrl: privatePage.mediaUrl,
        pageUrl: privatePage.pageUrl,
      ),
    );
    expect(
      captured['https://cdn.example.test/v/thumb.jpg?private=1']
          ?.containsKey('Referer'),
      isFalse,
    );
  });

  test('非网页来源的封面也不复用视频请求头，而是按封面地址与页面计算', () async {
    final captured = <String, Map<String, String>>{};
    final client = MockClient((request) async {
      captured[request.url.toString()] =
          Map<String, String>.of(request.headers);
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    addTearDown(client.close);
    final item = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4',
      thumbnailUrl: 'https://cdn.example.test/v/thumb.jpg',
    );

    await VideoSaver(repository: repository, client: client).save(
      item,
      headers: const {
        'Referer': 'https://video.example.test/v/clip.mp4',
        'User-Agent': 'custom-video-agent',
      },
    );

    expect(
      captured['https://video.example.test/v/clip.mp4']?['Referer'],
      'https://video.example.test/v/clip.mp4',
    );
    final thumbHeaders = captured['https://cdn.example.test/v/thumb.jpg']!;
    expect(
      thumbHeaders['Referer'],
      networkMediaHeaders(
        mediaUrl: item.thumbnailUrl!,
        pageUrl: item.pageUrl,
      )['Referer'],
    );
    expect(thumbHeaders['Referer'], item.pageUrl);
    expect(thumbHeaders['User-Agent'], hakoUserAgent);
  });

  test('浏览器封面重定向跨源时按目标地址重算最小请求头', () async {
    final captured = <String, Map<String, String>>{};
    final client = MockClient((request) async {
      captured[request.url.toString()] =
          Map<String, String>.of(request.headers);
      if (request.url.path == '/img/thumb.jpg') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://cdn.example.test/final/thumb.jpg'},
        );
      }
      if (request.url.path == '/final/thumb.jpg') {
        return http.Response.bytes(
          _thumb,
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      }
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    addTearDown(client.close);
    final pageUrl = 'https://page.example.test/watch/1?token=page-secret#part';
    final item = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4',
      thumbnailUrl:
          'https://page.example.test/img/thumb.jpg?token=thumb-secret',
      source: SourceId.browser,
      pageUrl: pageUrl,
    );

    final outcome =
        await VideoSaver(repository: repository, client: client).save(
      item,
      headers: browserMediaHeaders(
        mediaUrl: item.mediaUrl,
        pageUrl: pageUrl,
      ),
    );

    expect(outcome, SaveOutcome.saved);
    final first =
        captured['https://page.example.test/img/thumb.jpg?token=thumb-secret']!;
    expect(first['Referer'], 'https://page.example.test/watch/1');
    final redirected = captured['https://cdn.example.test/final/thumb.jpg']!;
    expect(redirected['Referer'], 'https://page.example.test/');
    expect(redirected['Referer'], isNot(contains('watch')));
    expect(redirected['Referer'], isNot(contains('secret')));
    final row = (await database.watchActive().first).single;
    expect(File(repository.thumbnailPathOf(row)).readAsBytesSync(), _thumb);
  });

  test('浏览器封面重定向到流媒体禁存站点时丢弃封面且不请求目标', () async {
    routes['/v/copy.mp4'] = routes['/v/clip.mp4']!;
    final captured = <Uri>[];
    final client = MockClient((request) async {
      captured.add(request.url);
      if (request.url.path == '/v/thumb.jpg') {
        final location = request.url.queryParameters['to'] == 'bilibili'
            ? 'https://www.bilibili.com/video/BV1xx411c7mD'
            : 'https://www.youtube.com/watch?v=1';
        return http.Response('', 302, headers: {'location': location});
      }
      return routes[request.url.path] ?? http.Response('not found', 404);
    });
    addTearDown(client.close);
    final saver = VideoSaver(repository: repository, client: client);

    final first = _video(
      mediaUrl: 'https://video.example.test/v/clip.mp4',
      thumbnailUrl: '$_thumbUrl?to=youtube',
      source: SourceId.browser,
      pageUrl: 'https://page.example.test/watch/1',
    );
    expect(
      await saver.save(
        first,
        headers: browserMediaHeaders(
          mediaUrl: first.mediaUrl,
          pageUrl: first.pageUrl,
        ),
      ),
      SaveOutcome.saved,
    );
    final second = _video(
      mediaUrl: 'https://video.example.test/v/copy.mp4',
      thumbnailUrl: '$_thumbUrl?to=bilibili',
      source: SourceId.browser,
      pageUrl: 'https://page.example.test/watch/2',
    );
    expect(
      await saver.save(
        second,
        headers: browserMediaHeaders(
          mediaUrl: second.mediaUrl,
          pageUrl: second.pageUrl,
        ),
      ),
      SaveOutcome.alreadySaved,
    );
    expect(
      captured.where((uri) =>
          uri.host.contains('youtube') || uri.host.contains('bilibili')),
      isEmpty,
    );
    expect(captured.where((uri) => uri.path == '/v/thumb.jpg'), hasLength(2));
    final row = (await database.watchActive().first).single;
    expect(File(repository.thumbnailPathOf(row)).existsSync(), isFalse);
  });

  test('插件视频详情核验错误按结构化原因映射，撤销授权优先归为 policyBlocked', () async {
    final cases = <(FeedFailureKind, VideoDownloadFailureReason)>[
      (FeedFailureKind.timeout, VideoDownloadFailureReason.timeout),
      (FeedFailureKind.network, VideoDownloadFailureReason.network),
      (FeedFailureKind.rateLimited, VideoDownloadFailureReason.serverError),
      (FeedFailureKind.serverError, VideoDownloadFailureReason.serverError),
      (
        FeedFailureKind.parseError,
        VideoDownloadFailureReason.reconfirmRequired
      ),
    ];
    for (final (kind, reason) in cases) {
      final access = _FakeVideoAccess()
        ..verifyError = (call) => call == 1
            ? FeedSourceException(
                '插件详情核验失败',
                failureKind: kind,
                httpStatus: 503,
              )
            : null;
      final client = MockClient(
        (request) async => fail('详情核验失败不应下载视频'),
      );
      addTearDown(client.close);
      final saver = VideoSaver(repository: repository, client: client);

      await expectLater(
        saver.save(_pluginVideo(access)),
        throwsA(
          isA<VideoDownloadException>()
              .having((e) => e.reason, 'reason', reason)
              .having((e) => e.httpStatus, 'httpStatus', 503)
              .having((e) => e.message, 'message', '来源未能确认视频文件和下载许可。'),
        ),
      );
    }

    // 详情发现禁用内容并撤销授权：即使抛出的是解析类错误也归为规则拦截。
    final revoked = _FakeVideoAccess();
    revoked.onVerify = (call) {
      if (call == 1) revoked.canSaveLocally = false;
    };
    revoked.verifyError = (call) => call == 1
        ? FeedSourceException(
            '详情身份或内容规则复核失败。',
            failureKind: FeedFailureKind.parseError,
          )
        : null;
    final client = MockClient((request) async => fail('不应下载视频'));
    addTearDown(client.close);
    await expectLater(
      VideoSaver(repository: repository, client: client)
          .save(_pluginVideo(revoked)),
      throwsA(
        isA<VideoDownloadException>().having(
          (e) => e.reason,
          'reason',
          VideoDownloadFailureReason.policyBlocked,
        ),
      ),
    );
    expect(await database.watchActive().first, isEmpty);
    expectNoTempFiles();
  });

  test('插件视频传输后复核发现撤销授权时归为 policyBlocked', () async {
    final access = _FakeVideoAccess()
      ..videoClient = MockClient(
        (request) async => http.Response.bytes(
          _pluginMp4,
          200,
          headers: {'content-type': 'video/mp4'},
        ),
      );
    access.onVerify = (call) {
      if (call == 2) access.canSaveLocally = false;
    };
    access.verifyError = (call) => call == 2
        ? FeedSourceException(
            '详情身份或内容规则复核失败。',
            failureKind: FeedFailureKind.parseError,
          )
        : null;
    final client = MockClient((request) async => fail('不应请求普通网络'));
    addTearDown(client.close);

    await expectLater(
      VideoSaver(repository: repository, client: client)
          .save(_pluginVideo(access)),
      throwsA(
        isA<VideoDownloadException>().having(
          (e) => e.reason,
          'reason',
          VideoDownloadFailureReason.policyBlocked,
        ),
      ),
    );
    expect(await database.watchActive().first, isEmpty);
    expect(savedFiles(), isEmpty);
    expectNoTempFiles();
  });

  test('收藏库按文件保存：文件被移动，不留临时文件，记录可以查到', () async {
    final temp = File(p.join(tempDir.path, 'download.part'))
      ..writeAsBytesSync(_mp4);
    final hash = sha256.convert(_mp4).toString();

    final outcome = await repository.saveFile(
      item: _video(mediaUrl: _mp4Url),
      file: temp,
      hash: hash,
      thumbnail: Uint8List.fromList(_thumb),
    );

    expect(outcome, SaveOutcome.saved);
    expect(temp.existsSync(), isFalse);
    expect(
        File(p.join(tempDir.path, 'saved_files', hash)).existsSync(), isTrue);
    expect(await repository.isSaved(_mp4Url), isTrue);
    expect(await repository.isSaved('https://video.example.test/other.mp4'),
        isFalse);
  });
}
