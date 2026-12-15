import '../../discover/model/feed_item.dart';

/// Display only. Never use this name to grant access, select a resolver,
/// identify a work, or decide which credentials to send.
String resolveSavedSourceLabel({
  required SourceId source,
  required String? pageUrl,
  Map<String, String> customSourceNames = const {},
}) {
  if (source != SourceId.custom) return source.label;
  final host = _displayHost(pageUrl);
  if (host == null) return source.label;
  final builtIn = switch (host) {
    'pixiv.net' || 'www.pixiv.net' => 'Pixiv',
    'x.com' ||
    'www.x.com' ||
    'mobile.x.com' ||
    'twitter.com' ||
    'www.twitter.com' ||
    'mobile.twitter.com' =>
      'X',
    'yande.re' || 'www.yande.re' => 'Yande.re',
    'konachan.net' ||
    'www.konachan.net' ||
    'konachan.com' ||
    'www.konachan.com' =>
      'Konachan',
    'safebooru.org' || 'www.safebooru.org' => 'Safebooru',
    _ => null,
  };
  if (builtIn != null) return builtIn;
  // Config keys are normalized host[:port], not URLs. Match the full host.
  for (final config in customSourceNames.entries) {
    if (config.key.trim().toLowerCase() != host) continue;
    final label = config.value.trim();
    if (label.isNotEmpty) return label;
  }
  return host;
}

final _domainLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

String? _displayHost(String? pageUrl) {
  final text = pageUrl?.trim();
  if (text == null || text.isEmpty) return null;
  // Uri.tryParse may defer parsing the port until uri.port is read.
  final authority =
      RegExp(r'^[a-zA-Z]+://([^/?#]+)').firstMatch(text)?.group(1);
  if (authority == null ||
      !RegExp(r'^[a-zA-Z0-9.-]+(?::[0-9]{1,5})?$').hasMatch(authority)) {
    return null;
  }
  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.userInfo.isNotEmpty ||
      uri.host.isEmpty ||
      uri.port <= 0 ||
      uri.port > 65535) {
    return null;
  }
  final host = uri.host.endsWith('.')
      ? uri.host.substring(0, uri.host.length - 1)
      : uri.host;
  final labels = host.split('.');
  if (host.length > 253 ||
      labels.length < 2 ||
      !labels.every(_domainLabel.hasMatch) ||
      !RegExp(r'[a-z]').hasMatch(labels.last)) {
    return null;
  }
  return uri.hasPort ? '$host:${uri.port}' : host;
}
