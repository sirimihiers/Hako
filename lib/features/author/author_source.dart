import 'dart:convert';

import '../discover/data/artist_feed_sources.dart';
import '../discover/data/artist_profile_parser.dart';
import '../discover/data/bluesky_source.dart';
import '../discover/data/feed_source.dart';
import '../discover/data/pixiv_feed_sources.dart';
import '../discover/data/pixiv_http_bridge.dart';
import '../discover/data/pixiv_session_check.dart';
import '../discover/data/pixiv_webview_fetcher.dart';
import '../discover/model/feed_item.dart';

/// 仅使用适配器确认的作者标识。可编辑来源名、昵称和头像地址不参与判断。
AuthorIdentity? authorIdentityFor(FeedItem item) {
  final id = item.authorId;
  if (id == null) return null;
  final isPixiv =
      item.source == SourceId.custom && item.id.startsWith('pixiv:');
  if (isPixiv) {
    if (pixivUserId(id) != id) return null;
  } else if (item.source != SourceId.bluesky || !isBlueskyDid(id)) {
    return null;
  }
  final name = item.displayAuthorName;
  return AuthorIdentity._(id, name.isEmpty ? id : name, isPixiv);
}

class AuthorIdentity {
  const AuthorIdentity._(this.id, this.name, this.isPixiv);

  final String id;
  final String name;
  final bool isPixiv;

  String get key => isPixiv ? 'pixiv:$id' : 'bluesky:$id';

  FeedSource createSource({required String pixivCookie}) {
    if (!isPixiv) return BlueskyFeedSource.forAuthor(did: id);
    return PixivArtistFeedSource(
      artist: FollowedArtist(
        id: key,
        name: name,
        platform: ArtistPlatform.pixiv,
        identifier: id,
        profileUrl: 'https://www.pixiv.net/users/$id',
        host: 'www.pixiv.net',
      ),
      pixivCookie: pixivCookie,
    );
  }

  /// 未登录也能访问公开资料，所以必须先在同一请求通道核实会话。
  /// 未知状态一律为 null，不缓存账号关系，也不修改站方关注。
  Future<bool?> readPixivFollow({
    required String pixivCookie,
    bool Function()? isCurrent,
    PixivHttpBridge? bridge,
  }) async {
    if (!isPixiv ||
        extractCookieValue(pixivCookie, 'PHPSESSID') == null ||
        isCurrent?.call() == false) {
      return null;
    }
    final client =
        bridge ?? PixivHttpBridge(defaultWebViewFetch: defaultPixivWebFetch);
    try {
      final session =
          await client.get(pixivSessionCheckPath, cookie: pixivCookie);
      if (isCurrent?.call() == false ||
          checkPixivSessionResponse(session) != PixivSessionCheck.verified) {
        return null;
      }
      final profile = await client.get(
        '/ajax/user/$id?full=1',
        cookie: pixivCookie,
        referer: 'https://www.pixiv.net/users/$id',
      );
      if (isCurrent?.call() == false ||
          !profile.isOk ||
          profile.viaWebView != session.viaWebView) {
        return null;
      }
      final json = jsonDecode(profile.body);
      if (json is! Map || json['error'] != false) return null;
      final body = json['body'];
      if (body is! Map || pixivUserId(body['userId']) != id) return null;
      final followed = body['isFollowed'];
      return followed is bool ? followed : null;
    } catch (_) {
      return null;
    } finally {
      if (bridge == null) client.close();
    }
  }
}
