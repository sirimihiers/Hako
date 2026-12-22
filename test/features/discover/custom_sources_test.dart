import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/settings/sources_settings_page.dart';

void main() {
  test('normalizeCustomSourceHost 规范化域名与完整 URL', () {
    expect(normalizeCustomSourceHost('yande.re'), 'yande.re');
    expect(normalizeCustomSourceHost('https://Yande.re/post'), 'yande.re');
    expect(
      normalizeCustomSourceHost('http://safebooru.org:8080/index.php'),
      'safebooru.org:8080',
    );
    expect(normalizeCustomSourceHost('   '), '');
    expect(normalizeCustomSourceHost('localhost'), '');
  });

  test('在线搜索按订阅配置区分同域名与同显示名称的自定义来源', () {
    const first = CustomSourceConfig(
      id: 'yande',
      name: '插画',
      type: CustomSourceType.moebooru,
      host: 'www.yande.re',
      tags: 'landscape',
    );
    const secondSameHost = CustomSourceConfig(
      id: 'yande_original',
      name: '插画',
      type: CustomSourceType.moebooru,
      host: 'yande.re',
      tags: 'original',
    );
    const third = CustomSourceConfig(
      id: 'konachan',
      name: '插画',
      type: CustomSourceType.moebooru,
      host: 'konachan.net',
    );
    final client = MockClient((_) async => http.Response('[]', 200));
    addTearDown(client.close);
    final prefs = const SourcesPreferences(
      customSources: [first, secondSameHost, third],
    );
    final sources = prefs.buildTagSearchSources('original', client: client);
    final selected = DiscoverSourceOption.fromCustomConfig(first);
    final secondOption = DiscoverSourceOption.fromCustomConfig(secondSameHost);

    expect(selected.key, 'custom:yande');
    expect(secondOption.key, 'custom:yande_original');
    expect(selected, isNot(equals(secondOption)));
    expect(sources.where(selected.matchesFeedSource).map((s) => s.key), [
      'custom:yande',
    ]);
    expect(sources.where(secondOption.matchesFeedSource).map((s) => s.key), [
      'custom:yande_original',
    ]);

    final discoverOptions = collectDiscoverSourceOptions(prefs: prefs);
    expect(
      discoverOptions.map((o) => o.key),
      containsAll(['custom:yande', 'custom:yande_original', 'custom:konachan']),
    );
    final searchOptions = collectOnlineTagSearchSourceOptions(prefs: prefs);
    expect(
      searchOptions.map((o) => o.key),
      containsAll(['custom:yande', 'custom:yande_original', 'custom:konachan']),
    );
  });

  test('CustomBooruFeedSource 支持 Moebooru 协议解析、标签透传与自定义来源名', () async {
    Uri? requestedUri;
    final client = MockClient((request) async {
      requestedUri = request.url;
      return http.Response(
        jsonEncode([
          {
            'id': 5001,
            'file_url': '//files.yande.re/image/sample.png',
            'sample_url': '//files.yande.re/sample/sample.jpg',
            'preview_url': '//files.yande.re/preview/sample.jpg',
            'file_ext': 'png',
            'rating': 's',
            'tags': 'original landscape',
            'author': 'yande_uploader',
            'width': 1600,
            'height': 900,
            'created_at': 1765200000,
          },
          {
            'id': 5002,
            'file_url': 'https://files.yande.re/video/clip.mp4',
            'preview_url': 'https://files.yande.re/preview/clip.jpg',
            'file_ext': 'mp4',
            'rating': 'e',
            'tags': 'animated',
            'width': 1280,
            'height': 720,
            'created_at': 1765200100,
          },
        ]),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    const config = CustomSourceConfig(
      id: 'yande',
      name: 'Yande.re',
      type: CustomSourceType.moebooru,
      host: 'yande.re',
      tags: 'original -sketch',
    );
    final source = CustomBooruFeedSource(
      config: config,
      limit: 2,
      client: client,
    );
    final page = await source.fetchPage();

    expect(requestedUri?.host, 'yande.re');
    expect(requestedUri?.path, '/post.json');
    expect(requestedUri?.queryParameters['tags'], 'original -sketch');
    expect(requestedUri?.queryParameters['page'], '1');
    expect(page.nextCursor, '2');
    expect(page.items, hasLength(2));

    final pic = page.items.first;
    expect(pic.id, 'custom:yande:5001');
    expect(pic.source, SourceId.custom);
    expect(pic.displaySourceLabel, 'Yande.re');
    expect(pic.kind, MediaKind.image);
    expect(pic.rating, ContentRating.general);
    expect(pic.mediaUrl, 'https://files.yande.re/image/sample.png');
    expect(pic.thumbnailUrl, 'https://files.yande.re/sample/sample.jpg');
    expect(pic.pageUrl, 'https://yande.re/post/show/5001');

    final vid = page.items.last;
    expect(vid.kind, MediaKind.video);
    expect(vid.rating, ContentRating.adult);
    expect(vid.authorName, isEmpty);
    expect(vid.authorRole, FeedAuthorRole.unknown);
  });

  test('CustomBooruFeedSource 支持 Danbooru 协议解析、ugoira 变体与四级分级', () async {
    Uri? requestedUri;
    final client = MockClient((request) async {
      requestedUri = request.url;
      return http.Response(
        jsonEncode([
          {
            'id': 6001,
            'file_url': 'https://safe.example.test/data/a.zip',
            'preview_file_url': 'https://safe.example.test/preview/a.jpg',
            'file_ext': 'zip',
            'rating': 'g',
            'tag_string': 'ugoira original',
            'tag_string_artist': 'cool_artist',
            'tag_string_character': 'exusiai_(arknights)',
            'media_asset': {
              'variants': [
                {
                  'type': 'sample',
                  'url': 'https://safe.example.test/sample/a.mp4',
                  'file_ext': 'mp4',
                },
              ],
            },
            'image_width': 1000,
            'image_height': 1000,
            'created_at': '2026-12-09T10:00:00Z',
          },
          {
            'id': 6002,
            'file_url': 'https://safe.example.test/data/b.jpg',
            'large_file_url': 'https://safe.example.test/sample/b.jpg',
            'file_ext': 'jpg',
            'rating': 's',
            'tag_string': '1girl',
            'image_width': 800,
            'image_height': 1200,
            'created_at': '2026-12-09T09:00:00Z',
          },
        ]),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    const config = CustomSourceConfig(
      id: 'safe_dan',
      name: 'SafeDan',
      type: CustomSourceType.danbooru,
      host: 'safe.example.test',
    );
    final page = await CustomBooruFeedSource(
      config: config,
      tags: 'original',
      limit: 10,
      client: client,
    ).fetchPage(cursor: '2');

    expect(requestedUri?.path, '/posts.json');
    expect(requestedUri?.queryParameters['page'], '2');
    expect(requestedUri?.queryParameters['tags'], 'original');
    expect(page.nextCursor, isNull);
    expect(page.items, hasLength(2));

    expect(page.items[0].source, SourceId.custom);
    expect(page.items[0].displaySourceLabel, 'SafeDan');
    expect(page.items[0].kind, MediaKind.video);
    expect(page.items[0].mediaUrl, 'https://safe.example.test/sample/a.mp4');
    expect(page.items[0].rating, ContentRating.general);
    expect(page.items[0].authorName, 'cool artist');
    expect(page.items[0].title, 'exusiai (arknights)');

    expect(page.items[1].kind, MediaKind.image);
    expect(page.items[1].rating, ContentRating.sensitive);
    expect(page.items[1].authorName, isEmpty);
    expect(page.items[1].authorRole, FeedAuthorRole.unknown);
  });

  test('CustomBooruFeedSource 支持 Gelbooru/Safebooru 对象与数组两种响应格式及 pid 分页',
      () async {
    final requestedUris = <Uri>[];
    var callCount = 0;
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      callCount++;
      if (callCount == 1) {
        // Gelbooru v0.2+ 对象包裹格式
        return http.Response(
          jsonEncode({
            '@attributes': {'limit': 2, 'offset': 0, 'count': 10},
            'post': [
              {
                'id': 7001,
                'file_url': 'https://gelbooru.example.test/images/1/a.png',
                'sample_url': 'https://gelbooru.example.test/samples/1/a.jpg',
                'rating': 'general',
                'tags': 'original sky',
                'owner': 'gel_user',
                'width': 1920,
                'height': 1080,
                'change': 1765200500,
              },
              {
                'id': 7002,
                'file_url': 'https://gelbooru.example.test/images/1/b.webm',
                'preview_url': 'https://gelbooru.example.test/thumbs/1/b.jpg',
                'rating': 'questionable',
                'tags': 'animated',
                'width': 1280,
                'height': 720,
                'change': 1765200600,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      // Safebooru.org 直接数组 + directory/image 拼接格式
      return http.Response(
        jsonEncode([
          {
            'id': 7003,
            'directory': '4521',
            'image': 'safe_pic.jpg',
            'rating': 'safe',
            'tags': 'scenery',
            'owner': 'safe_uploader',
            'width': 1024,
            'height': 768,
            'change': 1765200700,
          },
        ]),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    const config = CustomSourceConfig(
      id: 'safebooru',
      name: 'Safebooru',
      type: CustomSourceType.gelbooru,
      host: 'safebooru.org',
      tags: 'scenery -sketch',
    );
    final source = CustomBooruFeedSource(
      config: config,
      limit: 2,
      client: client,
    );

    final firstPage = await source.fetchPage();
    expect(requestedUris.first.path, '/index.php');
    expect(requestedUris.first.queryParameters['page'], 'dapi');
    expect(requestedUris.first.queryParameters['s'], 'post');
    expect(requestedUris.first.queryParameters['q'], 'index');
    expect(requestedUris.first.queryParameters['json'], '1');
    expect(requestedUris.first.queryParameters['pid'], '0');
    expect(requestedUris.first.queryParameters['tags'], 'scenery -sketch');
    expect(firstPage.nextCursor, '1');
    expect(firstPage.items, hasLength(2));
    expect(firstPage.items[0].displaySourceLabel, 'Safebooru');
    expect(firstPage.items[0].rating, ContentRating.general);
    expect(firstPage.items[1].kind, MediaKind.video);
    expect(firstPage.items[1].rating, ContentRating.sensitive);

    final secondPage = await source.fetchPage(cursor: firstPage.nextCursor);
    expect(requestedUris.last.queryParameters['pid'], '1');
    expect(secondPage.nextCursor, isNull);
    expect(secondPage.items, hasLength(1));
    expect(
      secondPage.items.single.mediaUrl,
      'https://safebooru.org/images/4521/safe_pic.jpg',
    );
    expect(secondPage.items.single.rating, ContentRating.general);
  });

  test('SourcesStore 持久化自定义订阅源并支持 tagOverride 与兼容旧 JSON', () async {
    final dir = await Directory.systemTemp.createTemp('custom_sources_test_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'sources_prefs.json'));

    // 旧格式 JSON 不含 customSources，能无报错加载。
    await file.writeAsString(jsonEncode({'enableDanbooru': true}));
    final legacyStore = SourcesStore(resolveFile: () async => file);
    await legacyStore.load();
    expect(legacyStore.prefs.enableDanbooru, isTrue);
    expect(legacyStore.prefs.customSources, isEmpty);

    const enabledCustom = CustomSourceConfig(
      id: 'yande_1',
      name: 'Yande.re',
      type: CustomSourceType.moebooru,
      host: 'yande.re',
      tags: 'original',
      enabled: true,
    );
    const disabledCustom = CustomSourceConfig(
      id: 'konachan_1',
      name: 'Konachan',
      type: CustomSourceType.moebooru,
      host: 'konachan.net',
      tags: 'landscape',
      enabled: false,
    );

    await legacyStore.update(
      legacyStore.prefs.copyWith(
        enableDanbooru: false,
        customSources: const [enabledCustom, disabledCustom],
      ),
    );
    expect(legacyStore.prefs.enabledCount, 1);
    expect(legacyStore.prefs.summary, contains('Yande.re'));
    expect(legacyStore.prefs.summary, isNot(contains('Konachan')));

    final built = legacyStore.prefs.buildSources(tagOverride: 'sky -sketch');
    expect(built, hasLength(1));
    final customFeed = built.single as CustomBooruFeedSource;
    expect(customFeed.config.name, 'Yande.re');
    expect(customFeed.tags, 'sky -sketch');

    final reloaded = SourcesStore(resolveFile: () async => file);
    await reloaded.load();
    expect(reloaded.prefs.customSources, [enabledCustom, disabledCustom]);
  });

  testWidgets('SourcesSettingsPage 支持通过预设添加、开关、编辑标签与删除自定义订阅源',
      (tester) async {
    final store = SourcesStore.memory();

    await tester.pumpWidget(
      MaterialApp(home: SourcesSettingsPage(store: store)),
    );
    await tester.pumpAndSettle();

    // 使用自适应 Switch。
    expect(find.byType(Switch), findsAtLeastNWidgets(2));

    // 滚动到自定义订阅源区域并点击「+ 添加」。
    await tester.scrollUntilVisible(
      find.text('+ 添加'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('+ 添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ 添加'));
    await tester.pumpAndSettle();

    // 在弹窗中点击一键预设「Yande.re」，填写默认标签并确认添加。
    expect(find.text('添加自定义源'), findsOneWidget);
    await tester.tap(find.text('Yande.re'));
    await tester.pumpAndSettle();

    final tagField = find.widgetWithText(
      TextField,
      '默认标签（可选，支持 -tag 排除）',
    );
    await tester.enterText(tagField, 'original -sketch');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    expect(store.prefs.customSources, hasLength(1));
    expect(store.prefs.customSources.single.name, 'Yande.re');
    expect(store.prefs.customSources.single.host, 'yande.re');
    expect(store.prefs.customSources.single.type, CustomSourceType.moebooru);
    expect(store.prefs.customSources.single.tags, 'original -sketch');
    expect(store.prefs.customSources.single.enabled, isTrue);
    expect(find.text('默认标签：original -sketch'), findsOneWidget);

    // 切换自定义源开关关闭。
    await tester.scrollUntilVisible(
      find.text('编辑'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(store.prefs.customSources.single.enabled, isFalse);

    // 点击编辑修改默认标签。
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('编辑自定义源'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '默认标签（可选，支持 -tag 排除）'),
      'landscape',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.prefs.customSources.single.tags, 'landscape');
    expect(find.text('默认标签：landscape'), findsOneWidget);

    // 点击删除移除该订阅源。
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(store.prefs.customSources, isEmpty);
  });

  test('自定义来源超时或连接异常时使用固定脱敏文案', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    const config = CustomSourceConfig(
      id: 'contract_custom',
      name: 'Contract Source',
      type: CustomSourceType.moebooru,
      host: 'booru.example.test',
    );
    for (final (error, kind, expected) in <(Object, FeedFailureKind, String)>[
      (
        TimeoutException(injected),
        FeedFailureKind.timeout,
        'Contract Source 连接超时，请稍后重试。',
      ),
      (
        http.ClientException(injected),
        FeedFailureKind.network,
        'Contract Source 连接失败，请检查网络后重试。',
      ),
    ]) {
      final client = MockClient((_) => throw error);
      addTearDown(client.close);
      await expectLater(
        CustomBooruFeedSource(config: config, tags: 'fixture', client: client)
            .fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', kind)
              .having((e) => e.message, 'message', expected)
              .having((e) => e.message, 'message', isNot(contains('127.0.0.1')))
              .having((e) => e.message, 'message',
                  isNot(contains('private-contract-token'))),
        ),
      );
    }
  });

  test('Moebooru 与 Danbooru 缺少 file_url 或站方禁下时标为未确认原图', () {
    const moeConfig = CustomSourceConfig(
      id: 'moe',
      name: 'Moe',
      type: CustomSourceType.moebooru,
      host: 'moe.example',
    );
    final moeItems = parseCustomMoebooruPosts(
      [
        {
          'id': 1,
          'file_url': 'https://moe.example/1.png',
          'sample_url': 'https://moe.example/1-sample.jpg',
          'rating': 's',
          'tags': 'sky',
        },
        {
          'id': 2,
          'jpeg_url': 'https://moe.example/2.jpg',
          'sample_url': 'https://moe.example/2-sample.jpg',
          'rating': 's',
          'tags': 'sky',
        },
        {
          'id': 3,
          'sample_url': 'https://moe.example/3-sample.jpg',
          'rating': 's',
          'tags': 'sky',
        },
        {
          'id': 4,
          'file_url': 'https://moe.example/4.png',
          'is_banned': true,
          'rating': 's',
          'tags': 'sky',
        },
      ],
      config: moeConfig,
    );
    expect(moeItems.map((i) => i.hasVerifiedOriginal),
        [true, false, false, false]);

    const danConfig = CustomSourceConfig(
      id: 'dan',
      name: 'Dan',
      type: CustomSourceType.danbooru,
      host: 'dan.example',
    );
    final danItems = parseCustomDanbooruPosts(
      [
        {
          'id': 10,
          'file_ext': 'png',
          'file_url': 'https://dan.example/10.png',
          'large_file_url': 'https://dan.example/10-large.jpg',
          'rating': 'g',
          'tag_string': 'sky',
        },
        {
          'id': 11,
          'file_ext': 'jpg',
          'large_file_url': 'https://dan.example/11-large.jpg',
          'rating': 'g',
          'tag_string': 'sky',
        },
        {
          'id': 12,
          'file_ext': 'png',
          'file_url': 'https://dan.example/12.png',
          'downloadable': false,
          'rating': 'g',
          'tag_string': 'sky',
        },
      ],
      config: danConfig,
    );
    expect(danItems.map((i) => i.hasVerifiedOriginal), [true, false, false]);
  });

  test('CustomBooruFeedSource dispose 释放自有 client、不关闭注入 client 且不再请求',
      () async {
    const config = CustomSourceConfig(
      id: 'contract_custom',
      name: 'Contract Source',
      type: CustomSourceType.moebooru,
      host: 'booru.example.test',
    );
    final fake = _CloseTrackingHttpClient();
    await HttpOverrides.runZoned(() async {
      final source = CustomBooruFeedSource(config: config);
      source.dispose();
      source.dispose();
    }, createHttpClient: (_) => fake);
    expect(fake.closed, isTrue);

    final injected = _TrackingClient((_) async => http.Response('[]', 200));
    final source = CustomBooruFeedSource(config: config, client: injected);
    source.dispose();
    source.dispose();
    expect(injected.closed, isFalse);
    final page = await source.fetchPage();
    expect(page.items, isEmpty);
    expect(injected.requests, 0);
  });

  test('CustomBooruFeedSource 取消在途请求返回空页，随后仍可正常拉取', () async {
    const config = CustomSourceConfig(
      id: 'contract_custom',
      name: 'Contract Source',
      type: CustomSourceType.moebooru,
      host: 'booru.example.test',
    );
    final okResponse = http.Response(
      jsonEncode([
        {
          'id': 1,
          'file_url': 'https://booru.example.test/1.jpg',
          'sample_url': 'https://booru.example.test/1-sample.jpg',
          'file_ext': 'jpg',
          'rating': 's',
          'tags': 'sky',
        },
      ]),
      200,
      headers: {'content-type': 'application/json'},
    );
    final started = Completer<void>();
    final release = Completer<http.Response>();
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) {
        if (!started.isCompleted) started.complete();
        return release.future;
      }
      return okResponse;
    });
    addTearDown(client.close);
    final source = CustomBooruFeedSource(config: config, client: client);

    final pending = source.fetchPage();
    await started.future;
    source.cancelActiveRequests();
    release.complete(okResponse);
    final cancelled = await pending;
    expect(cancelled.items, isEmpty);

    final page = await source.fetchPage();
    expect(page.items, hasLength(1));
  });

  test('CustomBooruFeedSource 开启刷新轮转后支持 Gelbooru 0 基 pid 推进与空页回绕', () async {
    const config = CustomSourceConfig(
      id: 'gelbooru-rotate',
      name: 'Gelbooru',
      type: CustomSourceType.gelbooru,
      host: 'gelbooru.com',
    );
    var now = DateTime(2026, 12, 22, 12, 0, 0);
    final requestedPids = <String?>[];
    final client = MockClient((request) async {
      final pid = request.url.queryParameters['pid'];
      requestedPids.add(pid);
      if (pid == '2') {
        return http.Response('{"post":[]}', 200);
      }
      final idx = int.parse(pid ?? '0');
      return http.Response(
        jsonEncode({
          'post': [
            {
              'id': idx * 10 + 1,
              'file_url': 'https://img.gelbooru.com/${idx}a.jpg',
              'preview_url': 'https://img.gelbooru.com/${idx}a_thumb.jpg',
              'rating': 'general',
              'tags': 'sky',
            },
          ],
        }),
        200,
      );
    });
    addTearDown(client.close);

    final source = CustomBooruFeedSource(
      config: config,
      limit: 1,
      client: client,
      rotatePageOnRefresh: true,
      clock: () => now,
    );

    final first = await source.fetchPage();
    expect(first.items.single.id, 'custom:gelbooru-rotate:1');
    expect(first.nextCursor, '1');

    final second = await source.fetchPage();
    expect(second.items.single.id, 'custom:gelbooru-rotate:11');
    expect(second.nextCursor, '2');

    // pid=2 为空时自动在本次刷新回绕到 pid=0
    final third = await source.fetchPage();
    expect(third.items.single.id, 'custom:gelbooru-rotate:1');
    expect(requestedPids, ['0', '1', '2', '0']);
  });
}

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);

  final Future<http.Response> Function(http.BaseRequest request) _handler;
  int requests = 0;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    final response = await _handler(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      contentLength: response.bodyBytes.length,
    );
  }

  @override
  void close() {
    closed = true;
  }
}

class _CloseTrackingHttpClient implements HttpClient {
  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
