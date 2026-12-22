import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_source_session_vault.dart';

void main() {
  group('parseArtistProfileUrl', () {
    test('自动识别 X / Pixiv / Bluesky / Danbooru / Moebooru / Gelbooru 作者主页', () {
      final x1 = parseArtistProfileUrl('https://x.com/mika_pikazo/media');
      expect(x1?.platform, ArtistPlatform.x);
      expect(x1?.identifier, 'mika_pikazo');
      expect(x1?.displayBadge, 'X · @mika_pikazo');

      final x2 = parseArtistProfileUrl('@askziye');
      expect(x2?.platform, ArtistPlatform.x);
      expect(x2?.identifier, 'askziye');

      final pixiv = parseArtistProfileUrl(
          'https://www.pixiv.net/en/users/1039353/illustrations');
      expect(pixiv?.platform, ArtistPlatform.pixiv);
      expect(pixiv?.identifier, '1039353');

      final bsky =
          parseArtistProfileUrl('https://bsky.app/profile/artist.bsky.social');
      expect(bsky?.platform, ArtistPlatform.bluesky);
      expect(bsky?.identifier, 'artist.bsky.social');

      final dan = parseArtistProfileUrl(
        'https://danbooru.donmai.us/posts?tags=wlop',
      );
      expect(dan?.platform, ArtistPlatform.danbooru);
      expect(dan?.identifier, 'wlop');

      final moe = parseArtistProfileUrl('https://yande.re/post?tags=kantoku');
      expect(moe?.platform, ArtistPlatform.moebooru);
      expect(moe?.identifier, 'kantoku');

      final gel = parseArtistProfileUrl(
        'https://safebooru.org/index.php?page=post&s=list&tags=mika_pikazo',
      );
      expect(gel?.platform, ArtistPlatform.gelbooru);
      expect(gel?.identifier, 'mika_pikazo');
    });

    test('拦截非用户主页链接（单条推文、保留路径、未知站点）', () {
      expect(parseArtistProfileUrl('https://x.com/home'), isNull);
      expect(
        parseArtistProfileUrl('https://x.com/artist/status/123456789'),
        isNull,
      );
      expect(
        parseArtistProfileUrl('https://bsky.app/profile/a.bsky.social/post/1'),
        isNull,
      );
      expect(parseArtistProfileUrl('https://example.com/artist'), isNull);
      expect(parseArtistProfileUrl('   '), isNull);
    });
  });

  group('XArtistFeedSource 双通道拉取（登录态 + RSSHub/Nitter 镜像）', () {
    final artist = parseArtistProfileUrl('https://x.com/alice_art')!;

    test('buildXMirrorFeedUri 自动适配 Nitter、RSSHub 与自定义占位符模板', () {
      expect(
        buildXMirrorFeedUri('nitter.net', 'alice_art').toString(),
        'https://nitter.net/alice_art/rss',
      );
      expect(
        buildXMirrorFeedUri('https://rsshub.app', 'alice_art').toString(),
        'https://rsshub.app/twitter/user/alice_art',
      );
      expect(
        buildXMirrorFeedUri(
          'https://mirror.local/x/{handle}/feed.xml',
          'alice_art',
        ).toString(),
        'https://mirror.local/x/alice_art/feed.xml',
      );
    });

    test('仅配置 Nitter/RSSHub 镜像时正确解析图片与视频 RSS', () async {
      const rssXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>New sketch #original</title>
    <link>https://x.com/alice_art/status/101</link>
    <guid>101</guid>
    <pubDate>2026-12-09T10:00:00Z</pubDate>
    <description><![CDATA[<p>Hello #anime</p><img src="https://pbs.twimg.com/media/img1.jpg" /><video src="https://video.twimg.com/clip1.mp4"></video>]]></description>
  </item>
</channel></rss>
''';
      final client = MockClient((req) async {
        expect(req.url.toString(), 'https://nitter.example/alice_art/rss');
        return http.Response(rssXml, 200);
      });
      final source = XArtistFeedSource(
        artist: artist,
        mirrorHost: 'nitter.example',
        client: client,
      );
      final page = await source.fetchPage();
      expect(page.items, hasLength(2));
      expect(page.items.any((i) => i.kind == MediaKind.video), isTrue);
      expect(page.items.any((i) => i.kind == MediaKind.image), isTrue);
      expect(page.items.first.displaySourceLabel, 'X · @alice_art');
      expect(page.items.first.tags, containsAll(['original', 'anime']));
    });

    test('配置登录态 Cookie 时携带 x-csrf-token 拉取，失败时自动回退到镜像', () async {
      final calls = <Uri>[];
      final client = MockClient((req) async {
        calls.add(req.url);
        if (req.url.host == 'x.com') {
          expect(req.headers['x-csrf-token'], 'token123');
          return http.Response('Unauthorized', 401);
        }
        return http.Response(
          '<rss><channel><item><title>Fallback</title><link>https://x.com/alice_art/status/202</link><description>&lt;img src="https://pbs.twimg.com/media/fb.jpg"/&gt;</description></item></channel></rss>',
          200,
        );
      });

      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        mirrorHost: 'rsshub.local',
        client: client,
      );
      final page = await source.fetchPage();
      expect(calls, hasLength(2));
      expect(calls.first.host, 'x.com');
      expect(
          calls.last.toString(), 'https://rsshub.local/twitter/user/alice_art');
      expect(page.items, hasLength(1));
      expect(page.items.first.mediaUrl, 'https://pbs.twimg.com/media/fb.jpg');
      expect(page.items.first.authorAvatarUrl, isNull);
    });

    test('登录态成功返回 JSON 时直接解析推文媒体与视频流', () async {
      final payload = jsonEncode([
        {
          'id_str': '999',
          'full_text': 'Work #mecha',
          'created_at': '2026-12-09T12:00:00Z',
          'user': {
            'name': 'Alice',
            'screen_name': 'alice_art',
            'profile_image_url_https':
                'https://pbs.twimg.com/profile_images/42/avatar.png',
          },
          'extended_entities': {
            'media': [
              {
                'type': 'photo',
                'media_url_https': 'https://pbs.twimg.com/media/a.png',
                'original_info': {'width': 1200, 'height': 1600},
              },
              {
                'type': 'video',
                'media_url_https': 'https://pbs.twimg.com/thumb.jpg',
                'video_info': {
                  'variants': [
                    {
                      'content_type': 'video/mp4',
                      'bitrate': 832000,
                      'url': 'https://video.twimg.com/high.mp4',
                    },
                  ],
                },
              },
            ],
          },
        },
      ]);
      final client = MockClient((_) async => http.Response(payload, 200));
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        client: client,
      );
      final page = await source.fetchPage();
      expect(page.items, hasLength(2));
      expect(page.items[0].width, 1200);
      expect(page.items[1].kind, MediaKind.video);
      expect(page.items[1].mediaUrl, 'https://video.twimg.com/high.mp4');
      expect(page.items.map((item) => item.authorAvatarUrl),
          everyElement('https://pbs.twimg.com/profile_images/42/avatar.png'));
    });

    test('未同步登录态也未填镜像时抛出 notConfigured 提示', () async {
      final source = XArtistFeedSource(artist: artist);
      expect(
        () => source.fetchPage(),
        throwsA(
          isA<FeedSourceException>().having((e) => e.notConfigured, 'nc', true),
        ),
      );
    });

    test('登录态接口 302 跨域跳转时绝不把 Cookie 或 x-csrf-token 发往第三方', () async {
      for (final location in [
        'https://evil.example/steal',
        '//evil.example/steal',
        'https://x.com.evil.example/steal',
        'http://x.com/steal',
        'https://x.com:8443/steal',
        'https://user:pass@x.com/steal',
      ]) {
        final requested = <Uri>[];
        final client = MockClient((req) async {
          requested.add(req.url);
          if (req.url.host == 'x.com') {
            expect(req.headers['Cookie'], 'auth_token=abc; ct0=token123');
            expect(req.headers['x-csrf-token'], 'token123');
            expect(req.followRedirects, isFalse);
            return http.Response(
              '',
              302,
              headers: {'location': location},
            );
          }
          return http.Response('leaked', 200);
        });
        addTearDown(client.close);
        final source = XArtistFeedSource(
          artist: artist,
          xCookie: 'auth_token=abc; ct0=token123',
          client: client,
        );

        await expectLater(
          source.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.kind, 'kind', FeedFailureKind.accessDenied)
                .having((e) => e.message, 'message', contains('跨域')),
          ),
        );
        expect(requested, hasLength(1), reason: location);
        expect(
          requested.every(
            (uri) => uri.host == 'x.com' && uri.scheme == 'https',
          ),
          isTrue,
          reason: location,
        );
      }
    });

    test('登录态接口跨域跳转被拒后回退镜像，镜像请求不带登录凭据', () async {
      final captured = <Uri, Map<String, String>>{};
      final client = MockClient((req) async {
        captured[req.url] = Map<String, String>.of(req.headers);
        if (req.url.host == 'x.com') {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://evil.example/steal'},
          );
        }
        if (req.url.host == 'rsshub.local') {
          return http.Response(
            '<rss><channel><item><title>Fallback</title><link>https://x.com/alice_art/status/1</link><description>&lt;img src="https://pbs.twimg.com/media/fb.jpg"/&gt;</description></item></channel></rss>',
            200,
          );
        }
        return http.Response('leaked', 200);
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        mirrorHost: 'rsshub.local',
        client: client,
      );

      final page = await source.fetchPage();
      expect(page.items, hasLength(1));
      expect(
        captured.keys.any((uri) => uri.host == 'evil.example'),
        isFalse,
      );
      final mirror =
          captured[Uri.parse('https://rsshub.local/twitter/user/alice_art')]!;
      expect(mirror.containsKey('Cookie'), isFalse);
      expect(mirror.containsKey('x-csrf-token'), isFalse);
    });

    test('登录态接口仅同源 https://x.com 最多跟随 3 跳', () async {
      final requested = <Uri>[];
      final client = MockClient((req) async {
        requested.add(req.url);
        expect(req.url.host, 'x.com');
        expect(req.url.scheme, 'https');
        expect(req.headers['Cookie'], 'auth_token=abc; ct0=token123');
        expect(req.headers['x-csrf-token'], 'token123');
        if (requested.length == 1) {
          return http.Response(
            '',
            302,
            headers: {'location': '/i/api/1.1/statuses/hop2.json'},
          );
        }
        if (requested.length == 2) {
          return http.Response(
            '',
            302,
            headers: {'location': 'https://x.com/i/api/1.1/statuses/hop3.json'},
          );
        }
        if (requested.length == 3) {
          return http.Response(
            '',
            302,
            headers: {'location': '/i/api/1.1/statuses/final.json'},
          );
        }
        return http.Response('[]', 200);
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        client: client,
      );

      final page = await source.fetchPage();
      expect(page.items, isEmpty);
      expect(requested, hasLength(4));
    });

    test('登录态接口同源重定向超过 3 跳后拒绝', () async {
      final requested = <Uri>[];
      final client = MockClient((req) async {
        requested.add(req.url);
        return http.Response(
          '',
          302,
          headers: {'location': '/i/api/1.1/statuses/next.json'},
        );
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        client: client,
      );

      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', FeedFailureKind.accessDenied)
              .having((e) => e.message, 'message', contains('次数过多')),
        ),
      );
      expect(requested, hasLength(4));
    });

    test('dispose 释放自有 client、不关闭注入 client 且释放后不再请求', () async {
      final fake = _ArtistCloseTrackingHttpClient();
      await HttpOverrides.runZoned(() async {
        final source = XArtistFeedSource(artist: artist);
        source.dispose();
        source.dispose();
      }, createHttpClient: (_) => fake);
      expect(fake.closed, isTrue);

      final injected = _ArtistTrackingClient(
        (_) async => http.Response('<rss><channel></channel></rss>', 200),
      );
      final source = XArtistFeedSource(
        artist: artist,
        mirrorHost: 'nitter.example',
        client: injected,
      );
      source.dispose();
      source.dispose();
      expect(injected.closed, isFalse);
      final page = await source.fetchPage();
      expect(page.items, isEmpty);
      expect(injected.requests, 0);
    });

    test('取消在途镜像请求返回空页，随后仍可正常拉取', () async {
      const rss = '''
<rss version="2.0"><channel>
  <item>
    <title>Cancel fixture</title>
    <link>https://x.com/alice_art/status/303</link>
    <guid>303</guid>
    <pubDate>2026-12-09T10:00:00Z</pubDate>
    <description><![CDATA[<img src="https://pbs.twimg.com/media/cancel.jpg" />]]></description>
  </item>
</channel></rss>
''';
      final started = Completer<void>();
      final release = Completer<http.Response>();
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) {
          if (!started.isCompleted) started.complete();
          return release.future;
        }
        return http.Response(rss, 200);
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        mirrorHost: 'nitter.example',
        client: client,
      );

      final pending = source.fetchPage();
      await started.future;
      source.cancelActiveRequests();
      release.complete(http.Response(rss, 200));
      final cancelled = await pending;
      expect(cancelled.items, isEmpty);

      final page = await source.fetchPage();
      expect(page.items, hasLength(1));
    });

    test('取消在途会话请求返回空页且不回退镜像', () async {
      final started = Completer<void>();
      final release = Completer<http.Response>();
      final hosts = <String>[];
      final client = MockClient((req) async {
        hosts.add(req.url.host);
        if (hosts.length == 1) {
          if (!started.isCompleted) started.complete();
          return release.future;
        }
        return http.Response('[]', 200);
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        mirrorHost: 'rsshub.local',
        client: client,
      );

      final pending = source.fetchPage();
      await started.future;
      source.cancelActiveRequests();
      release.complete(http.Response('[]', 200));
      final cancelled = await pending;
      expect(cancelled.items, isEmpty);
      expect(hosts, ['x.com']);
    });
  });

  group('PixivArtistFeedSource', () {
    final artist = parseArtistProfileUrl('https://www.pixiv.net/users/42')!;

    test('携带同步的 PHPSESSID 与 Referer 拉取作者作品', () async {
      final client = MockClient((req) async {
        expect(req.headers['Cookie'], contains('PHPSESSID=sess_xyz'));
        expect(req.headers['Referer'], 'https://www.pixiv.net/users/42');
        if (req.url.path.endsWith('/profile/all')) {
          return http.Response(
            jsonEncode({
              'body': {
                'illusts': {'1002': null, '1001': null},
              },
            }),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'body': {
                'works': {
                  '1002': {
                    'id': '1002',
                    'title': '星夜',
                    'pageCount': '3',
                    'userName': '画师A',
                    'profileImageUrl':
                        'https://i.pximg.net/user-profile/42.jpg',
                    'url': 'https://i.pximg.net/img-master/1002.jpg',
                    'tags': ['original', 'sky', 'R-15'],
                    'xRestrict': 0,
                    'width': 1000,
                    'height': 1400,
                    'createDate': '2026-12-09T09:00:00Z',
                  },
                },
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final source = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        client: client,
      );
      final page = await source.fetchPage();
      expect(page.items, hasLength(1));
      expect(page.items.first.source, SourceId.custom);
      expect(page.items.first.displaySourceLabel, 'Pixiv');
      expect(page.items.first.authorName, '画师A');
      expect(page.items.first.pixivPageCount, 3);
      expect(page.items.first.authorAvatarUrl,
          'https://i.pximg.net/user-profile/42.jpg');
      expect(page.items.first.tags, ['original', 'sky', 'R-15']);
      expect(page.items.first.rating, ContentRating.sensitive);
    });

    test('注入 PixivHttpBridge(webViewFetch) 时优先走 WebView 通道', () async {
      final fetchedUrls = <String>[];
      final bridge = PixivHttpBridge(
        client: MockClient((req) async {
          fail('不应回退到 http 通道：${req.url}');
        }),
        webViewFetch: (url) async {
          fetchedUrls.add(url);
          if (url.contains('/profile/all')) {
            return PixivHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'body': {
                  'illusts': {'2001': null},
                },
              }),
            );
          }
          return PixivHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'body': {
                'works': {
                  '2001': {
                    'id': '2001',
                    'title': 'WebView 作品',
                    'userName': '画师B',
                    'url': 'https://i.pximg.net/img-master/2001.jpg',
                    'tags': ['wv'],
                    'xRestrict': 0,
                    'width': 800,
                    'height': 1200,
                    'createDate': '2026-12-10T00:00:00Z',
                  },
                },
              },
            }),
          );
        },
      );

      final source = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        bridge: bridge,
      );
      final page = await source.fetchPage();
      expect(bridge.usesWebView, isTrue);
      expect(fetchedUrls, hasLength(2));
      expect(fetchedUrls.first, contains('/ajax/user/42/profile/all'));
      expect(fetchedUrls.last, contains('/ajax/user/42/profile/illusts'));
      expect(page.items, hasLength(1));
      expect(page.items.first.title, 'WebView 作品');
    });

    test('dispose 释放自有 bridge/client、不关闭注入资源且释放后不再请求', () async {
      final fake = _ArtistCloseTrackingHttpClient();
      await HttpOverrides.runZoned(() async {
        final source = PixivArtistFeedSource(
          artist: artist,
          pixivCookie: 'PHPSESSID=sess_xyz',
        );
        source.dispose();
        source.dispose();
      }, createHttpClient: (_) => fake);
      expect(fake.closed, isTrue);

      final injected = _ArtistTrackingClient(
        (_) async => http.Response('{"body":{"illusts":{}}}', 200),
      );
      final withClient = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        client: injected,
      );
      withClient.dispose();
      withClient.dispose();
      expect(injected.closed, isFalse);
      final page = await withClient.fetchPage();
      expect(page.items, isEmpty);
      expect(injected.requests, 0);

      final bridgeClient = _ArtistTrackingClient(
        (_) async => http.Response('{"body":{"illusts":{}}}', 200),
      );
      final bridge = PixivHttpBridge(client: bridgeClient);
      final withBridge = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        bridge: bridge,
      );
      withBridge.dispose();
      withBridge.dispose();
      bridge.dispose();
      expect(bridgeClient.closed, isFalse);
      final bridgePage = await withBridge.fetchPage();
      expect(bridgePage.items, isEmpty);
      expect(bridgeClient.requests, 0);
    });

    test('取消在途请求返回空页，随后仍可正常拉取', () async {
      final started = Completer<void>();
      final release = Completer<http.Response>();
      var profileCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/profile/all')) {
          profileCalls++;
          if (profileCalls == 1) {
            if (!started.isCompleted) started.complete();
            return release.future;
          }
          return http.Response(
            jsonEncode({
              'body': {
                'illusts': {'1001': null},
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'body': {
              'works': {
                '1001': {
                  'id': '1001',
                  'title': '恢复作品',
                  'userName': '画师A',
                  'url': 'https://i.pximg.net/img-master/1001.jpg',
                  'tags': ['original'],
                  'xRestrict': 0,
                },
              },
            },
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final source = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        client: client,
      );

      final pending = source.fetchPage();
      await started.future;
      source.cancelActiveRequests();
      release.complete(
        http.Response(
          jsonEncode({
            'body': {
              'illusts': {'1001': null},
            },
          }),
          200,
        ),
      );
      final cancelled = await pending;
      expect(cancelled.items, isEmpty);

      final page = await source.fetchPage();
      expect(page.items, hasLength(1));
    });

    test('取消后迟到的网络异常被静默丢弃，当前活跃请求的真实错误仍正常抛出', () async {
      final started = Completer<void>();
      final release = Completer<http.Response>();
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) {
          if (!started.isCompleted) started.complete();
          return release.future;
        }
        throw http.ClientException('active network failure');
      });
      addTearDown(client.close);
      final source = PixivArtistFeedSource(
        artist: artist,
        pixivCookie: 'PHPSESSID=sess_xyz',
        client: client,
      );

      final pending = source.fetchPage();
      await started.future;
      source.cancelActiveRequests();
      release.completeError(http.ClientException('stale late error'));
      final cancelled = await pending;
      expect(cancelled.items, isEmpty);

      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', FeedFailureKind.network),
        ),
      );
    });
  });

  group('SourcesStore 与 SourcesSettingsPage 集成', () {
    test('followedArtists 与 X/Pixiv 配置持久化并构建对应 FeedSource', () async {
      final dir = await Directory.systemTemp.createTemp('hako_artist_follow_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/sources.json');
      final vault = MemorySourceSessionVault();

      final store =
          SourcesStore(resolveFile: () async => file, sessionVault: vault);
      final xArtist = parseArtistProfileUrl('https://x.com/demo_x')!;
      final bskyArtist =
          parseArtistProfileUrl('https://bsky.app/profile/demo.bsky.social')!;
      final danArtist =
          parseArtistProfileUrl('https://danbooru.donmai.us/posts?tags=wlop')!;

      await store.update(
        SourcesPreferences(
          followedArtists: [xArtist, bskyArtist, danArtist],
          xMirrorHost: 'nitter.example',
          xCookie: 'auth_token=a; ct0=b',
          pixivCookie: 'PHPSESSID=p1',
        ),
      );

      final reloaded =
          SourcesStore(resolveFile: () async => file, sessionVault: vault);
      await reloaded.load();
      expect(reloaded.prefs.followedArtists, hasLength(3));
      expect(reloaded.prefs.hasXSession, isTrue);
      expect(reloaded.prefs.hasPixivSession, isTrue);
      expect(reloaded.prefs.xMirrorHost, 'nitter.example');

      final sources = reloaded.prefs.buildSources();
      expect(sources.whereType<XArtistFeedSource>(), hasLength(1));
      expect(sources.whereType<BlueskyFeedSource>(), hasLength(1));
      expect(sources.whereType<CustomBooruFeedSource>(), hasLength(1));
    });

    testWidgets('在订阅源设置页粘贴作者主页链接即可关注、开关和删除', (tester) async {
      final store = SourcesStore.memory();
      await tester.pumpWidget(
        MaterialApp(home: SourcesSettingsPage(store: store)),
      );
      await tester.pumpAndSettle();

      final urlField = find.byType(TextField).first;
      await tester.enterText(urlField, 'https://x.com/mika_pikazo');
      await tester.pumpAndSettle();
      expect(find.text('已识别：X · @mika_pikazo'), findsOneWidget);

      await tester.tap(find.text('关注'));
      await tester.pumpAndSettle();
      expect(store.prefs.followedArtists, hasLength(1));
      expect(find.text('X · @mika_pikazo'), findsOneWidget);

      await tester.tap(find.byTooltip('取消关注'));
      await tester.pumpAndSettle();
      expect(store.prefs.followedArtists, isEmpty);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('画师来源错误脱敏', () {
    const injected = '127.0.0.1:7890 private-contract-token';

    test('X 会话与镜像失败不泄露原始异常或私网镜像地址', () async {
      final artist = parseArtistProfileUrl('https://x.com/alice_art')!;
      final cases = <(Object, FeedFailureKind)>[
        (TimeoutException(injected), FeedFailureKind.timeout),
        (http.ClientException(injected), FeedFailureKind.network),
      ];
      for (final (error, kind) in cases) {
        final sessionClient = MockClient((_) => throw error);
        addTearDown(sessionClient.close);
        final sessionSource = XArtistFeedSource(
          artist: artist,
          xCookie: 'auth_token=abc; ct0=token123',
          client: sessionClient,
        );
        await expectLater(
          sessionSource.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );

        final mirrorClient = MockClient((_) => throw error);
        addTearDown(mirrorClient.close);
        final mirrorSource = XArtistFeedSource(
          artist: artist,
          mirrorHost: '127.0.0.1:7890',
          client: mirrorClient,
        );
        await expectLater(
          mirrorSource.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );

        final statusClient =
            MockClient((_) async => http.Response(injected, 503));
        addTearDown(statusClient.close);
        final statusSource = XArtistFeedSource(
          artist: artist,
          mirrorHost: '127.0.0.1:7890',
          client: statusClient,
        );
        await expectLater(
          statusSource.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.httpStatus, 'httpStatus', 503)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );
      }
    });

    test('Pixiv 画师作品读取失败不泄露原始异常', () async {
      final artist = parseArtistProfileUrl('https://www.pixiv.net/users/42')!;
      final cases = <(Object, FeedFailureKind)>[
        (TimeoutException(injected), FeedFailureKind.timeout),
        (http.ClientException(injected), FeedFailureKind.network),
      ];
      for (final (error, kind) in cases) {
        final client = MockClient((_) => throw error);
        addTearDown(client.close);
        final source = PixivArtistFeedSource(
          artist: artist,
          pixivCookie: 'PHPSESSID=sess_xyz',
          client: client,
        );
        await expectLater(
          source.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );
      }
    });

    test('X 会话响应体超过 4 MiB 时立即取消流并抛出脱敏解析错误', () async {
      final artist = parseArtistProfileUrl('https://x.com/alice_art')!;
      var cancelled = false;
      final client = MockClient.streaming((request, _) async {
        final controller = StreamController<List<int>>(
          onCancel: () {
            cancelled = true;
          },
        );
        return http.StreamedResponse(
          controller.stream,
          200,
          contentLength: 5 * 1024 * 1024,
        );
      });
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: artist,
        xCookie: 'auth_token=abc; ct0=token123',
        client: client,
      );

      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', FeedFailureKind.parseError),
        ),
      );
      expect(cancelled, isTrue);
    });
  });
}

class _ArtistTrackingClient extends http.BaseClient {
  _ArtistTrackingClient(this._handler);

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

class _ArtistCloseTrackingHttpClient implements HttpClient {
  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
