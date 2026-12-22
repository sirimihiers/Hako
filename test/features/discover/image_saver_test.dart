import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

import '../../support/plugin_save_fixture.dart';

FeedItem _imageItem({
  String mediaUrl = 'https://cdn.example.test/art/1.png',
  String pageUrl = 'https://example.test/posts/1',
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['anime'],
  MediaKind kind = MediaKind.image,
  SourceId source = SourceId.danbooru,
}) {
  return FeedItem(
    id: '${source.name}:$mediaUrl',
    source: source,
    kind: kind,
    rating: rating,
    mediaUrl: mediaUrl,
    pageUrl: pageUrl,
    authorName: '画师甲',
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 9),
    width: 1000,
    height: 1500,
  );
}

class _FakeImageAccess implements PluginWorkAccess {
  _FakeImageAccess({
    this.galleryPages = const ['page-1'],
    this.bytes,
  });

  @override
  final String workId = 'plugin:org.example.image:image.example:42';
  @override
  bool canSaveLocally = true;
  @override
  bool active = true;
  @override
  final List<String> detailTags = const [];
  final List<String> galleryPages;
  final String? imageUrl = 'https://image.example/original.png';
  Uint8List? bytes;
  Object? galleryError;
  Object? readError;
  void Function()? onGallery;
  void Function()? onRead;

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
  String? get reusableMediaUrl => imageUrl;
  @override
  String? get reusablePreviewUrl => null;

  @override
  Future<void> verifyVideoDownload() async {}

  @override
  http.Client openVideoClient() => throw UnimplementedError();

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
    return bytes ?? samplePluginImage;
  }
}

FeedItem _pluginImageItem(PluginWorkAccess access) {
  return FeedItem(
    id: 'plugin:org.example.image:image.example:42',
    source: SourceId.custom,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'hako-plugin-image:cover',
    pageUrl: 'https://image.example/works/42',
    authorName: '画师甲',
    tags: const ['sky'],
    publishedAt: DateTime.utc(2026, 12, 9),
    pluginAccess: access,
  );
}

