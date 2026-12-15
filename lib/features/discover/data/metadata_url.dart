// 与在线收藏的公开链接限制一致：不接受令牌、临时签名和内网地址。
// 此处不依赖收藏仓库；只有展示/复制的原出处允许明文 HTTP。
final _authority = RegExp(
  r'^https?://([a-z0-9.-]+)(?::(80|443))?/',
  caseSensitive: false,
);
final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _topLevel = RegExp(r'^(?:[a-z]{2,63}|xn--[a-z0-9-]+)$');
final _unsafeText = RegExp(r'[\x00-\x1f\x7f\\\u202a-\u202e\u2066-\u2069]');
final _unsafePath = RegExp(
  r'auth_token|phpsessid|bearer\s+|authorization\s*:|cookie\s*:|'
  r'(?:token|password|secret|signature|api[_-]?key|ct0)\s*=|'
  r'(?:^|[/;])(?:token|secret|credential|session|signed|signature|auth[_-]?key)(?:[/=;]|$)',
  caseSensitive: false,
);

/// 头像会发起请求，仅接受 HTTPS；作品出处只显示和复制，不作为请求地址。
String? publicMetadataUrl(Object? raw, {bool allowHttp = false}) {
  if (raw is! String || raw.length > 2048 || _unsafeText.hasMatch(raw)) {
    return null;
  }
  final value = raw.trim();
  final authority = _authority.firstMatch(value);
  if (authority == null || RegExp(r'\s|%(?![0-9a-fA-F]{2})').hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !(uri.scheme == 'https' || (allowHttp && uri.scheme == 'http')) ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.host.length > 253) {
    return null;
  }
  final labels = uri.host.split('.');
  if (labels.length < 2 ||
      !labels.every(_hostLabel.hasMatch) ||
      !_topLevel.hasMatch(labels.last) ||
      const {
        'localhost',
        'local',
        'lan',
        'internal',
        'invalid',
        'onion',
        'home',
        'arpa'
      }.contains(labels.last)) {
    return null;
  }
  try {
    final path = Uri.decodeComponent(uri.path);
    if (_unsafeText.hasMatch(path) ||
        _unsafePath.hasMatch(path) ||
        path.contains('%')) {
      return null;
    }
  } on FormatException {
    return null;
  }
  return uri.toString();
}

/// 仅限制适配器提交给头像控件的初始 URL。不给图片传递会话、Cookie
/// 或作品页参数；不接受泛域、其他平台的 CDN、缩短链接或任意跳转地址。
enum AvatarSource {
  pixiv,
  x,
  bluesky,
  deviantArt;

  String? read(Object? value) {
    if (value is! String) return null;
    var raw = value;
    // DeviantArt 头像常携带 ?11 一类版本号，仅此处允许剥离纯数字后缀。
    if (this == deviantArt && RegExp(r'\?[0-9]{1,12}$').hasMatch(raw)) {
      raw = raw.substring(0, raw.lastIndexOf('?'));
    }
    final safe = publicMetadataUrl(raw);
    if (safe == null) return null;
    final uri = Uri.parse(safe);
    final host = uri.host;
    final path = uri.path;
    final allowed = switch (this) {
      pixiv => host == 'i.pximg.net',
      x => host == 'pbs.twimg.com' && path.startsWith('/profile_images/'),
      bluesky => host == 'cdn.bsky.app' && path.startsWith('/img/avatar/'),
      deviantArt => host == 'a.deviantart.net' &&
          (path.startsWith('/avatars/') || path.startsWith('/avatars-big/')),
    };
    return allowed && !path.endsWith('/') ? safe : null;
  }
}
