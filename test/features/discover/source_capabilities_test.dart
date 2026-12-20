import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/artist_feed_sources.dart';
import 'package:hako/features/discover/data/artist_profile_parser.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/deviantart_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/source_filter.dart';

class _CapabilityStubSource extends FeedSource {
  _CapabilityStubSource({
    required this.key,
    required this.capabilities,
  });

  @override
  final String key;

  @override
  final SourceCapabilities capabilities;

  @override
  SourceId get id => SourceId.custom;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async =>
      const FeedPage(items: []);
}

void main() {
  test('展示类别和当前保序状态参与相等性与哈希', () {
    const generic = SourceCapabilities();
    const social = SourceCapabilities(presentation: SourcePresentation.social);
    const ranked = SourceCapabilities(
      presentation: SourcePresentation.social,
      requiresSourceOrder: true,
    );
    expect(generic.presentation, SourcePresentation.unknown);
    expect({generic, social, ranked}, hasLength(3));
    expect(social, const SourceCapabilities(presentation: SourcePresentation.social));
    expect(defaultCapabilitiesFor(SourceId.danbooru).presentation,
        SourcePresentation.aggregate);
    expect(defaultCapabilitiesFor(SourceId.bluesky).presentation,
        SourcePresentation.social);
  });

  test('内建远端标签搜索只支持 Danbooru、Sakugabooru 和 Hanime 浏览频道', () {
    final options = [
      for (final source in SourceId.values)
        if (source != SourceId.custom) DiscoverSourceOption.builtIn(source),
    ];
    expect(
      options
          .where((option) => option.isRemoteTagSearchChannel)
          .map((option) => option.sourceId),
      unorderedEquals(
          [SourceId.danbooru, SourceId.sakugabooru, SourceId.hanime]),
    );
  });

  test('共享 custom 来源 ID 的频道独立决定标签检索能力', () {
    final tagSearch = DiscoverSourceOption.pixivTagSearch();
    final following = DiscoverSourceOption.pixivFollowLatest();
    final trending = DiscoverSourceOption.pixivTop();

    expect([tagSearch.sourceId, following.sourceId, trending.sourceId],
        everyElement(SourceId.custom));
    expect(tagSearch.isRemoteTagSearchChannel, isTrue);
    expect(following.isRemoteTagSearchChannel, isFalse);
    expect(trending.isRemoteTagSearchChannel, isFalse);
  });

  test('Hanime 两个频道共享在线播放限制，仅浏览频道提供在线书签操作', () {
    expect(SourceId.values.where((source) => source.isOnlineOnly),
        [SourceId.hanime, SourceId.hanimeBookmarks]);
    expect(SourceId.values.where((source) => source.usesHanimePlayer),
        [SourceId.hanime, SourceId.hanimeBookmarks]);
    expect(
        SourceId.values.where((source) => source.supportsOnlineBookmarkAction),
        [SourceId.hanime]);
  });

  test('全部 12 个适配器显式声明 8 维 SourceCapabilities 与 displayName', () {
    final client = MockClient((_) async => http.Response('[]', 200));
    addTearDown(client.close);

    final pixivArtist = parseArtistProfileUrl('https://www.pixiv.net/users/42')!;
    final xArtist = parseArtistProfileUrl('https://x.com/alice_art')!;
    const customConfig = CustomSourceConfig(
      id: 'yande',
      name: 'Yande.re',
      type: CustomSourceType.moebooru,
      host: 'yande.re',
      tags: 'sky',
    );

    final danbooru = DanbooruFeedSource(tags: 'sky', client: client);
    final sakugabooru = SakugabooruFeedSource(tags: 'effects', client: client);
    final customBooru = CustomBooruFeedSource(config: customConfig, client: client);
    final bluesky = BlueskyFeedSource(handles: const ['a.bsky.social'], client: client);
    final deviantArt = DeviantArtFeedSource(
      tag: 'anime',
      clientId: 'id',
      clientSecret: 'secret',
      client: client,
    );
    final pixivRanking = PixivRankingFeedSource(client: client);
    final pixivFollow = PixivFollowLatestFeedSource(
      pixivCookie: 'PHPSESSID=ok',
      client: client,
    );
    final pixivTop = PixivTopFeedSource(client: client);
    final pixivTagSearch = PixivTagSearchFeedSource(
      word: 'sky',
      pixivCookie: 'PHPSESSID=ok',
      client: client,
    );
    final pixivArtistSource = PixivArtistFeedSource(
      artist: pixivArtist,
      pixivCookie: 'PHPSESSID=ok',
      client: client,
    );
    final xArtistSource = XArtistFeedSource(artist: xArtist, client: client);
    final hanimeBrowse = HanimeFeedSource(query: '3d', client: client);
    final hanimeBookmarks =
        HanimeFeedSource(bookmarks: const ['123'], client: client);

    for (final source in [danbooru, sakugabooru, customBooru]) {
      expect(source.capabilities.presentation, SourcePresentation.aggregate);
      expect(source.capabilities.requiresSourceOrder, isFalse);
    }
    for (final source in [
      bluesky, deviantArt, pixivRanking, pixivFollow, pixivTop, pixivTagSearch,
      pixivArtistSource, xArtistSource,
    ]) {
      expect(source.capabilities.presentation, SourcePresentation.social);
      expect(source.capabilities.requiresSourceOrder, source == pixivRanking);
    }
    for (final source in [hanimeBrowse, hanimeBookmarks]) {
      expect(source.capabilities.presentation, SourcePresentation.video);
    }
    final ordered = danbooru.withSearchOrder(DanbooruTagSort.score);
    expect(ordered.capabilities.requiresSourceOrder, isTrue);
    expect(ordered.capabilities, isNot(danbooru.capabilities));

    // 1. Danbooru
    expect(danbooru.displayName, 'Danbooru');
    expect(danbooru.capabilities.paginationMode, SourcePaginationMode.pageNumber);
    expect(danbooru.capabilities.supportsRemoteTagSearch, isTrue);
    expect(danbooru.capabilities.trustsRemoteTagAliases, isTrue);
    expect(danbooru.capabilities.supportsExcludeTags, isTrue);
    expect(danbooru.capabilities.remoteSortKind,
        SourceRemoteSortKind.danbooruTagOrder);
    expect(danbooru.capabilities.authKind, SourceAuthKind.none);
    expect(danbooru.capabilities.supportsVideoMedia, isTrue);
    expect(danbooru.capabilities.supportsLocalSave, isTrue);

    // 2. Sakugabooru
    expect(sakugabooru.displayName, 'Sakugabooru');
    expect(
        sakugabooru.capabilities.paginationMode, SourcePaginationMode.pageNumber);
    expect(sakugabooru.capabilities.supportsRemoteTagSearch, isTrue);
    expect(sakugabooru.capabilities.trustsRemoteTagAliases, isTrue);
    expect(sakugabooru.capabilities.supportsExcludeTags, isTrue);
    expect(sakugabooru.capabilities.supportsVideoMedia, isTrue);

    // 3. CustomBooru
    expect(customBooru.displayName, 'Yande.re');
    expect(
        customBooru.capabilities.paginationMode, SourcePaginationMode.pageNumber);
    expect(customBooru.capabilities.supportsRemoteTagSearch, isTrue);
    expect(customBooru.capabilities.trustsRemoteTagAliases, isTrue);
    expect(customBooru.capabilities.supportsExcludeTags, isTrue);
    expect(customBooru.capabilities.supportsVideoMedia, isTrue);

    // 4. Bluesky
    expect(bluesky.displayName, 'Bluesky');
    expect(bluesky.capabilities.paginationMode, SourcePaginationMode.none);
    expect(bluesky.capabilities.supportsRemoteTagSearch, isFalse);
    expect(bluesky.capabilities.authKind, SourceAuthKind.none);
    expect(bluesky.capabilities.supportsVideoMedia, isTrue);

    // 5. DeviantArt
    expect(deviantArt.displayName, 'DeviantArt');
    expect(deviantArt.capabilities.paginationMode, SourcePaginationMode.offset);
    expect(deviantArt.capabilities.authKind,
        SourceAuthKind.oauthClientCredentials);
    expect(deviantArt.capabilities.supportsInAppLoginRecovery, isFalse);

    // 6. PixivRanking
    expect(pixivRanking.displayName, 'Pixiv 排行榜');
    expect(
        pixivRanking.capabilities.paginationMode, SourcePaginationMode.pageNumber);
    expect(pixivRanking.capabilities.remoteSortKind,
        SourceRemoteSortKind.pixivRankingMode);
    expect(
        pixivRanking.capabilities.authKind, SourceAuthKind.inAppCookieSession);
    expect(pixivRanking.capabilities.supportsInAppLoginRecovery, isTrue);
    expect(pixivRanking.capabilities.supportsLazyOriginalResolution, isTrue);
    expect(pixivRanking.capabilities.requiresMediaReferer, isTrue);

    // 7. PixivFollowLatest
    expect(pixivFollow.displayName, 'Pixiv 关注动态');
    expect(
        pixivFollow.capabilities.paginationMode, SourcePaginationMode.pageNumber);
    expect(pixivFollow.capabilities.supportsInAppLoginRecovery, isTrue);
    expect(pixivFollow.capabilities.supportsLazyOriginalResolution, isTrue);

    // 8. PixivTop
    expect(pixivTop.displayName, 'Pixiv 热门推荐');
    expect(pixivTop.capabilities.paginationMode, SourcePaginationMode.none);
    expect(pixivTop.capabilities.supportsInAppLoginRecovery, isTrue);
    expect(pixivTop.capabilities.requiresMediaReferer, isTrue);

    // 9. PixivTagSearch
    expect(pixivTagSearch.displayName, 'Pixiv 标签搜索');
    expect(pixivTagSearch.capabilities.paginationMode,
        SourcePaginationMode.pageNumber);
    expect(pixivTagSearch.capabilities.supportsRemoteTagSearch, isTrue);
    expect(pixivTagSearch.capabilities.trustsRemoteTagAliases, isFalse);
    expect(pixivTagSearch.capabilities.supportsInAppLoginRecovery, isTrue);

    // 10. PixivArtist
    expect(pixivArtistSource.displayName, 'Pixiv 画师动态');
    expect(
        pixivArtistSource.capabilities.paginationMode, SourcePaginationMode.offset);
    expect(pixivArtistSource.capabilities.authKind,
        SourceAuthKind.inAppCookieSession);
    expect(pixivArtistSource.capabilities.supportsInAppLoginRecovery, isTrue);

    // 11. XArtist
    expect(xArtistSource.displayName, 'X 画师动态');
    expect(xArtistSource.capabilities.paginationMode, SourcePaginationMode.none);
    expect(xArtistSource.capabilities.authKind, SourceAuthKind.sessionOrMirror);
    expect(xArtistSource.capabilities.supportsInAppLoginRecovery, isFalse);
    expect(xArtistSource.capabilities.supportsVideoMedia, isTrue);

    // 12. Hanime1 (browse + bookmarks)
    expect(hanimeBrowse.displayName, 'Hanime1');
    expect(hanimeBrowse.capabilities.paginationMode, SourcePaginationMode.cursor);
    expect(hanimeBrowse.capabilities.supportsIncrementalCache, isTrue);
    expect(hanimeBrowse.capabilities.supportsRemoteTagSearch, isTrue);
    expect(hanimeBrowse.capabilities.trustsRemoteTagAliases, isTrue);
    expect(hanimeBrowse.capabilities.remoteSortKind,
        SourceRemoteSortKind.hanimeSortAndRank);
    expect(hanimeBrowse.capabilities.supportsCategoryFilter, isTrue);
    expect(hanimeBrowse.capabilities.supportsImageMedia, isFalse);
    expect(hanimeBrowse.capabilities.supportsVideoMedia, isTrue);
    expect(hanimeBrowse.capabilities.usesHanimePlayer, isTrue);
    expect(hanimeBrowse.capabilities.isOnlineOnly, isTrue);
    expect(hanimeBrowse.capabilities.supportsLocalSave, isFalse);
    expect(hanimeBrowse.capabilities.supportsOnlineBookmarks, isTrue);
    expect(hanimeBrowse.capabilities.supportsPartialAvailability, isTrue);

    expect(hanimeBookmarks.displayName, 'Hanime1 · 在线书签');
    expect(hanimeBookmarks.capabilities.supportsRemoteTagSearch, isFalse);
    expect(hanimeBookmarks.capabilities.trustsRemoteTagAliases, isFalse);
    expect(hanimeBookmarks.capabilities.usesHanimePlayer, isTrue);
    expect(hanimeBookmarks.capabilities.isOnlineOnly, isTrue);
    expect(hanimeBookmarks.capabilities.supportsOnlineBookmarks, isFalse);
  });

  test('trustsRemoteTagSearch 基于 capabilities.trustsRemoteTagAliases 判定', () {
    final trustedStub = _CapabilityStubSource(
      key: 'custom:trusted',
      capabilities: const SourceCapabilities(trustsRemoteTagAliases: true),
    );
    final untrustedStub = _CapabilityStubSource(
      key: 'danbooru',
      capabilities: const SourceCapabilities(trustsRemoteTagAliases: false),
    );
    expect(trustsRemoteTagSearch(trustedStub, tagQuery: 'sky'), isTrue);
    expect(trustsRemoteTagSearch(trustedStub, tagQuery: '  '), isFalse);
    expect(trustsRemoteTagSearch(untrustedStub, tagQuery: 'sky'), isFalse);
  });

  test('FeedSourceException 与 HanimeFeedFailure 统一推导与映射 FeedFailureKind', () {
    expect(
      const FeedSourceException('nc', notConfigured: true).kind,
      FeedFailureKind.notConfigured,
    );
    expect(
      const FeedSourceException('nc', notConfigured: true).isRetryable,
      isFalse,
    );
    expect(
      const FeedSourceException('nc', notConfigured: true).healthStatus,
      SourceHealthStatus.unconfigured,
    );

    expect(
      const FeedSourceException('401', httpStatus: 401).kind,
      FeedFailureKind.authExpired,
    );
    expect(
      const FeedSourceException('401', httpStatus: 401).healthStatus,
      SourceHealthStatus.authRequired,
    );
    expect(
      const FeedSourceException('403', httpStatus: 403).kind,
      FeedFailureKind.accessDenied,
    );
    expect(
      const FeedSourceException('429', httpStatus: 429).kind,
      FeedFailureKind.rateLimited,
    );
    expect(
      const FeedSourceException('502', httpStatus: 502).kind,
      FeedFailureKind.serverError,
    );
    expect(
      const FeedSourceException('502', httpStatus: 502).healthStatus,
      SourceHealthStatus.failing,
    );

    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.accessDenied).kind,
      FeedFailureKind.accessDenied,
    );
    expect(
      const HanimeFeedFailure(
        HanimeFeedFailureKind.accessDenied,
        httpStatus: 401,
      ).kind,
      FeedFailureKind.authExpired,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.rateLimited).kind,
      FeedFailureKind.rateLimited,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.timeout).kind,
      FeedFailureKind.timeout,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.connection).kind,
      FeedFailureKind.network,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat).kind,
      FeedFailureKind.parseError,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.pageUnavailable).kind,
      FeedFailureKind.serverError,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.detailsUnavailable).kind,
      FeedFailureKind.detailsUnavailable,
    );
    expect(
      const HanimeFeedFailure(HanimeFeedFailureKind.cursorExpired).kind,
      FeedFailureKind.cursorExpired,
    );
  });

  test('全部非 Hanime 适配器在遇到畸形响应时不泄露原始响应体或 URL', () async {
    const sentinel = 'SECRET_UPSTREAM_BODY_TOKEN_https://private.invalid/secret';
    final malformedCases = <({String name, FeedSource source})>[
      (
        name: 'Danbooru',
        source: DanbooruFeedSource(
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'Danbooru(non-list)',
        source: DanbooruFeedSource(
          client: MockClient((_) async => http.Response('{"msg":"$sentinel"}', 200)),
        ),
      ),
      (
        name: 'Sakugabooru',
        source: SakugabooruFeedSource(
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'CustomBooru',
        source: CustomBooruFeedSource(
          config: const CustomSourceConfig(
            id: 'yande',
            name: 'Yande.re',
            type: CustomSourceType.moebooru,
            host: 'yande.re',
          ),
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'Bluesky',
        source: BlueskyFeedSource(
          handles: const ['artist.bsky.social'],
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'Bluesky(type)',
        source: BlueskyFeedSource(
          handles: const ['artist.bsky.social'],
          client: MockClient((_) async => http.Response('{"feed":"$sentinel"}', 200)),
        ),
      ),
      (
        name: 'DeviantArt',
        source: DeviantArtFeedSource(
          tag: 'anime',
          clientId: 'id',
          clientSecret: 'secret',
          client: MockClient((req) async {
            if (req.url.path == '/oauth2/token') {
              return http.Response('{"access_token":"tok","expires_in":3600}', 200);
            }
            return http.Response('{bad $sentinel', 200);
          }),
        ),
      ),
      (
        name: 'PixivRanking',
        source: PixivRankingFeedSource(
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'PixivFollowLatest',
        source: PixivFollowLatestFeedSource(
          pixivCookie: 'PHPSESSID=ok',
          client: MockClient((_) async => http.Response('["$sentinel"]', 200)),
        ),
      ),
      (
        name: 'PixivTop',
        source: PixivTopFeedSource(
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'PixivTagSearch',
        source: PixivTagSearchFeedSource(
          word: 'sky',
          pixivCookie: 'PHPSESSID=ok',
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'PixivArtist',
        source: PixivArtistFeedSource(
          artist: parseArtistProfileUrl('https://www.pixiv.net/users/42')!,
          pixivCookie: 'PHPSESSID=ok',
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'XArtist(session)',
        source: XArtistFeedSource(
          artist: parseArtistProfileUrl('https://x.com/alice_art')!,
          xCookie: 'auth_token=a; ct0=b',
          client: MockClient((_) async => http.Response('{bad $sentinel', 200)),
        ),
      ),
      (
        name: 'XArtist(mirror-xml)',
        source: XArtistFeedSource(
          artist: parseArtistProfileUrl('https://x.com/alice_art')!,
          mirrorHost: 'nitter.example',
          client: MockClient((_) async => http.Response('<html>$sentinel</html>', 200)),
        ),
      ),
    ];

    for (final testCase in malformedCases) {
      await expectLater(
        testCase.source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, '${testCase.name}.kind',
                  FeedFailureKind.parseError)
              .having((e) => e.message, '${testCase.name}.message',
                  contains('返回格式异常'))
              .having((e) => e.message, '${testCase.name}.noLeak',
                  isNot(contains(sentinel))),
        ),
      );
    }
  });
}
