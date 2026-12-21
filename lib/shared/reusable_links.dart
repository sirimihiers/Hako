final _unsafeText = RegExp(r'[\x00-\x1f\x7f]');
final _credentialText = RegExp(
  r'(?:auth_token|phpsessid|bearer\s+|authorization\s*:|cookie\s*:|(?:token|password|secret|signature|api[_-]?key|ct0)\s*=)',
  caseSensitive: false,
);

bool containsUnsafeLinkText(String value) =>
    _unsafeText.hasMatch(value) || _credentialText.hasMatch(value);

final _transientUrlPath = RegExp(
  r'(?:^|[/;])(?:token|secret|credential|session|signed|signature|auth[_-]?key)(?:[/=;]|$)',
  caseSensitive: false,
);

/// A saved remote URL must be reusable without queries, credentials, private
/// names or opaque session links. Never write raw signed CDN URLs to this store.
String? reusableOnlineImageLink(String? value) {
  if (value == null ||
      value.length > 2048 ||
      _unsafeText.hasMatch(value) ||
      value.contains(r'\')) {
    return null;
  }
  // Validate raw authority before Uri normalizes escapes or parses a large port.
  if (!RegExp(r'^https://[a-z0-9.-]+(?::443)?/', caseSensitive: false)
      .hasMatch(value.trim())) {
    return null;
  }
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path.isEmpty ||
      !RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$')
          .hasMatch(uri.host) ||
      !RegExp(r'[a-z]').hasMatch(uri.host.split('.').last) ||
      const {'localhost', 'local', 'lan', 'internal', 'invalid', 'onion'}
          .contains(uri.host.split('.').last)) {
    return null;
  }
  try {
    final path = Uri.decodeComponent(uri.path);
    if (_unsafeText.hasMatch(path) ||
        path.contains('%') ||
        path.contains(r'\') ||
        _credentialText.hasMatch(path) ||
        _transientUrlPath.hasMatch(path)) {
      return null;
    }
  } on FormatException {
    return null;
  }
  return uri.toString();
}

// Only the exact public work route produced by the custom Gelbooru adapter.
// Do not relax media, auth, or portable backup URL validation for this.
String? reusableOnlineWorkPage(String? value) {
  final ordinary = reusableOnlineImageLink(value);
  if (ordinary != null || value == null || value.length > 2048) return ordinary;
  final match = RegExp(
    r'^(https://[a-zA-Z0-9.-]+/index\.php)\?page=post&s=view&id=([1-9][0-9]{0,17})$',
  ).firstMatch(value);
  if (match == null) return null;
  final path = reusableOnlineImageLink(match.group(1));
  return path == null ? null : '$path?page=post&s=view&id=${match.group(2)}';
}
