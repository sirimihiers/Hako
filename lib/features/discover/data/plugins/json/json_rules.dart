import 'dart:convert';

import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';
import '../normalize/plugin_row.dart';

Object? _decode(PluginResponse response) {
  try {
    return jsonDecode(decodePluginText(response));
  } on FormatException {
    throw const PluginDocumentError('JSON 来源响应结构异常。');
  }
}

Object? jsonRuleValue(Object? root, String path) {
  if (path == '\$') return root;
  final segments = path.split('.');
  var budget = 512;
  Object? read(Object? value, int at) {
    if (--budget < 0) throw const PluginDocumentError('字段遍历超过限制。');
    if (at == segments.length) return value;
    final field = segments[at];
    if (field == '*') {
      if (value is! List || value.length > 100) return null;
      return value.map((item) => read(item, at + 1)).toList();
    }
    if (value is Map) return read(value[field], at + 1);
    if (value is List) {
      final index = int.tryParse(field);
      return index != null && index >= 0 && index < value.length
          ? read(value[index], at + 1)
          : null;
    }
    return null;
  }

  return read(root, 0);
}

PluginRow _mapping(Object? node, Map<String, String> fields) => PluginRow({
      for (final field in fields.entries)
        field.key: jsonRuleValue(node, field.value),
    }, downloadLinks: [
      if (node is Map &&
          node['downloadable'] != false &&
          node['can_download'] != false) ...[
        node['download_url'],
        node['file_url']
      ],
    ]);

RuleResult parseJsonRules(SourceRules rules, PluginResponse response) {
  final value = _decode(response);
  final items = jsonRuleValue(value, rules.items);
  if (items is! List || items.length > 100) {
    throw const PluginDocumentError('JSON 列表字段缺失或超过条数限制。');
  }
  final nextPath = rules.next;
  final address = nextPath == null ? null : jsonRuleValue(value, nextPath);
  final next = pluginText(address, max: 2048);
  if (address != null && address != '' && next == null) {
    throw const PluginDocumentError('JSON 分页游标格式异常。');
  }
  return RuleResult(
    [for (final item in items) _mapping(item, rules.fields)],
    next: next,
  );
}

PluginRow parseJsonDetail(SourceRules rules, PluginResponse response) =>
    _mapping(_decode(response), rules.detailFields!);
