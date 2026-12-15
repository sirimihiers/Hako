/// Normalize address-bar input only. This is not a search box.
Uri? parseBrowserAddress(String input) {
  final text = input.trim();
  if (text.isEmpty ||
      RegExp(r'[\s\x00-\x1F\x7F\\]').hasMatch(text) ||
      RegExp(r'%(?![a-fA-F0-9]{2})').hasMatch(text)) {
    return null;
  }

  final hasWebScheme =
      RegExp(r'^https?://', caseSensitive: false).hasMatch(text);
  // A colon on a bare host is allowed only as an explicit numeric port.
  // Reject other scheme-like inputs rather than coercing them into hosts.
  final schemeLike = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(text);
  final hostWithPort = RegExp(
          r'^(?:localhost|[a-z0-9.-]+\.[a-z0-9-]+):[0-9]+(?:[/#?]|$)',
          caseSensitive: false)
      .hasMatch(text);
  if (!hasWebScheme && schemeLike && !hostWithPort) return null;

  final authority =
      (hasWebScheme ? text.substring(text.indexOf('://') + 3) : text)
          .split(RegExp(r'[/#?]'))
          .first;
  if (authority.contains('@') || authority.endsWith(':')) return null;
  final uri = Uri.tryParse(hasWebScheme ? text : 'https://$text');
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.authority.contains('@')) {
    return null;
  }

  if (!uri.host.contains(':')) {
    final hostname = uri.host.endsWith('.')
        ? uri.host.substring(0, uri.host.length - 1)
        : uri.host;
    final label = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$');
    if (!hostname.split('.').every(label.hasMatch)) return null;
  }
  try {
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) return null;
  } on FormatException {
    return null;
  }
  return uri;
}
