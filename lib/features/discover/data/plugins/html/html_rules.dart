import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../../model/source_capabilities.dart';
import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';
import '../normalize/plugin_row.dart';

Document parsePluginDocument(PluginResponse response) {
  final dom = html.parse(decodePluginText(response));
  final stack = <(Node, int)>[(dom, 0)];
  var count = 0;
  while (stack.isNotEmpty) {
    final (node, depth) = stack.removeLast();
    if (++count > 12000 || depth > 80) {
      throw const PluginDocumentError('静态网页超过解析规模限制。');
    }
    stack.addAll(node.nodes.map((child) => (child, depth + 1)));
  }
  if (dom.querySelector('input[type="password"]') != null) {
    throw const PluginDocumentError(
      '站点要求登录，插件不使用应用内的登录态。',
      failureKind: FeedFailureKind.authExpired,
    );
  }
  if (dom.querySelector(
        '#challenge-form, .cf-turnstile, .g-recaptcha, .h-captcha',
      ) !=
      null) {
    throw const PluginDocumentError(
      '站点要求人工验证，插件未继续访问。',
      failureKind: FeedFailureKind.accessDenied,
    );
  }
  return dom;
}

Object? _select(Node node, String expression, {bool many = false}) {
  final parts = expression.split('@');
  final nodes = switch (node) {
    Document value => value.querySelectorAll(parts.first),
    Element value => value.querySelectorAll(parts.first),
    _ => const <Element>[],
  };
  if (nodes.length > 256) throw const PluginDocumentError('选择器匹配了过多字段。');
  String? pick(Element element) =>
      parts.length == 1 ? element.text : element.attributes[parts.last];
  if (many) return nodes.map(pick).whereType<String>().toList();
  return nodes.isEmpty ? null : pick(nodes.first);
}

Object? _htmlTags(List<String> values, Set<String> blockedEvidence) {
  if (values.isEmpty) return null;
  final result = <String>[];
  final seen = <String>{};
  var invalid = false;
  for (final value in values) {
    final parsed = parsePluginTags(value);
    blockedEvidence.addAll(parsed.blockedEvidence);
    if (parsed.tags == null) {
      invalid = true;
      continue;
    }
    if (value.contains(',')) {
      for (final tag in parsed.tags!) {
        if (seen.add(tag)) result.add(tag);
      }
      continue;
    }
    final whole = pluginText(value, max: 120);
    if (whole == null) {
      invalid = true;
      continue;
    }
    // 普通单节点多词 HTML 标签保留完整整词，确保多词个人屏蔽词仍可命中；
    // 命中永久黑名单时保留拆分结果与永久证据。
    final items = parsed.blockedEvidence.isNotEmpty ? parsed.tags! : [whole];
    for (final tag in items) {
      if (seen.add(tag)) result.add(tag);
    }
  }
  return invalid || result.isEmpty || result.length > 256
      ? null
      : List.unmodifiable(result);
}

PluginRow _mapping(Node node, Map<String, String> fields) {
  final blockedEvidence = <String>{};
  final values = <String, Object?>{};
  for (final field in fields.entries) {
    final selected = _select(
      node,
      field.value,
      many: field.key == 'images' || field.key == 'tags',
    );
    values[field.key] = field.key == 'tags' && selected is List<String>
        ? _htmlTags(selected, blockedEvidence)
        : selected;
  }
  return PluginRow(
    values,
    downloadLinks: [
      for (final link in switch (node) {
        Element row => row.querySelectorAll('a[download][href]'),
        Document page => page.querySelectorAll('a[download][href]'),
        _ => const <Element>[],
      })
        link.attributes['href'],
    ],
    blockedTagEvidence: List.unmodifiable(blockedEvidence),
  );
}

RuleResult parseHtmlRules(SourceRules rules, PluginResponse response) {
  final dom = parsePluginDocument(response);
  try {
    final rows = dom.querySelectorAll(rules.items);
    if (rows.length > 100) throw const PluginDocumentError('静态网页作品条数超过限制。');
    if (rows.isEmpty &&
        (rules.empty == null || dom.querySelector(rules.empty!) == null)) {
      throw const PluginDocumentError('未找到作品结构或明确的空列表；动态网页不支持。');
    }
    return RuleResult(
      [for (final row in rows) _mapping(row, rules.fields)],
      next: rules.next == null
          ? null
          : pluginText(_select(dom, rules.next!), max: 2048),
    );
  } on FormatException {
    throw const PluginDocumentError('静态网页选择器不受支持。');
  }
}

PluginRow parseHtmlDetail(SourceRules rules, PluginResponse response) =>
    _mapping(parsePluginDocument(response), rules.detailFields!);
