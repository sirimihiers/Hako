import 'dart:convert';

import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/json/json_rules.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';

/// Metadata only. Neither fileUrl nor an embedded player is a published file.
RuleResult parse(PluginResponse response) {
  final doc = jsonDecode(decodePluginText(response));
  if (doc is! Map || doc['results'] is! List) {
    throw const PluginDocumentError('Iwara 缺少 results。');
  }
  final entries = doc['results'] as List;
  if (entries.length > 100) throw const PluginDocumentError('作品数超过上限。');
  final rows = <PluginRow>[];
  for (final record in entries) {
    if (record is! Map) throw const PluginDocumentError('作品字段异常。');
    final work = record['video'] ?? record['image'] ?? record;
    if (work is! Map) throw const PluginDocumentError('作品结构异常。');
    if (work['private'] == true) continue;
    if (work['status'] is! String) {
      throw const PluginDocumentError('作品状态缺失。');
    }
    if (work['status'] != 'active') continue;
    final id = pluginText(work['id'], max: 128);
    final tags = pluginTags(jsonRuleValue(work, 'tags.*.id'));
    final rating = switch (work['rating']) {
      'general' => 'sensitive',
      'ecchi' => 'adult',
      _ => null,
    };
    final kind = switch (work) {
      {'file': {'type': 'video'}} => 'video',
      {'files': List files} when files.isNotEmpty => 'image',
      _ => null,
    };
    if (id == null || tags == null || rating == null || kind == null) {
      throw const PluginDocumentError('无法确认作品身份、类型、分级或标签。');
    }
    rows.add(PluginRow({
      'id': id,
      'kind': kind,
      'title': pluginText(work['title']),
      'creator': pluginText(jsonRuleValue(work, 'user.name')),
      'tags': tags,
      'rating': rating,
      if (kind == 'video') 'duration': jsonRuleValue(work, 'file.duration'),
      if (kind == 'image') 'imageCount': (work['files'] as List).length,
    }));
  }
  final page = doc['page'];
  final limit = doc['limit'];
  final total = doc['count'];
  final more = page is int &&
      page >= 0 &&
      limit is int &&
      limit > 0 &&
      total is int &&
      entries.isNotEmpty &&
      (page + 1) * limit < total;
  return RuleResult(rows, next: more ? '${page + 1}' : null);
}
