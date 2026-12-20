import 'dart:convert';

import '../../../model/feed_item.dart';
import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';

/// The renderer receives only on-device media handles, never a raw remote
/// resource URL which could bypass the plugin transport after a redirect.
final class PluginRow {
  PluginRow(Map<String, Object?> values, {this.trustedBooruRating})
      : values = Map.unmodifiable(values);
  final Map<String, Object?> values;
  final ContentRating? trustedBooruRating;
}

final class RuleResult {
  const RuleResult(this.rows, {this.next});
  final List<PluginRow> rows;
  final String? next;
}

final _unsafeField = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

String? pluginText(Object? raw, {int max = 256}) {
  if (raw is int) raw = raw.toString();
  if (raw is! String) return null;
  final value = raw.trim();
  return value.isEmpty || value.length > max || _unsafeField.hasMatch(value)
      ? null
      : value;
}

List<String>? pluginTags(Object? value) {
  final pieces = value is List
      ? value
      : value is String
          ? value.trim().split(RegExp(r'[,\s]+'))
          : const [];
  if (pieces.length > 256 || pieces.isEmpty) return null;
  final normalized = pieces.map((tag) => pluginText(tag, max: 120)).toList();
  if (normalized.contains(null)) return null;
  return List.unmodifiable(normalized.whereType<String>().toSet());
}

ContentRating? pluginRating(Object? raw) =>
    switch (pluginText(raw, max: 24)?.toLowerCase()) {
      'g' || 'general' || 'safe' => ContentRating.general,
      's' || 'q' || 'questionable' || 'sensitive' => ContentRating.sensitive,
      'e' || 'explicit' || 'adult' => ContentRating.adult,
      _ => null,
    };

Uri? pluginLink(Object? value, Uri base, Set<String> hosts) {
  final text = pluginText(value, max: 2048);
  if (text == null || text.contains(r'\')) return null;
  final relative = Uri.tryParse(text);
  if (relative == null) return null;
  final uri = pluginHttpsUri(base.resolveUri(relative).toString());
  if (uri == null || !hosts.contains(uri.host)) return null;
  return uri;
}

Uri ruleEndpoint(
    SourceManifest manifest, String path, Map<String, String> variables) {
  final rendered = path.replaceAllMapped(RegExp(r'\{([a-z]+)\}'),
      (part) => Uri.encodeComponent(variables[part[1]] ?? ''));
  final uri =
      pluginLink(rendered, manifest.base, manifest.descriptor.requestHosts);
  if (uri == null) throw const PluginDocumentError('规则没有产生允许的请求地址。');
  return uri;
}

String decodePluginText(PluginResponse response) {
  try {
    return utf8.decode(response.bytes);
  } on FormatException {
    throw const PluginDocumentError('来源响应不是有效 UTF-8。');
  }
}
