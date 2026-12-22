import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/browser/candidate_saver.dart';
import 'package:hako/features/browser/page_scan.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/shared/media_headers.dart';

final _pageUrl = Uri.parse('https://www.example.test/works/7');

PageScan _scan() {
  return PageScan(pageUrl: _pageUrl, tags: const ['原创'], images: const []);
}

ImageCandidate _image(String path) {
  return ImageCandidate(
    url: Uri.parse('https://img.example.test$path'),
    width: 1200,
    height: 1600,
  );
}

http.Response _png(String content) {
  return http.Response.bytes(
    utf8.encode(content),
    200,
    headers: {'content-type': 'image/png'},
  );
}

void main() {
  late Directory tempDir;
  late SavedDatabase database;
  late SavedRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('candidate_saver_test_');
    final filesDir = Directory(p.join(tempDir.path, 'saved_files'))
      ..createSync(recursive: true);
    database = SavedDatabase(NativeDatabase.memory());
    repository = SavedRepository(database: database, filesDirectory: filesDir);
  });

  tearDown(() async {
    await database.close();
    await tempDir.delete(recursive: true);
  });

  test('同一页面的多张图片各自保存，跨域只携带页面 origin 作为 Referer', () async {
    final referers = <String?>[];
    final client = MockClient((request) async {
      referers.add(request.headers['Referer']);
      return _png('body-of-${request.url.path}');
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [_image('/a.png'), _image('/b.png')],
    );

    expect(report.saved, 2);
    expect(report.alreadySaved, 0);
    expect(report.failures, isEmpty);
    expect(referers, everyElement('https://www.example.test/'));
    expect(referers.join('\n'), isNot(contains('/works/7')));
    expect(referers.join('\n'), isNot(contains('img.example.test')));

    final rows = await database.watchActive().first;
    expect(
      rows.map((row) => row.mediaUrl),
      unorderedEquals([
        'https://img.example.test/a.png',
        'https://img.example.test/b.png',
      ]),
    );
    expect(rows.every((row) => row.source == 'browser'), isTrue);
    expect(rows.every((row) => row.rating == 'sensitive'), isTrue);
    expect(rows.every((row) => row.pageUrl == _pageUrl.toString()), isTrue);
  });

  test('扫描结果带作者名时写入作者，没有时记为未知作者', () async {
    final client = MockClient((request) async => _png('by-${request.url}'));
    final saver = CandidateSaver(repository: repository, client: client);

    await saver.saveAll(
      scan: PageScan(
        pageUrl: _pageUrl,
        tags: const ['原创'],
        images: const [],
        authorName: '小牧まりあ',
      ),
      selected: [_image('/with-author.png')],
    );
    await saver.saveAll(scan: _scan(), selected: [_image('/no-author.png')]);

    final rows = await database.watchActive().first;
    final authorByUrl = {for (final row in rows) row.mediaUrl: row.authorName};
    expect(authorByUrl, {
      'https://img.example.test/with-author.png': '小牧まりあ',
      'https://img.example.test/no-author.png': '未知作者',
    });
  });

  test('再次保存同样的图片时不会重复记录', () async {
    final client = MockClient((request) async => _png('same-${request.url}'));
    final saver = CandidateSaver(repository: repository, client: client);
    await saver.saveAll(scan: _scan(), selected: [_image('/a.png')]);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [_image('/a.png')],
    );

    expect(report.saved, 0);
    expect(report.alreadySaved, 1);
    expect(await database.watchActive().first, hasLength(1));
  });

  test('失败的图片不影响其他图片，失败原因会记录下来', () async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/missing.png':
          return http.Response('not found', 404);
        case '/page.html':
          return http.Response(
            '<html></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        default:
          return _png('ok');
      }
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [
        _image('/missing.png'),
        _image('/page.html'),
        _image('/ok.png'),
      ],
    );

    expect(report.saved, 1);
    expect(report.failures, hasLength(2));
    expect(report.failures.join('\n'), contains('HTTP 404'));
    expect(report.failures.join('\n'), contains('不是图片'));
    expect(report.failures.join('\n'), isNot(contains('text/html')));
    expect(report.failures.join('\n'), isNot(contains('img.example.test')));
    expect(report.failures.join('\n'), isNot(contains('https://')));
    expect(report.summary, '已下载 1 张并加入收藏库，失败 2 张。');
    final rows = await database.watchActive().first;
    expect(rows.single.mediaUrl, 'https://img.example.test/ok.png');
  });

  test('下载请求带 Hako UA 与页面 origin Referer，403 给出防盗链提示', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.path == '/blocked.png') {
        return http.Response('forbidden', 403);
      }
      return _png('ok');
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [_image('/blocked.png'), _image('/ok.png')],
    );

    expect(captured, hasLength(2));
    for (final request in captured) {
      expect(request.headers['User-Agent'], hakoUserAgent);
      expect(request.headers['Referer'], 'https://www.example.test/');
    }
    expect(report.saved, 1);
    expect(report.failures.single, contains('站点拒绝下载'));
    expect(report.failures.single, isNot(contains('img.example.test')));
  });

  test('同源页面只保留路径，剥离查询参数、片段与用户信息', () async {
    http.Request? captured;
    final client = MockClient((request) async {
      captured = request;
      return _png('ok');
    });
    final saver = CandidateSaver(repository: repository, client: client);
    final page = Uri.parse(
      'https://user:pass@img.example.test/works/7?token=secret#frag',
    );

    final report = await saver.saveAll(
      scan: PageScan(pageUrl: page, tags: const ['原创'], images: const []),
      selected: [_image('/a.png')],
    );

    expect(report.saved, 1);
    expect(captured?.headers['Referer'], 'https://img.example.test/works/7');
    expect(captured?.headers['Referer'], isNot(contains('token')));
    expect(captured?.headers['Referer'], isNot(contains('#')));
    expect(captured?.headers['Referer'], isNot(contains('user')));
  });

  test('私有来源与 HTTPS 到 HTTP 降级时不发送 Referer', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      return _png('ok');
    });
    final saver = CandidateSaver(repository: repository, client: client);

    await saver.saveAll(
      scan: PageScan(
        pageUrl: Uri.parse('http://192.168.1.5/works/7'),
        tags: const ['原创'],
        images: const [],
      ),
      selected: [_image('/private-page.png')],
    );
    await saver.saveAll(
      scan: PageScan(
        pageUrl: Uri.parse('https://www.example.test/works/7'),
        tags: const ['原创'],
        images: const [],
      ),
      selected: [
        ImageCandidate(
          url: Uri.parse('http://img.example.test/plain-http.png'),
          width: 1200,
          height: 1600,
        ),
      ],
    );

    expect(captured, hasLength(2));
    expect(captured[0].headers.containsKey('Referer'), isFalse);
    expect(captured[1].headers.containsKey('Referer'), isFalse);
    expect(captured.every((r) => r.headers['User-Agent'] == hakoUserAgent),
        isTrue);
  });

  test('图片重定向按目标重新计算最小请求头', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.path == '/old.png') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://cdn.example.test/new.png'},
        );
      }
      return _png('ok');
    });
    final saver = CandidateSaver(repository: repository, client: client);
    final page = Uri.parse('https://www.example.test/works/7?token=secret');

    final report = await saver.saveAll(
      scan: PageScan(pageUrl: page, tags: const ['原创'], images: const []),
      selected: [_image('/old.png')],
    );

    expect(report.saved, 1);
    expect(captured, hasLength(2));
    expect(captured[0].headers['Referer'], 'https://www.example.test/');
    expect(captured[1].headers['Referer'], 'https://www.example.test/');
    expect(captured[1].headers['Referer'], isNot(contains('token')));
    expect(captured[1].headers['Referer'], isNot(contains('/works/7')));
  });

  test('图片重定向到流媒体禁存站点被拒绝且不请求目标站点', () async {
    for (final location in [
      'https://www.youtube.com/watch?v=1',
      'https://www.bilibili.com/video/BV1xx411c7mD',
      'https://hanime1.me/watch?v=1',
      'https://b23.tv/abc',
    ]) {
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        if (request.url.path == '/jump.png') {
          return http.Response('', 302, headers: {'location': location});
        }
        return _png('unused');
      });
      addTearDown(client.close);
      final saver = CandidateSaver(repository: repository, client: client);

      final report = await saver.saveAll(
        scan: _scan(),
        selected: [_image('/jump.png')],
      );

      expect(report.saved, 0, reason: location);
      expect(report.failures.single, contains('只能在线观看'), reason: location);
      expect(requested, hasLength(1), reason: location);
      expect(requested.single.host, 'img.example.test');
    }
    expect(await database.watchActive().first, isEmpty);
  });

  test('失败信息不泄露候选媒体地址或原始异常', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/throws.png') {
        throw http.ClientException(
          'connection reset https://img.example.test/throws.png?token=secret',
        );
      }
      return http.Response('not found', 404);
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveSelected(
      scan: _scan(),
      images: [_image('/throws.png'), _image('/missing.png')],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://cdn.example.test/secret-clip.mp4'),
        ),
      ],
    );

    expect(report.saved, 0);
    expect(report.failures, hasLength(3));
    final joined = report.failures.join('\n');
    expect(joined, contains('连接失败'));
    expect(joined, contains('HTTP 404'));
    expect(joined, isNot(contains('img.example.test')));
    expect(joined, isNot(contains('cdn.example.test')));
    expect(joined, isNot(contains('secret')));
    expect(joined, isNot(contains('https://')));
    expect(joined, isNot(contains('connection reset')));
  });

  test('声明的文件大小超过 40 MB 时跳过并记录固定原因', () async {
    final client = MockClient.streaming((request, bodyStream) async {
      return http.StreamedResponse(
        const Stream.empty(),
        200,
        contentLength: CandidateSaver.maxBytes + 1,
        headers: {'content-type': 'image/png'},
      );
    });
    addTearDown(client.close);
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [_image('/huge.png')],
    );

    expect(report.saved, 0);
    expect(report.failures.single, contains('文件超过 40 MB，已跳过'));
    expect(await database.watchActive().first, isEmpty);
  });

  test('下载异常与超时只输出固定脱敏文案，不泄露私网标识', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final cases = <(Object, String)>[
      (TimeoutException(injected), '下载超时，请重试'),
      (http.ClientException(injected), '连接失败，请检查网络后重试'),
      (StateError(injected), '连接失败，请检查网络后重试'),
    ];
    for (final (error, expected) in cases) {
      final client = MockClient((_) => throw error);
      addTearDown(client.close);
      final saver = CandidateSaver(repository: repository, client: client);
      final report = await saver.saveAll(
        scan: _scan(),
        selected: [_image('/a.png')],
      );
      expect(report.saved, 0);
      expect(report.failures.single, contains(expected));
      expect(report.failures.single, isNot(contains('127.0.0.1')));
      expect(report.failures.single, isNot(contains('private-contract-token')));
    }
    expect(await database.watchActive().first, isEmpty);
  });

  test('Pixiv 图片改用主站 Referer 下载', () async {
    http.Request? captured;
    final client = MockClient((request) async {
      captured = request;
      return _png('ok');
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [
        ImageCandidate(
          url: Uri.parse('https://i.pximg.net/img-master/a_p0_master1200.jpg'),
          width: 1200,
          height: 1600,
        ),
      ],
    );

    expect(report.saved, 1);
    expect(captured?.headers['Referer'], 'https://www.pixiv.net/');
    expect(captured?.headers['User-Agent'], hakoUserAgent);
  });

  test('空文件不保存', () async {
    final client = MockClient(
      (request) async => http.Response.bytes(
        Uint8List(0),
        200,
        headers: {'content-type': 'image/png'},
      ),
    );
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveAll(
      scan: _scan(),
      selected: [_image('/empty.png')],
    );

    expect(report.saved, 0);
    expect(report.failures.single, contains('文件是空的'));
    expect(await database.watchActive().first, isEmpty);
  });

  test('直接调用保存时跳过无标签、黑名单与禁止保存的站点', () async {
    final tagsStore = CustomBlockedTagsStore.memory(initial: ['personal']);
    addTearDown(tagsStore.dispose);
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return _png('unused');
    });
    final saver = CandidateSaver(
      repository: repository,
      client: client,
      customBlockedTagsStore: tagsStore,
    );
    final image = _image('/a.png');
    final video =
        VideoCandidate(url: Uri.parse('https://img.example.test/a.mp4'));

    for (final tags in [
      <String>[],
      ['  '],
      [' PHOTO '],
      ['Personal']
    ]) {
      final report = await saver.saveSelected(
        scan: PageScan(pageUrl: _pageUrl, tags: tags, images: const []),
        images: [image],
        videos: [video],
      );
      expect(report.saved, 0);
      expect(report.failures, hasLength(1));
    }
    for (final host in ['youtu.be', 'b23.tv', 'nico.ms', 'hanime1.me']) {
      final report = await saver.saveSelected(
        scan: PageScan(pageUrl: Uri.https(host), tags: ['原创'], images: []),
        images: [image],
        videos: [video],
      );
      expect(report.saved, 0);
      expect(report.failures.single, contains('只能在线观看'));
    }
    final embeddedVideo = await saver.saveSelected(
      scan: _scan(),
      videos: [VideoCandidate(url: Uri.https('youtu.be', '/clip'))],
    );
    expect(embeddedVideo.failures.single, contains('只能在线观看'));
    expect(requested, isEmpty);
  });

  test('下载途中新增屏蔽词时，在写入收藏库前重新检查', () async {
    final tagsStore = CustomBlockedTagsStore.memory();
    addTearDown(tagsStore.dispose);
    final requestStarted = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((_) {
      requestStarted.complete();
      return response.future;
    });
    final saver = CandidateSaver(
      repository: repository,
      client: client,
      customBlockedTagsStore: tagsStore,
    );
    final saving = saver.saveAll(scan: _scan(), selected: [_image('/a.png')]);
    await requestStarted.future;
    await tagsStore.add('原创');
    response.complete(_png('should-not-be-saved'));

    final report = await saving;
    expect(report.saved, 0);
    expect(report.failures.single, contains('标签命中了黑名单'));
    expect(await database.watchActive().first, isEmpty);
  });

  test('重定向到带末尾点的禁存域名时立即拒绝且不向目标发起请求', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      if (request.url.host == 'img.example.test') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://youtube.com./watch?v=blocked'},
        );
      }
      return _png('should-not-request');
    });
    final saver = CandidateSaver(repository: repository, client: client);

    final report = await saver.saveSelected(
      scan: _scan(),
      images: [_image('/redirect-trailing-dot.png')],
      videos: [
        VideoCandidate(url: Uri.parse('https://hanime1.me./clip.mp4')),
      ],
    );

    expect(report.saved, 0);
    expect(report.failures, hasLength(2));
    expect(requested.map((u) => u.host), ['img.example.test']);
    expect(await database.watchActive().first, isEmpty);
  });
}
