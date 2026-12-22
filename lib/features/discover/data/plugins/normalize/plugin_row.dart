import 'dart:convert';

import '../../../model/feed_item.dart';
import '../../content_policy.dart';
import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';

/// The renderer receives only on-device media handles, never a raw remote
/// resource URL which could bypass the plugin transport after a redirect.
final class PluginRow {
  PluginRow(
    Map<String, Object?> values, {
    this.trustedBooruRating,
    this.downloadLinks = const [],
    this.hasVerifiedOriginal = true,
    this.blockedTagEvidence = const [],
  }) : values = Map.unmodifiable(values);
  final Map<String, Object?> values;
  final ContentRating? trustedBooruRating;

  /// Original file links published by this work, independent of rule mappings.
  final List<Object?> downloadLinks;

  /// Whether the adapter confirmed the primary media URL is a verified original
  /// rather than a sample/preview fallback or marked non-downloadable.
  final bool hasVerifiedOriginal;

  /// Permanent blacklist evidence preserved even when raw tags are incomplete.
  final List<String> blockedTagEvidence;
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

typedef ParsedPluginTags = ({
  List<String>? tags,
  List<String> blockedEvidence,
});

List<String>? pluginTags(Object? value, {bool whitespaceSeparated = false}) =>
    parsePluginTags(value, whitespaceSeparated: whitespaceSeparated).tags;

ParsedPluginTags parsePluginTags(
  Object? value, {
  bool whitespaceSeparated = false,
}) {
  final blocked = <String>{};
  void collectToken(String token) {
    if (ContentRules.isBlockedTag(token)) {
      final canonical = ContentRules.normalizeBlockTag(token);
      blocked.add(canonical.isNotEmpty ? canonical : token);
    }
  }

  void collectRawText(String raw) {
    final cleaned = raw.replaceAll(_unsafeField, ' ').trim();
    if (cleaned.isEmpty) return;
    if (ContentRules.isBlockedTag(cleaned)) {
      collectToken(cleaned);
    }
    final tokens = cleaned.split(RegExp(r'[\s,]+'));
    for (final token in tokens) {
      if (token.isNotEmpty) collectToken(token);
    }
    if (tokens.length > 1) {
      blocked.addAll(_blockedPhrases(tokens));
    }
  }

  void collectList(List<Object?> pieces) {
    for (final raw in pieces) {
      if (raw is String) {
        collectRawText(raw);
      }
    }
  }

  if (value is List) {
    final normalized = _normalizePluginTagList(value);
    if (normalized != null) {
      for (final tag in normalized) {
        collectToken(tag);
      }
    } else {
      collectList(value);
    }
    return (
      tags: normalized,
      blockedEvidence: List.unmodifiable(blocked),
    );
  }
  if (value is! String) return (tags: null, blockedEvidence: const []);
  final trimmed = value.trim();
  if (trimmed.isEmpty) return (tags: null, blockedEvidence: const []);
  if (whitespaceSeparated) {
    final pieces = trimmed.split(RegExp(r'\s+'));
    final normalized = _normalizePluginTagList(pieces);
    if (normalized != null) {
      for (final tag in normalized) {
        collectToken(tag);
      }
    } else {
      collectList(pieces);
    }
    return (
      tags: normalized,
      blockedEvidence: List.unmodifiable(blocked),
    );
  }

  if (trimmed.contains(',')) {
    final groups = trimmed.split(',');
    var invalid = groups.length > 256;
    final result = <String>[];
    final seen = <String>{};
    for (final group in groups) {
      final text = pluginText(group, max: 120);
      if (text == null) {
        collectRawText(group);
        invalid = true;
        continue;
      }
      if (ContentRules.isBlockedTag(text)) {
        collectToken(text);
      } else if (text.contains(RegExp(r'\s'))) {
        final tokens = text.split(RegExp(r'\s+'));
        final matchedTokens = tokens.where(ContentRules.isBlockedTag).toList();
        final matchedPhrases = _blockedPhrases(tokens);
        if (matchedTokens.isNotEmpty || matchedPhrases.isNotEmpty) {
          for (final token in matchedTokens) {
            collectToken(token);
          }
          blocked.addAll(matchedPhrases);
          invalid = true;
          continue;
        }
      }
      if (seen.add(text)) result.add(text);
    }
    return (
      tags: invalid || result.isEmpty ? null : List.unmodifiable(result),
      blockedEvidence: List.unmodifiable(blocked),
    );
  }
  final pieces = trimmed.split(RegExp(r'\s+'));
  if (pieces.length > 1 && ContentRules.isBlockedTag(trimmed)) {
    collectToken(trimmed);
    final whole = pluginText(trimmed, max: 120);
    return (
      tags: whole == null ? null : List.unmodifiable([whole]),
      blockedEvidence: List.unmodifiable(blocked),
    );
  }
  if (pieces.length > 1) {
    final matchedPhrases = _blockedPhrases(pieces);
    if (matchedPhrases.isNotEmpty) {
      for (final piece in pieces) {
        collectToken(piece);
      }
      blocked.addAll(matchedPhrases);
      return (
        tags: null,
        blockedEvidence: List.unmodifiable(blocked),
      );
    }
  }
  final normalized = _normalizePluginTagList(pieces);
  if (normalized != null) {
    for (final tag in normalized) {
      collectToken(tag);
    }
  } else {
    collectList(pieces);
  }
  return (
    tags: normalized,
    blockedEvidence: List.unmodifiable(blocked),
  );
}

List<String>? _normalizePluginTagList(List<Object?> pieces) {
  if (pieces.isEmpty || pieces.length > 256) return null;
  final result = <String>[];
  final seen = <String>{};
  for (final tag in pieces) {
    final text = pluginText(tag, max: 120);
    if (text == null) return null;
    if (seen.add(text)) result.add(text);
  }
  return List.unmodifiable(result);
}

List<String> _blockedPhrases(List<String> tokens) {
  final normalized = [
    for (final token in tokens) ContentRules.normalizeBlockTag(token),
  ];
  final matches = <String>[];
  for (final blocked in ContentRules.blockedTags) {
    final phrase = blocked.split(' ');
    if (phrase.length < 2 || phrase.length > normalized.length) continue;
    for (var i = 0; i <= normalized.length - phrase.length; i++) {
      var matched = true;
      for (var j = 0; j < phrase.length; j++) {
        if (normalized[i + j] != phrase[j]) {
          matched = false;
          break;
        }
      }
      if (matched) {
        matches.add(blocked);
        break;
      }
    }
  }
  return matches;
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
  if (uri == null ||
      !hosts.contains(uri.host) ||
      RegExp(
        r'(?:auth|token|secret|credential|password|session|cookie|api[-_]?key|signature|client[-_]?id)',
        caseSensitive: false,
      ).hasMatch(uri.query)) {
    return null;
  }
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
