import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_webview_fetcher.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/shared/media_headers.dart';

void main() {
  group('Pixiv 排行榜解析', () {
    final rankingJson = {
      'contents': [
        {
          'illust_id': '111',
          'title': '星夜',
          'url':
              'https://i.pximg.net/c/240x480/img-master/img/2026/12/09/00/00/00/111_p0_master1200.jpg',
          'user_name': '画师A',
          'profile_img': 'https://i.pximg.net/user-profile/ranking.jpg',
          'tags': ['original', '風景'],
          'width': 1000,
          'height': 1400,
          'illust_content_type': {'sexual': 0},
        },
        {
          'illust_id': '112',
          'title': 'R-18 作品',
          'url':
              'https://i.pximg.net/c/240x480/img-master/img/2026/12/09/00/00/00/112_p0_square1200.jpg',
          'user_name': '画师B',
          'tags': ['R-18'],
          'illust_content_type': {'sexual': 1},
        },
      ],
    };

    test('解析榜单条目、原图地址与成人分级', () {
      final items = parsePixivRankingJson(rankingJson);
      expect(items, hasLength(2));
      expect(items[0].id, 'pixiv:111');
      expect(items[0].authorName, '画师A');
      expect(items[0].authorAvatarUrl,
          'https://i.pximg.net/user-profile/ranking.jpg');
      expect(items[0].tags, ['original', '風景']);
      expect(items[0].rating, ContentRating.general);
      expect(
        items[0].mediaUrl,
        'https://i.pximg.net/img-master/img/2026/12/09/00/00/00/111_p0_master1200.jpg',
      );
      expect(items[1].rating, ContentRating.adult);
      expect(items[1].authorAvatarUrl, isNull);
      expect(items[1].mediaUrl, contains('_master1200.jpg'));
      expect(items[1].displaySourceLabel, 'Pixiv 榜单');
    });

    test('R-18 榜模式强制把整榜标记为成人内容', () {
      final items = parsePixivRankingJson(rankingJson, includeR18: true);
      expect(items.every((i) => i.rating == ContentRating.adult), isTrue);
    });

    test('同页同作品保留首次次序，补齐元数据并收紧分级和屏蔽证据', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({
              'contents': [
                {
                  'illust_id': '90',
                  'url': 'https://i.pximg.net/img-master/90.jpg',
                  'tags': ['sky'],
                  'xRestrict': 0,
                },
                {
                  'illust_id': '20',
                  'url': 'https://i.pximg.net/img-master/20.jpg',
                },
                {
                  'illust_id': '90',
                  'url': 'https://i.pximg.net/img-master/other.jpg',
                  'tags': ['hidden_tag'],
                  'title': 'Poster',
                  'user_name': 'Example',
                  'profile_img': 'https://i.pximg.net/user-profile/90.jpg',
                  'illust_page_count': '3',
                  'xRestrict': 2,
                },
              ],
            }),
            200,
          ));
      addTearDown(client.close);
      final page = await PixivRankingFeedSource(client: client).fetchPage();
      expect(page.items.map((e) => e.id), ['pixiv:90', 'pixiv:20']);
      final merged = page.items.first;
      expect(merged.mediaUrl, endsWith('/90.jpg'));
      expect(merged.tags, ['sky', 'hidden_tag']);
      expect(merged.authorAvatarUrl, 'https://i.pximg.net/user-profile/90.jpg');
      expect(merged.title, 'Poster');
      expect(merged.pixivPageCount, 3);
      expect(merged.rating, ContentRating.adult);
      expect(merged.pixivXRestrict, 2);
      expect(merged.hasExplicitAdultRating, isFalse);
    });

    test('排行榜使用桌面 UA 请求 JSON 榜单', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/ranking.php');
        expect(request.url.queryParameters['format'], 'json');
        expect(request.headers['User-Agent'], contains('Macintosh'));
        expect(request.headers['User-Agent'], isNot(contains('Mobile')));
        return http.Response(
          jsonEncode(rankingJson),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final page = await PixivRankingFeedSource(client: client).fetchPage();
      expect(page.items.map((item) => item.id), ['pixiv:111', 'pixiv:112']);
    });
  });

  group('Pixiv 关注动态与热门解析', () {
    test('关注动态解析 tags 原文/英文译名、分级与 isLastPage', () {
      final decoded = jsonDecode(jsonEncode({
        'error': false,
        'body': {
          'page': {'isLastPage': false},
          'thumbnails': {
            'illust': [
              {
                'illustId': '2001',
                'illustTitle': '关注新作',
                'url':
                    'https://i.pximg.net/c/360x360_70/img-master/img/2026/12/08/00/00/00/2001_p0_square1200.jpg',
                'tags': [
                  'オリジナル',
                  {
                    'tag': '女の子',
                    'translation': {'en': 'girl'},
                  },
                ],
                'userName': '画师C',
                'profileImageUrl': 'https://i.pximg.net/avatar/c.jpg',
                'width': 800,
                'height': 1200,
                'sl': 2,
                'createDate': '2026-12-08T10:00:00+09:00',
              },
            ],
          },
        },
      }));

      final page = parsePixivFollowLatestJson(decoded);
      expect(page.hasNext, isTrue);
      expect(page.items, hasLength(1));
      final item = page.items.single;
      expect(item.authorName, '画师C');
      expect(item.authorAvatarUrl, 'https://i.pximg.net/avatar/c.jpg');
      expect(item.tags, containsAll(['オリジナル', '女の子', 'girl']));
      expect(item.rating, ContentRating.general);
      expect(item.displaySourceLabel, 'Pixiv 关注');
      expect(item.width, 800);
    });

    test('热门推荐兼容 body.illust 与 thumbnails.illust 两种字段', () {
      Map<String, Object?> illust(String id, String author) => {
            'illustId': id,
            'url': 'https://i.pximg.net/c/360x360_70/img-master/$id.jpg',
            'illustTitle': '热门',
            'userName': author,
            'profileImageUrl': 'https://i.pximg.net/avatar/$id.jpg',
            'tags': const ['original'],
          };

      final direct = parsePixivTopJson({
        'body': {
          'illust': [illust('3001', '画师D')],
        },
      });
      expect(direct.single.displaySourceLabel, 'Pixiv 热门');
      expect(direct.single.authorAvatarUrl, 'https://i.pximg.net/avatar/3001.jpg');

      final nested = parsePixivTopJson({
        'body': {
          'thumbnails': {
            'illust': [illust('3002', '画师E')],
          },
        },
      });
      expect(nested.single.id, 'pixiv:3002');
      expect(nested.single.authorAvatarUrl, 'https://i.pximg.net/avatar/3002.jpg');
    });
  });

  test('Pixiv R-18G 原始信号用于猎奇屏蔽', () {
    for (final key in ['xRestrict', 'xrestrict']) {
      final item = parsePixivIllustMap({
        'id': '1',
        'url': 'https://example.test/1.jpg',
        key: 2,
      })!;
      expect(item.pixivXRestrict, 2);
      expect(
          const ContentBlockPreferences(blockGuro: true).allows(item), isFalse);
    }
  });

  test('Pixiv 分级区分全年龄、R-15 和成人信号', () {
    ContentRating rating(Map<String, Object?> fields) => parsePixivIllustMap({
          'id': '1',
          'url': 'https://example.test/1.jpg',
          ...fields,
        })!
            .rating;
    expect(rating({'sl': 2}), ContentRating.general);
    expect(rating({'sl': 4}), ContentRating.sensitive);
    expect(
        rating({
          'tags': ['R-15']
        }),
        ContentRating.sensitive);
    expect(
        rating({
          'illust_content_type': {'sexual': 1}
        }),
        ContentRating.sensitive);
    expect(rating({'sl': 6}), ContentRating.adult);
    expect(
        rating({
          'xRestrict': 2,
          'tags': ['R-15']
        }),
        ContentRating.adult);
    expect(
        rating({
          'tags': ['R-18G']
        }),
        ContentRating.adult);
  });

  group('Pixiv 标签搜索源', () {
    test('按 s_tag_full 最新排序请求并解析分页', () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        if (request.url.queryParameters['p'] == '1') {
          return http.Response(
            jsonEncode({
              'body': {
                'illustManga': {
                  'lastPage': false,
                  'data': [
                    {
                      'id': '4001',
                      'title': '标签结果',
                      'url':
                          'https://i.pximg.net/c/360x360_70/img-master/4001.jpg',
                      'tags': ['original'],
                      'userName': '画师F',
                      'profileImageUrl':
                          'https://i.pximg.net/user-profile/search.jpg',
                      'xRestrict': 0,
                    },
                  ],
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'body': {
              'illustManga': {
                'lastPage': true,
                'data': [
                  {
                    'id': '4002',
                    'title': '第二页',
                    'url':
                        'https://i.pximg.net/c/360x360_70/img-master/4002.jpg',
                    'tags': ['original'],
                    'userName': '画师G',
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final source = PixivTagSearchFeedSource(
        word: 'original',
        pixivCookie: 'PHPSESSID=sess_xyz',
        client: client,
      );
      final first = await source.fetchPage();
      expect(first.items.single.id, 'pixiv:4001');
      expect(first.items.single.authorAvatarUrl,
          'https://i.pximg.net/user-profile/search.jpg');
      expect(first.nextCursor, '2');

      final uri = requests.first;
      expect(uri.path, '/ajax/search/artworks/original');
      expect(uri.queryParameters['word'], 'original');
      expect(uri.queryParameters['order'], 'date_d');
      expect(uri.queryParameters['mode'], 'all');
      expect(uri.queryParameters['s_mode'], 's_tag_full');
      expect(uri.queryParameters['p'], '1');

      final second = await source.fetchPage(cursor: first.nextCursor);
      expect(second.items.single.id, 'pixiv:4002');
      expect(second.nextCursor, isNull);
      expect(requests, hasLength(2));
    });

    test('401 提示登录态失效，403 提示风控或需要验证', () async {
      Future<FeedSourceException> failureFor(int status) async {
        final source = PixivTagSearchFeedSource(
          word: 'original',
          pixivCookie: 'PHPSESSID=expired',
          client: MockClient((_) async => http.Response('', status)),
        );
        try {
          await source.fetchPage();
        } on FeedSourceException catch (error) {
          return error;
        }
        fail('应当抛出 FeedSourceException');
      }

      final unauthorized = await failureFor(401);
      expect(unauthorized.message, contains('登录态已失效'));
      expect(unauthorized.httpStatus, 401);

      final forbidden = await failureFor(403);
      expect(forbidden.message, contains('拒绝访问'));
      expect(forbidden.message, contains('验证'));
      expect(forbidden.message, isNot(contains('登录态已失效')));
      expect(forbidden.httpStatus, 403);
    });
  });

  group('PixivHttpBridge 通道优先级', () {
    test('优先走 WebView fetch，成功时不回退 http', () async {
      var webCalls = 0;
      var httpCalls = 0;
      final bridge = PixivHttpBridge(
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('{"from":"http"}', 200);
        }),
        webViewFetch: (url) async {
          webCalls++;
          expect(url, 'https://www.pixiv.net/ajax/top/illust?mode=all');
          return const PixivHttpResponse(
            statusCode: 200,
            body: '{"from":"webview"}',
          );
        },
      );

      final response = await bridge.get('/ajax/top/illust?mode=all');
      expect(response.body, '{"from":"webview"}');
      expect(webCalls, 1);
      expect(httpCalls, 0);
      expect(bridge.usesWebView, isTrue);
    });

    test('WebView 失败时回退 http，并携带浏览器 UA、Referer 与 Cookie', () async {
      http.Request? captured;
      final bridge = PixivHttpBridge(
        client: MockClient((request) async {
          captured = request;
          return http.Response('{"from":"http"}', 200);
        }),
        webViewFetch: (url) async => throw StateError('webview offline'),
      );

      final response = await bridge.get(
        '/ajax/follow_latest/illust?p=1',
        cookie: 'PHPSESSID=sess_xyz',
      );
      expect(response.body, '{"from":"http"}');
      expect(captured, isNotNull);
      expect(captured!.headers['User-Agent'], pixivApiUserAgent);
      expect(captured!.headers['Referer'], pixivWebReferer);
      expect(captured!.headers['Cookie'], 'PHPSESSID=sess_xyz');
      expect(response.viaWebView, isFalse);
    });

    test('WebView 结果标记来源，并区分 401 与 403', () async {
      Future<PixivHttpResponse> responseFor(int status) => PixivHttpBridge(
            client: MockClient((_) async => http.Response('', 500)),
            webViewFetch: (_) async => PixivHttpResponse(
              statusCode: status,
              body: '',
            ),
          ).get('/ajax/top/illust');

      final unauthorized = await responseFor(401);
      expect(unauthorized.viaWebView, isTrue);
      expect(unauthorized.isUnauthorized, isTrue);
      expect(unauthorized.isForbidden, isFalse);
      expect(unauthorized.isAuthFailure, isTrue);

      final forbidden = await responseFor(403);
      expect(forbidden.isForbidden, isTrue);
      expect(forbidden.isUnauthorized, isFalse);
      expect(forbidden.isAuthFailure, isTrue);
    });

    test('WebView 里的同源 fetch 先校验当前文档源', () {
      // 跨源时返回 -1，让 Dart 侧重建会话而不是拿到浏览器错误信息。
      expect(pixivFetchFunctionBody, contains('window.location.origin'));
      expect(pixivFetchFunctionBody, contains('origin_mismatch'));
      expect(pixivFetchFunctionBody, contains('status: -1'));
      expect(pixivFetchFunctionBody, contains("referrer: 'https://www.pixiv.net/'"));
    });
  });

  group('Pixiv Cookie 同步与来源构建', () {
    test('首次同步 PHPSESSID 自动开启 Pixiv 关注/热门/榜单频道', () async {
      final store = SourcesStore.memory();
      expect(store.prefs.hasPixivSession, isFalse);

      final first = await applyPixivCookie(
        store,
        'PHPSESSID=sess_abc; other=1',
      );
      expect(first, isTrue);
      expect(store.prefs.hasPixivSession, isTrue);
      expect(store.prefs.enablePixivFollowLatest, isTrue);
      expect(store.prefs.enablePixivTop, isTrue);
      expect(store.prefs.enablePixivRanking, isTrue);

      // 相同 Cookie 不重复写，也不重复提示。
      expect(
        await applyPixivCookie(store, 'PHPSESSID=sess_abc; other=1'),
        isFalse,
      );
      // 没有 PHPSESSID 的 Cookie 不覆盖已有登录态。
      expect(await applyPixivCookie(store, 'other=2'), isFalse);
      expect(store.prefs.hasPixivSession, isTrue);
    });

    test('buildSources 只有在有登录态时才加入 Pixiv 频道', () async {
      final withoutSession = SourcesPreferences(
        enablePixivFollowLatest: true,
        enablePixivTop: true,
        enablePixivRanking: true,
      );
      expect(
        withoutSession.buildSources().whereType<PixivTopFeedSource>(),
        isEmpty,
      );

      final withSession = withoutSession.copyWith(pixivCookie: 'PHPSESSID=s');
      final sources = withSession.buildSources();
      expect(sources.whereType<PixivFollowLatestFeedSource>(), hasLength(1));
      expect(sources.whereType<PixivTopFeedSource>(), hasLength(1));
      expect(sources.whereType<PixivRankingFeedSource>(), hasLength(1));
      expect(withSession.summary, contains('Pixiv 关注动态'));
    });

    test('标签搜索只构建 Pixiv 标签源和已启用的 Booru', () async {
      final prefs = SourcesPreferences(
        pixivCookie: 'PHPSESSID=s',
        enableDanbooru: true,
        enableSakugabooru: true,
        enablePixivFollowLatest: true,
      );
      final sources = prefs.buildTagSearchSources('original');
      expect(sources.whereType<PixivTagSearchFeedSource>(), hasLength(1));
      expect(sources.whereType<DanbooruFeedSource>(), hasLength(1));
      expect(sources, hasLength(3));

      final anonymous = const SourcesPreferences(
        enableDanbooru: true,
      ).buildTagSearchSources('original');
      expect(anonymous.whereType<PixivTagSearchFeedSource>(), isEmpty);
      expect(anonymous.whereType<DanbooruFeedSource>(), hasLength(1));
    });

    test('发现页全部来源标签筛查合并浏览频道与 Pixiv 标签源并按键去重', () {
      const prefs = SourcesPreferences(
        pixivCookie: 'PHPSESSID=s',
        enableDanbooru: true,
        enableSakugabooru: true,
        enablePixivFollowLatest: true,
        enablePixivTop: true,
        enablePixivRanking: true,
      );
      final sources = prefs.buildDiscoverTagSources(
        tagQuery: 'original -sketch',
        pixivWord: 'original',
      );
      final keys = sources.map((source) => source.key).toList();
      expect(keys.toSet(), hasLength(keys.length), reason: '同 key 不应重复请求');
      expect(
        keys,
        containsAll([
          'pixiv:tag_search:オリジナル',
          'pixiv:follow_latest',
          'pixiv:top',
          'pixiv:ranking:daily:sfw',
          'danbooru',
          'sakugabooru',
        ]),
      );

      // Booru 实际远端查询保留排除项。
      expect(
        sources.whereType<DanbooruFeedSource>().single.tags,
        'original -sketch',
      );
      expect(
        sources.whereType<SakugabooruFeedSource>().single.tags,
        'original -sketch',
      );

      // 纯排除没有可发送的正向词，不构造 Pixiv 全站标签检索。
      final excludeOnly = prefs.buildDiscoverTagSources(
        tagQuery: '-sketch',
        pixivWord: '',
      );
      expect(excludeOnly.whereType<PixivTagSearchFeedSource>(), isEmpty);

      // 未登录只保留真实启用的来源，不伪造 Pixiv 结果。
      final anonymous = const SourcesPreferences(enableDanbooru: true)
          .buildDiscoverTagSources(
        tagQuery: 'original',
        pixivWord: 'original',
      );
      expect(anonymous.whereType<PixivTagSearchFeedSource>(), isEmpty);
      expect(anonymous.map((source) => source.key).toList(), ['danbooru']);
    });

    test('发现页来源收集在登录后提供仅搜索频道 Pixiv 标签搜索', () {
      final loggedIn = collectDiscoverSourceOptions(
        prefs: const SourcesPreferences(
          pixivCookie: 'PHPSESSID=s',
          enablePixivFollowLatest: true,
        ),
      );
      expect(
        loggedIn.any((o) => o.kind == DiscoverSourceKind.pixivTagSearch),
        isTrue,
      );

      final anonymous = collectDiscoverSourceOptions(
        prefs: const SourcesPreferences(enableDanbooru: true),
      );
      expect(
        anonymous.any((o) => o.kind == DiscoverSourceKind.pixivTagSearch),
        isFalse,
      );
    });
  });

  group('Pixiv 来源生命周期', () {
    Map<String, Object?> illust(String id) => {
          'id': id,
          'illustId': id,
          'title': '生命周期测试',
          'url':
              'https://i.pximg.net/c/360x360_70/img-master/$id-square1200.jpg',
          'tags': ['original'],
          'userName': '画师',
          'xRestrict': 0,
        };

    http.Response okResponseFor(String kind) {
      final body = switch (kind) {
        'ranking' => {
            'contents': [
              {
                'illust_id': '9001',
                'title': '排行榜测试',
                'url':
                    'https://i.pximg.net/c/360x360_70/img-master/9001-square1200.jpg',
                'user_name': '画师',
                'tags': ['original'],
              },
            ],
          },
        'follow' => {
            'body': {
              'page': {'isLastPage': true},
              'thumbnails': {
                'illust': [illust('9002')],
              },
            },
          },
        'top' => {
            'body': {
              'illust': [illust('9003')],
            },
          },
        _ => {
            'body': {
              'illustManga': {
                'lastPage': true,
                'data': [illust('9004')],
              },
            },
          },
      };
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    final builders = <String, FeedSource Function(http.Client?)>{
      'ranking': (client) => PixivRankingFeedSource(
            pixivCookie: 'PHPSESSID=sess_xyz',
            client: client,
          ),
      'follow': (client) => PixivFollowLatestFeedSource(
            pixivCookie: 'PHPSESSID=sess_xyz',
            client: client,
          ),
      'top': (client) => PixivTopFeedSource(
            pixivCookie: 'PHPSESSID=sess_xyz',
            client: client,
          ),
      'tag': (client) => PixivTagSearchFeedSource(
            word: 'original',
            pixivCookie: 'PHPSESSID=sess_xyz',
            client: client,
          ),
    };

    test('dispose 释放自有 client、不关闭注入 client 且释放后不再请求', () async {
      for (final entry in builders.entries) {
        final ok = okResponseFor(entry.key);
        final fake = _PixivCloseTrackingHttpClient();
        await HttpOverrides.runZoned(() async {
          final source = entry.value(null);
          source.dispose();
          source.dispose();
        }, createHttpClient: (_) => fake);
        expect(fake.closed, isTrue, reason: entry.key);

        final injected = _PixivTrackingClient((_) async => ok);
        final source = entry.value(injected);
        source.dispose();
        source.dispose();
        expect(injected.closed, isFalse, reason: entry.key);
        final page = await source.fetchPage();
        expect(page.items, isEmpty, reason: entry.key);
        expect(injected.requests, 0, reason: entry.key);
      }
    });

    test('取消在途请求返回空页，随后仍可正常拉取', () async {
      for (final entry in builders.entries) {
        final ok = okResponseFor(entry.key);
        final started = Completer<void>();
        final release = Completer<http.Response>();
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          if (calls == 1) {
            if (!started.isCompleted) started.complete();
            return release.future;
          }
          return ok;
        });
        addTearDown(client.close);
        final source = entry.value(client);

        final pending = source.fetchPage();
        await started.future;
        source.cancelActiveRequests();
        release.complete(ok);
        final cancelled = await pending;
        expect(cancelled.items, isEmpty, reason: entry.key);

        final page = await source.fetchPage();
        expect(page.items, hasLength(1), reason: entry.key);
      }
    });

    test('PixivHttpBridge dispose 只关闭自有 client', () async {
      final fake = _PixivCloseTrackingHttpClient();
      await HttpOverrides.runZoned(() async {
        final bridge = PixivHttpBridge();
        bridge.dispose();
        bridge.dispose();
      }, createHttpClient: (_) => fake);
      expect(fake.closed, isTrue);

      final injected = _PixivTrackingClient(
        (_) async => http.Response('{}', 200),
      );
      final bridge = PixivHttpBridge(client: injected);
      bridge.dispose();
      bridge.dispose();
      expect(injected.closed, isFalse);
    });

    test('Pixiv 取消后迟到的 WebView 失败绝不启动带 Cookie 的 HTTP 回退', () async {
      final webStarted = Completer<void>();
      final webRelease = Completer<PixivHttpResponse>();
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{"contents":[]}', 200);
      });
      addTearDown(client.close);
      final bridge = PixivHttpBridge(
        client: client,
        webViewFetch: (_) {
          if (!webStarted.isCompleted) webStarted.complete();
          return webRelease.future;
        },
      );
      final source = PixivRankingFeedSource(
        pixivCookie: 'PHPSESSID=secret_session',
        bridge: bridge,
      );

      final pending = source.fetchPage();
      await webStarted.future;
      source.cancelActiveRequests();
      webRelease.completeError(StateError('late webview failure'));

      final cancelled = await pending;
      expect(cancelled.items, isEmpty);
      expect(httpCalls, 0);
    });

    test('Pixiv 外层超时触发 abort 后即使代际仍有效且 WebView 迟到失败也不发起带 Cookie 的 HTTP 回退',
        () async {
      final webStarted = Completer<void>();
      final webRelease = Completer<PixivHttpResponse>();
      final abort = Completer<void>();
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        return http.Response('{"contents":[]}', 200);
      });
      addTearDown(client.close);
      final bridge = PixivHttpBridge(
        client: client,
        webViewFetch: (_) {
          if (!webStarted.isCompleted) webStarted.complete();
          return webRelease.future;
        },
      );

      final pending = bridge.get(
        '/ranking.php?mode=daily&format=json&p=1',
        cookie: 'PHPSESSID=secret_session',
        // 模拟外层 20s 超时触发 abort，但请求代际（stillNeeded）仍为 true。
        stillNeeded: () => true,
        abortTrigger: abort.future,
      );
      await webStarted.future;
      abort.complete();
      await expectLater(pending, throwsA(isA<http.RequestAbortedException>()));

      // 迟到的 WebView 失败不得触发带 Cookie 的 HTTP 回退。
      webRelease.completeError(StateError('late webview failure after timeout'));
      await Future<void>.delayed(Duration.zero);
      expect(httpCalls, 0);
    });
  });

  group('媒体请求头', () {
    test('i.pximg.net 自动带 Pixiv Referer 与 Hako UA', () {
      final headers = networkMediaHeaders(
        mediaUrl: 'https://i.pximg.net/img-master/a.jpg',
        pageUrl: 'https://www.pixiv.net/artworks/1',
      );
      expect(headers['Referer'], pixivWebReferer);
      expect(headers['User-Agent'], hakoUserAgent);
    });

    test('其他站点使用 Hako UA 与作品页 Referer', () {
      final headers = networkMediaHeaders(
        mediaUrl: 'https://cdn.example.test/a.jpg',
        pageUrl: 'https://example.test/posts/1',
      );
      expect(headers['Referer'], 'https://example.test/posts/1');
      expect(headers['User-Agent'], 'hako/0.1 (personal anime archive)');
    });
  });
}

class _PixivTrackingClient extends http.BaseClient {
  _PixivTrackingClient(this._handler);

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

class _PixivCloseTrackingHttpClient implements HttpClient {
  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
