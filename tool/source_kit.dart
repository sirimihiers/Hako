import 'dart:io';

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:path/path.dart' as p;

import 'source_kit/replay.dart';
import 'source_kit/scaffold.dart';
import 'source_kit/structure.dart';
import 'source_kit/workspace.dart';

const _help = '''
Hako Source Kit · 离线站点适配
  dart run tool/source_kit.dart create sources/name [json|html|booru|dart] [image|video] [主机名]
  dart run tool/source_kit.dart validate [站点目录或清单文件]
  dart run tool/source_kit.dart test [站点目录]
  dart run tool/source_kit.dart inspect 本地响应文件
  dart run tool/source_kit.dart inspect 站点目录 [本地响应文件] [用例序号，从 1 开始]
  dart run tool/source_kit.dart pack [站点目录] [输出目录]
默认检查 sources/ 下的站点，打包输出到 build/sources/。''';

Future<void> main(List<String> args) async {
  exitCode = await runKit(args, stdout.writeln);
}

Future<int> runKit(List<String> args, void Function(String) log) async {
  try {
    final action = args.firstOrNull;
    if (action == null || action == '--help' || action == 'help') {
      log(_help);
      return 0;
    }
    final target = Directory(args.length > 1 ? args[1] : 'sources');
    if (action == 'create' && args.length >= 2) {
      scaffold(target, args.skip(2).toList());
      log('已创建 ${target.path}');
      if (args.length > 2 && args[2] == 'dart') {
        final id = p.basename(p.normalize(target.path));
        final prefix = 'site_${id.replaceAll('-', '_')}';
        final path = p
            .relative(p.join(target.path, 'adapter.dart'),
                from: 'tool/source_kit')
            .replaceAll('\\', '/');
        log('在 tool/source_kit/parsers.dart 添加导入和注册项');
        log("import '$path' as $prefix;");
        log("'$id': $prefix.parse,");
      }
      return 0;
    }
    if (action == 'inspect' &&
        args.length == 2 &&
        File(target.path).existsSync()) {
      inspectStructure(File(target.path), log);
      return 0;
    }
    if (action == 'validate' &&
        args.length == 2 &&
        File(target.path).existsSync()) {
      final source = SourceManifest.fromBytes(readBounded(File(target.path)));
      log('通过 ${source.id} v${source.version}');
      return 0;
    }
    if (!{'validate', 'test', 'inspect', 'pack'}.contains(action) ||
        (action == 'inspect' && args.length < 2) ||
        args.length >
            (action == 'inspect'
                ? 4
                : action == 'pack'
                    ? 3
                    : 2)) {
      throw const KitProblem(_help);
    }
    final directories = discover(target);
    if (action == 'inspect' && directories.length != 1) {
      throw const KitProblem('请指定单个站点。');
    }
    final seen = <String>{};
    final packages = <SourceManifest>[];
    var errors = 0;
    for (final directory in directories) {
      final name = p.basename(directory.path);
      var context = name;
      try {
        final site = Site(directory);
        if (!seen.add(site.id)) throw const KitProblem('站点 ID 重复。');
        if (action == 'validate') {
          log('通过 $name · ${site.manifest?.descriptor.protocol.name ?? "Dart 解析器"}');
          continue;
        }
        final input =
            action == 'inspect' && args.length > 2 ? File(args[2]) : null;
        final selected = args.length == 4 ? int.tryParse(args[3]) ?? 0 : 1;
        if (selected < 1 || selected > site.cases.length) {
          throw const KitProblem('用例序号超出范围。');
        }
        var positive = false;
        for (var i = 0; i < site.cases.length; i++) {
          if (action == 'inspect' && i + 1 != selected) continue;
          final spec = site.cases[i];
          context = '$name #${i + 1}';
          final result = await replay(site, spec, input: input);
          if (action == 'inspect') {
            _inspect(context, result, log);
            if (result['failure'] != null || result['incomplete'] == true) {
              errors++;
            }
            continue;
          }
          compareReplay(spec['expect'] as Json, result);
          if (result['items'] case final List items when items.isNotEmpty) {
            positive = true;
          }
        }
        if (action == 'inspect') continue;
        if (!positive) throw const KitProblem('至少需要一条能解析出作品的用例。');
        if (site.manifest case final manifest?) packages.add(manifest);
        log('通过 $name · ${site.cases.length} 条${site.parser == null ? "" : "（仅解析）"}');
      } catch (e) {
        log('失败 $context · ${_message(e)}');
        errors++;
      }
    }
    if (errors != 0) return 1;
    if (action == 'pack') {
      if (packages.isEmpty) throw const KitProblem('Dart 解析样例不可打包为清单。');
      final output = Directory(args.length > 2 ? args[2] : 'build/sources');
      for (final manifest in packages) {
        pack(manifest, output);
      }
      log('已校验并输出 ${packages.length} 份清单到 ${output.path}');
    }
    return 0;
  } catch (e) {
    log('失败 · ${_message(e)}');
    return 1;
  }
}

String _message(Object e) => switch (e) {
      KitProblem error => error.message,
      FeedSourceException error => error.kind.name,
      SourceManifestProblem error => error.toString(),
      FileSystemException _ => '请检查目录、文件及读写权限。',
      FormatException _ => '响应格式异常。',
      _ => '解析异常，请检查样本和字段类型。',
    };

void _inspect(String name, Json result, void Function(String) log) {
  if (result['failure'] case final String kind) {
    log('$name · $kind');
    return;
  }
  final rows = result['items'] as List<Json>;
  log('$name · ${rows.length} 项 · ${result["next"] == null ? "末页" : "有下一页"}'
      '${result["incomplete"] == true ? " · 部分条目结构或媒体异常" : ""}');
  for (final row in rows.take(3)) {
    final fields = row.keys.where((key) => row[key] != null && row[key] != '');
    log('  ${fields.join(", ")}${row["save"] == null ? "" : " · 保存候选 ${row["save"]}"}');
  }
}
