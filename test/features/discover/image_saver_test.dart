import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/model/feed_item.dart';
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
      throwsA(isA<ImageDownloadException>()),
    );
    expect(requests, 0);

    await expectLater(
      saver.save(_imageItem()),
      throwsA(isA<ImageDownloadException>()),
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
        throwsA(isA<ImageDownloadException>()),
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
        isA<ImageDownloadException>().having(
          (error) => error.message,
          'message',
          '图片超过 40 MB，已跳过。',
        ),
      ),
    );
    expect(await db.watchActive().first, isEmpty);
  });

  test('图片下载失败文案只使用固定脱敏文本，不泄露原始异常或私网标识', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final cases = <(Object, String)>[
      (TimeoutException(injected), '连接超时，请稍后重试。'),
      (http.ClientException(injected), '连接失败，请检查网络后重试。'),
      (SocketException(injected), '连接失败，请检查网络后重试。'),
      (StateError(injected), '连接失败，请检查网络后重试。'),
    ];
    for (final (error, expected) in cases) {
      final client = MockClient((_) => throw error);
      addTearDown(client.close);
      final saver = FeedImageSaver(repository: repo, client: client);
      await expectLater(
        saver.save(_imageItem()),
        throwsA(
          isA<ImageDownloadException>()
              .having((e) => e.message, 'message', expected)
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
            .having((e) => e.message, 'message', isNot(contains('text/html')))
            .having((e) => e.message, 'message',
                isNot(contains('private-contract-token'))),
      ),
    );
  });
}
