/// 支持自动识别作者主页并拉取动态的平台类型。
enum ArtistPlatform {
  x('X'),
  pixiv('Pixiv'),
  bluesky('Bluesky'),
  danbooru('Danbooru'),
  moebooru('Moebooru'),
  gelbooru('Gelbooru');

  const ArtistPlatform(this.label);

  /// 界面上展示的平台名称。
  final String label;

  static ArtistPlatform? tryFromName(Object? raw) {
    if (raw is! String) return null;
    for (final value in ArtistPlatform.values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// 已关注的画师主页配置。
class FollowedArtist {
  const FollowedArtist({
    required this.id,
    required this.name,
    required this.platform,
    required this.identifier,
    required this.profileUrl,
    required this.host,
    this.enabled = true,
  });

  /// 全局唯一标识，格式如 `x:alice`、`pixiv:12345`。
  final String id;

  /// 展示给用户的画师名称。
  final String name;
  final ArtistPlatform platform;

  /// 平台内画师标识（如 X handle、Pixiv UID、Bluesky handle、Booru artist tag）。
  final String identifier;

  /// 规范化后的作者主页链接。
  final String profileUrl;

  /// 所属站点域名（如 `x.com`、`www.pixiv.net`、`yande.re`）。
  final String host;
  final bool enabled;

  /// 紧凑识别徽章文案（如 `X · @handle`、`Pixiv · UID 12345`）。
  String get displayBadge => switch (platform) {
        ArtistPlatform.x => 'X · @$identifier',
        ArtistPlatform.pixiv => 'Pixiv · UID $identifier',
        ArtistPlatform.bluesky => 'Bluesky · @$identifier',
        ArtistPlatform.danbooru => 'Danbooru · $identifier',
        ArtistPlatform.moebooru => 'Moebooru · $identifier',
        ArtistPlatform.gelbooru => 'Gelbooru · $identifier',
      };

  FollowedArtist copyWith({
    String? id,
    String? name,
    ArtistPlatform? platform,
    String? identifier,
    String? profileUrl,
    String? host,
    bool? enabled,
  }) {
    return FollowedArtist(
      id: id ?? this.id,
      name: name ?? this.name,
      platform: platform ?? this.platform,
      identifier: identifier ?? this.identifier,
      profileUrl: profileUrl ?? this.profileUrl,
      host: host ?? this.host,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'platform': platform.name,
        'identifier': identifier,
        'profileUrl': profileUrl,
        'host': host,
        'enabled': enabled,
      };

  static FollowedArtist? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    final name = (raw['name'] as String? ?? '').trim();
    final platform = ArtistPlatform.tryFromName(raw['platform']);
    final identifier = (raw['identifier'] as String? ?? '').trim();
    final profileUrl = (raw['profileUrl'] as String? ?? '').trim();
    final host = (raw['host'] as String? ?? '').trim().toLowerCase();
    if (id.isEmpty ||
        name.isEmpty ||
        platform == null ||
        identifier.isEmpty ||
        profileUrl.isEmpty ||
        host.isEmpty) {
      return null;
    }
    return FollowedArtist(
      id: id,
      name: name,
      platform: platform,
      identifier: identifier,
      profileUrl: profileUrl,
      host: host,
      enabled: raw['enabled'] != false,
    );
  }

  factory FollowedArtist.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('无效的关注画师配置');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FollowedArtist &&
          id == other.id &&
          name == other.name &&
          platform == other.platform &&
          identifier == other.identifier &&
          profileUrl == other.profileUrl &&
          host == other.host &&
          enabled == other.enabled;

  @override
  int get hashCode =>
      Object.hash(id, name, platform, identifier, profileUrl, host, enabled);
}

const _xReservedPaths = <String>{
  'home',
  'explore',
  'i',
  'status',
  'statuses',
  'search',
  'notifications',
  'messages',
  'settings',
  'compose',
  'intent',
  'login',
  'logout',
  'signup',
  'tos',
  'privacy',
  'about',
  'hashtag',
  'share',
  'lists',
  'bookmarks',
  'communities',
  'jobs',
  'download',
  'account',
};

const _xAllowedProfileTabs = <String>{
  'media',
  'with_replies',
  'highlights',
  'likes',
  'articles',
  'photo',
};

const _xHosts = <String>{
  'x.com',
  'twitter.com',
  'fxtwitter.com',
  'vxtwitter.com',
  'fixupx.com',
};

const _danbooruHosts = <String>{
  'danbooru.donmai.us',
  'safebooru.donmai.us',
  'testbooru.donmai.us',
  'aibooru.online',
};

const _moebooruHosts = <String>{
  'yande.re',
  'konachan.com',
  'konachan.net',
  'sakugabooru.com',
};

const _gelbooruHosts = <String>{
  'safebooru.org',
  'gelbooru.com',
  'rule34.xxx',
};

final _xHandlePattern = RegExp(r'^[A-Za-z0-9_]{1,15}$');
final _digitsOnlyPattern = RegExp(r'^\d+$');

/// 将粘贴的作者主页链接或 `@handle` 解析为统一的 [FollowedArtist]。
///
/// 无法识别、缺少作者标识或属于非用户路径（如 `x.com/home`、单条推文等）时返回 `null`。
FollowedArtist? parseArtistProfileUrl(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return null;

  // 支持直接输入 X `@handle` 简写（不含空白与斜杠）。
  if (trimmed.startsWith('@') &&
      !trimmed.contains('/') &&
      !trimmed.contains(' ') &&
      !trimmed.contains(':')) {
    final handle = trimmed.substring(1).trim();
    if (_isValidXHandle(handle)) {
      return _buildXArtist(handle);
    }
    return null;
  }

  final uri = _tryParseWebUri(trimmed);
  if (uri == null) return null;

  final host = uri.host.toLowerCase();
  final bareHost = _stripSubdomainPrefix(host);
  final segments = uri.pathSegments
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  if (_xHosts.contains(bareHost)) {
    return _parseXProfile(segments);
  }

  if (bareHost == 'pixiv.net') {
    return _parsePixivProfile(uri, segments);
  }

  if (bareHost == 'bsky.app') {
    return _parseBlueskyProfile(segments);
  }

  if (_danbooruHosts.contains(bareHost)) {
    return _parseDanbooruProfile(uri, host, segments);
  }

  if (_moebooruHosts.contains(bareHost)) {
    return _parseMoebooruProfile(uri, host, segments);
  }

  if (_gelbooruHosts.contains(bareHost)) {
    return _parseGelbooruProfile(uri, host);
  }

  return null;
}

Uri? _tryParseWebUri(String raw) {
  if (raw.contains(' ')) return null;
  final candidate = raw.contains('://') ? raw : 'https://$raw';
  final uri = Uri.tryParse(candidate);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty || !uri.host.contains('.')) return null;
  return uri;
}

String _stripSubdomainPrefix(String host) {
  for (final prefix in const ['www.', 'mobile.', 'm.']) {
    if (host.startsWith(prefix)) {
      return host.substring(prefix.length);
    }
  }
  return host;
}

bool _isValidXHandle(String handle) {
  if (!_xHandlePattern.hasMatch(handle)) return false;
  return !_xReservedPaths.contains(handle.toLowerCase());
}

FollowedArtist _buildXArtist(String handle) {
  return FollowedArtist(
    id: 'x:${handle.toLowerCase()}',
    name: '@$handle',
    platform: ArtistPlatform.x,
    identifier: handle,
    profileUrl: 'https://x.com/$handle',
    host: 'x.com',
  );
}

FollowedArtist? _parseXProfile(List<String> segments) {
  if (segments.isEmpty) return null;
  final rawHandle = segments.first.startsWith('@')
      ? segments.first.substring(1)
      : segments.first;
  if (!_isValidXHandle(rawHandle)) return null;

  if (segments.length >= 2) {
    final second = segments[1].toLowerCase();
    // 排除单条推文、状态页或非主页子路径。
    if (!_xAllowedProfileTabs.contains(second) || segments.length > 2) {
      return null;
    }
  }
  return _buildXArtist(rawHandle);
}

FollowedArtist? _parsePixivProfile(Uri uri, List<String> segments) {
  String? uid;
  final usersIdx = segments.indexWhere((s) => s.toLowerCase() == 'users');
  if (usersIdx >= 0 && usersIdx + 1 < segments.length) {
    final candidate = segments[usersIdx + 1];
    if (_digitsOnlyPattern.hasMatch(candidate)) {
      uid = candidate;
    }
  } else if (segments.isNotEmpty) {
    final lowerLast = segments.last.toLowerCase();
    if (lowerLast == 'member.php' || lowerLast == 'member_illust.php') {
      final candidate = uri.queryParameters['id']?.trim() ?? '';
      if (_digitsOnlyPattern.hasMatch(candidate)) {
        uid = candidate;
      }
    }
  }

  if (uid == null) return null;
  return FollowedArtist(
    id: 'pixiv:$uid',
    name: 'Pixiv #$uid',
    platform: ArtistPlatform.pixiv,
    identifier: uid,
    profileUrl: 'https://www.pixiv.net/users/$uid',
    host: 'www.pixiv.net',
  );
}

FollowedArtist? _parseBlueskyProfile(List<String> segments) {
  if (segments.length < 2) return null;
  if (segments.first.toLowerCase() != 'profile') return null;
  if (segments.length >= 3 && segments[2].toLowerCase() == 'post') {
    // 排除单条帖子链接。
    return null;
  }

  final rawHandle = segments[1].startsWith('@')
      ? segments[1].substring(1)
      : segments[1];
  final handle = rawHandle.trim();
  if (handle.isEmpty) return null;
  final isValidHandle =
      handle.startsWith('did:') || (handle.contains('.') && !handle.startsWith('.') && !handle.endsWith('.'));
  if (!isValidHandle) return null;

  return FollowedArtist(
    id: 'bluesky:${handle.toLowerCase()}',
    name: '@$handle',
    platform: ArtistPlatform.bluesky,
    identifier: handle,
    profileUrl: 'https://bsky.app/profile/$handle',
    host: 'bsky.app',
  );
}

FollowedArtist? _parseDanbooruProfile(
  Uri uri,
  String host,
  List<String> segments,
) {
  String artistTag = (uri.queryParameters['tags'] ?? '').trim();
  if (artistTag.isEmpty &&
      segments.length >= 2 &&
      segments.first.toLowerCase() == 'artists') {
    final candidate = segments[1].trim();
    if (candidate.isNotEmpty && !_digitsOnlyPattern.hasMatch(candidate)) {
      artistTag = candidate;
    }
  }
  artistTag = _normalizeBooruTags(artistTag);
  if (artistTag.isEmpty) return null;

  final normalizedHost = uri.hasPort ? '$host:${uri.port}' : host;
  return FollowedArtist(
    id: 'danbooru:$normalizedHost:${artistTag.toLowerCase()}',
    name: artistTag.replaceAll('_', ' '),
    platform: ArtistPlatform.danbooru,
    identifier: artistTag,
    profileUrl:
        'https://$normalizedHost/posts?tags=${Uri.encodeQueryComponent(artistTag)}',
    host: normalizedHost,
  );
}

FollowedArtist? _parseMoebooruProfile(
  Uri uri,
  String host,
  List<String> segments,
) {
  if (segments.isEmpty) return null;
  final first = segments.first.toLowerCase();
  if (first != 'post' && first != 'posts') return null;

  final artistTag = _normalizeBooruTags(uri.queryParameters['tags'] ?? '');
  if (artistTag.isEmpty) return null;

  final normalizedHost = uri.hasPort ? '$host:${uri.port}' : host;
  return FollowedArtist(
    id: 'moebooru:$normalizedHost:${artistTag.toLowerCase()}',
    name: artistTag.replaceAll('_', ' '),
    platform: ArtistPlatform.moebooru,
    identifier: artistTag,
    profileUrl:
        'https://$normalizedHost/post?tags=${Uri.encodeQueryComponent(artistTag)}',
    host: normalizedHost,
  );
}

FollowedArtist? _parseGelbooruProfile(Uri uri, String host) {
  final artistTag = _normalizeBooruTags(uri.queryParameters['tags'] ?? '');
  if (artistTag.isEmpty) return null;

  final normalizedHost = uri.hasPort ? '$host:${uri.port}' : host;
  return FollowedArtist(
    id: 'gelbooru:$normalizedHost:${artistTag.toLowerCase()}',
    name: artistTag.replaceAll('_', ' '),
    platform: ArtistPlatform.gelbooru,
    identifier: artistTag,
    profileUrl:
        'https://$normalizedHost/index.php?page=post&s=list&tags=${Uri.encodeQueryComponent(artistTag)}',
    host: normalizedHost,
  );
}

String _normalizeBooruTags(String raw) {
  return raw
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .join(' ');
}