void main() {
  late Directory tempDir;
  late SavedDatabase db;
  late SavedRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('image_saver_test_');
    final filesDir = Directory(p.join(tempDir.path, 'files'))..createSync();
    db = SavedDatabase(NativeDatabase.memory());
    repo = SavedRepository(database: db, filesDirectory: filesDir);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('下载并保存发现页图片，带 Referer，按 SHA-256 存盘且重复地址不再发请求', () async {
    final pngBytes = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4];
    var requests = 0;
    String? referer;
    final client = MockClient((request) async {
      requests++;
      referer = request.headers['Referer'];
      return http.Response.bytes(
        pngBytes,
        200,
        headers: {'content-type': 'image/png'},
      );
    });

    final saver = FeedImageSaver(repository: repo, client: client);
    final item = _imageItem();

    final first = await saver.save(item);
    expect(first, SaveOutcome.saved);
    expect(requests, 1);
    expect(referer, item.pageUrl);

    final row = (await db.watchActive().first).single;
    expect(row.sha256, sha256.convert(pngBytes).toString());
    expect(File(repo.filePathOf(row)).readAsBytesSync(), pngBytes);

    final second = await saver.save(item);
    expect(second, SaveOutcome.alreadySaved);
    expect(requests, 1);
  });

  test('保存 i.pximg.net 图片自动改用 Pixiv 主站 Referer', () async {
    final pngBytes = [0x89, 0x50, 0x4E, 0x47, 5, 6, 7, 8];
    String? referer;
    String? userAgent;
    final client = MockClient((request) async {
      referer = request.headers['Referer'];
      userAgent = request.headers['User-Agent'];
      return http.Response.bytes(
        pngBytes,
        200,
        headers: {'content-type': 'image/png'},
      );
    });

    final saver = FeedImageSaver(repository: repo, client: client);
    final item = _imageItem(
      mediaUrl: 'https://i.pximg.net/img-master/img/2026/12/09/1_p0.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/1',
    );

    expect(await saver.save(item), SaveOutcome.saved);
    expect(referer, 'https://www.pixiv.net/');
    expect(userAgent, 'hako/0.1 (personal anime archive)');
  });

  test('Danbooru 收藏用 Hako UA 请求原图并保存原始字节', () async {
    final item = _imageItem(
      mediaUrl: 'https://cdn.donmai.us/original/fixture.png',
      pageUrl: 'https://danbooru.donmai.us/posts/101',
    );
    final pngBytes = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4];
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.headers['Referer'], item.pageUrl);
      if (request.headers['User-Agent'] !=
          'hako/0.1 (personal anime archive)') {
        return http.Response('Challenge', 403);
      }
      return http.Response.bytes(pngBytes, 200,
          headers: {'content-type': 'image/png'});
    });
    addTearDown(client.close);

    final saver = FeedImageSaver(repository: repo, client: client);
    expect(await saver.save(item), SaveOutcome.saved);
    expect(requests, [Uri.parse(item.mediaUrl)]);
    final row = (await db.watchActive().first).single;
    expect(File(repo.filePathOf(row)).readAsBytesSync(), pngBytes);
  });

  test('命中黑名单标签时拦截且不发网络请求；非图片响应报错', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response(
        '<html>oops</html>',
        200,
        headers: {'content-type': 'text/html'},
      );
    });

    final saver = FeedImageSaver(repository: repo, client: client);

    await expectLater(
      saver.save(_imageItem(tags: const ['anime', 'loli'])),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.policyBlocked,
        ),
      ),
    );
    expect(requests, 0);

    await expectLater(
      saver.save(_imageItem()),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.invalidFormat,
        ),
      ),
    );
    expect(requests, 1);
    expect(await db.watchActive().first, isEmpty);
  });

  test('Hanime 浏览或在线书签条目即使带普通图片地址也不会下载', () async {
    final client = MockClient((request) async => fail('在线来源不应请求图片'));
    addTearDown(client.close);
    final saver = FeedImageSaver(repository: repo, client: client);

    for (final source in [SourceId.hanime, SourceId.hanimeBookmarks]) {
      await expectLater(
        saver.save(_imageItem(source: source)),
        throwsA(
          isA<ImageDownloadException>().having(
            (e) => e.reason,
            'reason',
            ImageDownloadFailureReason.policyBlocked,
          ),
        ),
      );
    }
    expect(await db.watchActive().first, isEmpty);
  });

  test('插件图片通过受控句柄读取字节并保存可复用地址', () async {
    final fixture = PluginFixture();
    addTearDown(fixture.store.dispose);
    final item = await fixture.install('image');
    final saver = FeedImageSaver(repository: repo);
    addTearDown(saver.close);
    expect(await saver.save(item), SaveOutcome.saved);
    final row = (await db.watchActive().first).single;
    expect(row.mediaUrl, 'https://image.example/original.png');
    expect(File(repo.filePathOf(row)).readAsBytesSync(), samplePluginImage);
    expect(fixture.requests.map((uri) => uri.path), ['/list', '/original.png']);
  });

  test('声明的图片大小超过 40 MB 时直接跳过且不写入收藏库', () async {
    final client = MockClient.streaming((request, bodyStream) async {
      return http.StreamedResponse(
        const Stream.empty(),
        200,
        contentLength: FeedImageSaver.maxBytes + 1,
        headers: {'content-type': 'image/png'},
      );
    });
    addTearDown(client.close);
    final saver = FeedImageSaver(repository: repo, client: client);

    await expectLater(
      saver.save(_imageItem()),
      throwsA(
        isA<ImageDownloadException>()
            .having((error) => error.message, 'message', '图片超过 40 MB，已跳过。')
            .having(
              (error) => error.reason,
              'reason',
              ImageDownloadFailureReason.tooLarge,
            ),
      ),
    );
    expect(await db.watchActive().first, isEmpty);
  });

  test('图片下载失败文案只使用固定脱敏文本，不泄露原始异常或私网标识', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final cases = <(Object, String, ImageDownloadFailureReason)>[
      (
        TimeoutException(injected),
        '连接超时，请稍后重试。',
        ImageDownloadFailureReason.timeout
      ),
      (
        http.ClientException(injected),
        '连接失败，请检查网络后重试。',
        ImageDownloadFailureReason.network
      ),
      (
        SocketException(injected),
        '连接失败，请检查网络后重试。',
        ImageDownloadFailureReason.network
      ),
      (
        StateError(injected),
        '连接失败，请检查网络后重试。',
        ImageDownloadFailureReason.network
      ),
    ];
    for (final (error, expected, reason) in cases) {
      final client = MockClient((_) => throw error);
      addTearDown(client.close);
      final saver = FeedImageSaver(repository: repo, client: client);
      await expectLater(
        saver.save(_imageItem()),
        throwsA(
          isA<ImageDownloadException>()
              .having((e) => e.message, 'message', expected)
              .having((e) => e.reason, 'reason', reason)
              .having((e) => e.message, 'message', isNot(contains('127.0.0.1')))
              .having((e) => e.message, 'message',
                  isNot(contains('private-contract-token'))),
        ),
      );
    }
    expect(await db.watchActive().first, isEmpty);
  });

  test('非图片响应的错误文案不包含响应内容类型', () async {
    final client = MockClient((request) async {
      return http.Response(
        '<html>private-contract-token</html>',
        200,
        headers: {'content-type': 'text/html; charset=private-contract-token'},
      );
    });
    addTearDown(client.close);
    final saver = FeedImageSaver(repository: repo, client: client);

    await expectLater(
      saver.save(_imageItem()),
      throwsA(
        isA<ImageDownloadException>()
            .having((e) => e.message, 'message', '返回的不是图片。')
            .having(
              (e) => e.reason,
              'reason',
              ImageDownloadFailureReason.invalidFormat,
            )
            .having((e) => e.message, 'message', isNot(contains('text/html')))
            .having((e) => e.message, 'message',
                isNot(contains('private-contract-token'))),
      ),
    );
  });

  test('HTTP 状态码与空文件按结构化原因分类', () async {
    final cases = <(int, ImageDownloadFailureReason)>[
      (401, ImageDownloadFailureReason.clientRejected),
      (403, ImageDownloadFailureReason.clientRejected),
      (404, ImageDownloadFailureReason.clientRejected),
      (410, ImageDownloadFailureReason.clientRejected),
      (408, ImageDownloadFailureReason.timeout),
      (429, ImageDownloadFailureReason.serverError),
      (500, ImageDownloadFailureReason.serverError),
    ];
    for (final (status, reason) in cases) {
      final client = MockClient((request) async => http.Response('', status));
      addTearDown(client.close);
      await expectLater(
        FeedImageSaver(repository: repo, client: client).save(_imageItem()),
        throwsA(
          isA<ImageDownloadException>()
              .having((e) => e.reason, 'reason', reason)
              .having((e) => e.httpStatus, 'httpStatus', status),
        ),
      );
    }
    final emptyClient = MockClient((request) async => http.Response.bytes(
          const [],
          200,
          headers: {'content-type': 'image/png'},
        ));
    addTearDown(emptyClient.close);
    await expectLater(
      FeedImageSaver(repository: repo, client: emptyClient).save(_imageItem()),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.invalidFormat,
        ),
      ),
    );
  });

  test('插件图片来源错误按结构化原因映射，撤销授权优先归为 policyBlocked', () async {
    for (final (kind, reason)
        in <(FeedFailureKind, ImageDownloadFailureReason)>[
      (FeedFailureKind.timeout, ImageDownloadFailureReason.timeout),
      (FeedFailureKind.network, ImageDownloadFailureReason.network),
      (FeedFailureKind.rateLimited, ImageDownloadFailureReason.serverError),
      (FeedFailureKind.serverError, ImageDownloadFailureReason.serverError),
      (
        FeedFailureKind.parseError,
        ImageDownloadFailureReason.reconfirmRequired
      ),
    ]) {
      final access = _FakeImageAccess()
        ..galleryError = FeedSourceException(
          '插件来源失败',
          failureKind: kind,
          httpStatus: 503,
        );
      final saver = FeedImageSaver(repository: repo);
      addTearDown(saver.close);
      await expectLater(
        saver.save(_pluginImageItem(access)),
        throwsA(
          isA<ImageDownloadException>()
              .having((e) => e.reason, 'reason', reason)
              .having((e) => e.httpStatus, 'httpStatus', 503),
        ),
      );
    }

    // 读取原图阶段失败也保留结构化原因。
    final readAccess = _FakeImageAccess()
      ..readError = FeedSourceException(
        '插件读取超时',
        failureKind: FeedFailureKind.timeout,
      );
    final readSaver = FeedImageSaver(repository: repo);
    addTearDown(readSaver.close);
    await expectLater(
      readSaver.save(_pluginImageItem(readAccess)),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.timeout,
        ),
      ),
    );

    // 详情发现禁用内容撤销授权：先复核授权，归为规则拦截。
    final revoked = _FakeImageAccess();
    revoked.onGallery = () => revoked.canSaveLocally = false;
    revoked.galleryError = FeedSourceException(
      '详情身份或内容规则复核失败。',
      failureKind: FeedFailureKind.parseError,
    );
    await expectLater(
      readSaver.save(_pluginImageItem(revoked)),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.policyBlocked,
        ),
      ),
    );

    // 无可用原图页与非法位图格式。
    final unavailable = _FakeImageAccess(galleryPages: const []);
    await expectLater(
      readSaver.save(_pluginImageItem(unavailable)),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.sourceUnavailable,
        ),
      ),
    );
    final badBytes = _FakeImageAccess(bytes: Uint8List.fromList([1, 2, 3]));
    await expectLater(
      readSaver.save(_pluginImageItem(badBytes)),
      throwsA(
        isA<ImageDownloadException>().having(
          (e) => e.reason,
          'reason',
          ImageDownloadFailureReason.invalidFormat,
        ),
      ),
    );
    expect(await db.watchActive().first, isEmpty);
  });

  test('同作品同页换图且原图地址含临时参数时，不命中旧记录并按新内容哈希重新保存', () async {
    final fixture = PluginFixture();
    addTearDown(fixture.store.dispose);
    fixture.overrides['media'] = '/original.png?expires=1';
    final firstItem = await fixture.install('image');
    final saver = FeedImageSaver(repository: repo);
    addTearDown(saver.close);

    final first = await saver.savePluginOriginal(firstItem);
    expect(first.outcome, SaveOutcome.saved);
    final firstHash = sha256.convert(samplePluginImage).toString();
    expect(first.hash, firstHash);
    expect(first.stored.mediaUrl, 'https://reference.invalid/$firstHash');

    // 同一作品同一页码换了图片内容，原图地址仍带临时参数。
    fixture.imageBytesFor = (_) => samplePluginImageAlt;
    fixture.overrides['media'] = '/original.png?expires=2';
    final sources = fixture.store.prefs.buildSources();
    final FeedItem secondItem;
    try {
      final source = sources
          .singleWhere((s) => s.key.startsWith('plugin:org.example.image:'));
      secondItem = (await source.fetchPage()).items.single;
    } finally {
      for (final source in sources) {
        source.dispose();
      }
    }
    expect(secondItem.id, firstItem.id);
    expect(secondItem.pageUrl, firstItem.pageUrl);

    final second = await saver.savePluginOriginal(secondItem);
    expect(second.outcome, SaveOutcome.saved);
    final secondHash = sha256.convert(samplePluginImageAlt).toString();
    expect(second.hash, secondHash);
    expect(secondHash, isNot(firstHash));
    expect(second.stored.mediaUrl, 'https://reference.invalid/$secondHash');

    final rows = await db.watchActive().first;
    expect(rows, hasLength(2));
    expect(rows.map((row) => row.sha256).toSet(), {firstHash, secondHash});
    final secondRow = rows.firstWhere((row) => row.sha256 == secondHash);
    expect(File(repo.filePathOf(secondRow)).readAsBytesSync(),
        samplePluginImageAlt);
  });
}
