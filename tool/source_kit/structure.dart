import 'dart:convert';
import 'dart:io';

import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/html/html_rules.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';

import 'workspace.dart';

final _name = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_-]{0,39}$');
final _credential = RegExp(
  r'auth|token|password|secret|session|cookie|signature|api[_-]?key',
  caseSensitive: false,
);

bool _safeName(String key) => _name.hasMatch(key) && !_credential.hasMatch(key);

/// Print shape only. Values, text nodes, URL attributes and scripts stay local.
void inspectStructure(File input, void Function(String) log) {
  final data = readBounded(input, pluginDocumentLimit);
  final lines = <String>{};
  if (input.path.endsWith('.html')) {
    final document = parsePluginDocument(
      PluginResponse(Uri.https('fixture.example', '/'), 200, data),
    );
    for (final el in document.querySelectorAll('body *')) {
      final name = el.localName;
      if (name == null ||
          !_safeName(name) ||
          {'script', 'style', 'noscript', 'input'}.contains(name)) {
        continue;
      }
      final attributes =
          el.attributes.keys.whereType<String>().where(_safeName);
      lines.add([name, ...attributes.map((key) => '@$key')].take(10).join(' '));
      if (lines.length >= 100) break;
    }
  } else {
    void visit(Object? node, String path, int depth) {
      if (depth > 8 || lines.length >= 100) return;
      final at = path.isEmpty ? r'$' : path;
      switch (node) {
        case Map map:
          lines.add('$at  object');
          for (final key in map.keys.whereType<String>().where(_safeName)) {
            visit(map[key], path.isEmpty ? key : '$path.$key', depth + 1);
            if (lines.length >= 100) break;
          }
        case List list:
          lines.add('$at  array[${list.length}]');
          if (list.isNotEmpty) {
            visit(list.first, path.isEmpty ? '0' : '$path.*', depth + 1);
          }
        default:
          lines.add('$at  ${node.runtimeType}');
      }
    }

    visit(jsonDecode(utf8.decode(data)), '', 0);
  }
  for (final line in lines) {
    log(line);
  }
}
