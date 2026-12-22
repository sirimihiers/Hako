import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:path/path.dart' as p;

import '../../tool/source_kit.dart';
import '../support/plugin_save_fixture.dart';

void main() {
  late Directory root;
  late List<String> output;
  Future<int> run(List<String> args) => runKit(args, output.add);

  setUp(() async {
    output = [];
    root = await Directory.systemTemp.createTemp('hako-source-kit-');
  });
  tearDown(() => root.delete(recursive: true));

  test('仓库内的图集、视频和两站解析样本可独立回放，只有清单会被打包', () async {
    expect(await run(['validate', 'sources']), 0, reason: output.join('\n'));
    expect(await run(['test', 'sources']), 0, reason: output.join('\n'));
    expect(await run(['pack', 'sources', root.path]), 0,
        reason: output.join('\n'));
    final files = root
        .listSync()
        .whereType<File>()
        .map((entry) => p.basename(entry.path));
    expect(
        files,
        containsAll([
          'local.example-gallery-1.0.0.hakosource',
          'local.example-video-1.0.0.hakosource'
        ]));
    expect(
        files
            .any((name) => name.contains('iwara') || name.contains('exhentai')),
        isFalse);
    expect(await run(['pack', 'sources/iwara', root.path]), 1);
    for (final site in [
      'iwara',
      'exhentai',
      'example-gallery',
      'example-video'
    ]) {
      expect(await run(['inspect', 'sources/$site']), 0,
          reason: output.join('\n'));
    }
  });

  for (final type in ['json', 'html', 'booru']) {
    for (final kind in ['image', 'video']) {
      test('$type $kind 从创建到回读，可重现且不会覆盖同版本改动', () async {
        final dir = p.join(root.path, 'demo');
        final config = File(p.join(dir, 'source.json'));
        final out = p.join(root.path, 'out');
        expect(await run(['create', dir, type, kind]), 0);
        expect(await run(['create', dir, type, kind]), 1);
        expect(await run(['validate', config.path]), 0);
        expect(await run(['test', dir]), 0, reason: output.join('\n'));
        expect(await run(['pack', dir, out]), 0, reason: output.join('\n'));
        final packed = File(p.join(out, 'local.demo-1.0.0.hakosource'));
        final bytes = packed.readAsBytesSync();
        expect(await run(['validate', packed.path]), 0);
        final fixture = PluginFixture();
        addTearDown(fixture.store.dispose);
        final preview = await fixture.store.previewPlugin(bytes);
        expect(preview.manifest.canonical,
            SourceManifest.fromBytes(config.readAsBytesSync()).canonical);
        await fixture.store.installPlugin(preview);
        final sources = fixture.store.prefs.buildTagSearchSources('sky');
        expect(
            sources.where((s) => s.key == 'plugin:local.demo:default:latest'),
            hasLength(1));
        for (final source in sources) {
          source.dispose();
        }
        expect(fixture.requests, isEmpty);
        expect(await run(['pack', dir, out]), 0);
        final data = jsonDecode(config.readAsStringSync()) as Map;
        data['name'] = 'Changed';
        config.writeAsStringSync(jsonEncode(data));
        expect(await run(['pack', dir, out]), 1);
        expect(packed.readAsBytesSync(), bytes);
      });
    }
  }

  test('模拟字段改名时定位到用例和字段，修复规则后恢复，不输出字段值', () async {
    final dir = p.join(root.path, 'gallery');
    await run(['create', dir]);
    final file = File(p.join(dir, 'fixtures', 'list.json'));
    file.writeAsStringSync(
        file.readAsStringSync().replaceFirst('"title"', '"headline"'));
    expect(await run(['pack', dir, p.join(root.path, 'out')]), 1);
    expect(Directory(p.join(root.path, 'out')).existsSync(), isFalse);
    expect(output.last, contains('gallery #1'));
    expect(output.last, contains('expect.items[0].title'));
    expect(output.join(), isNot(contains('Clouds')));
    final source = File(p.join(dir, 'source.json'));
    source.writeAsStringSync(source
        .readAsStringSync()
        .replaceFirst('"title": "title"', '"title": "headline"'));
    expect(await run(['test', dir]), 0);
    final suite = File(p.join(dir, 'cases.json'));
    suite.writeAsStringSync(
        suite.readAsStringSync().replaceFirst('q=sky', 'q=wrong'));
    expect(await run(['test', dir]), 1);
    expect(output.last, contains('request'));
  });

  test('拒绝越界样本路径、坏清单、未注册解析器和重复站点 ID', () async {
    final dir = p.join(root.path, 'demo');
    await run(['create', dir]);
    final suite = File(p.join(dir, 'cases.json'));
    final original = suite.readAsStringSync();
    suite.writeAsStringSync(original.replaceFirst('list.json', '../list.json'));
    expect(await run(['test', dir]), 1);
    suite.writeAsStringSync(original);
    final source = File(p.join(dir, 'source.json'));
    source.writeAsStringSync(
        source.readAsStringSync().replaceFirst('demo.example', 'youtu.be'));
    expect(await run(['validate', dir]), 1);
    final other = p.join(root.path, 'other');
    await run(['create', other]);
    File(p.join(other, 'source.json')).copySync(source.path);
    expect(await run(['test', root.path]), 1);
    expect(output.join(), contains('站点 ID 重复'));
    final draft = p.join(root.path, 'draft');
    expect(await run(['create', draft, 'dart']), 0);
    expect(await run(['test', draft]), 1);
    expect(output.last, contains('注册'));
  });

  test('结构查看只输出字段类型和属性名，离线代入单个样本，不暴露输入', () async {
    final raw = File(p.join(root.path, 'raw.json'))
      ..writeAsStringSync(
          '{"results":[{"id":"42","status":"active","rating":"general","file":{"type":"video"},"tags":[{"id":"private-value"}],"cookie":"private-value","title":"private-value"}]}');
    expect(await run(['inspect', raw.path]), 0);
    expect(output.join(), contains('results.*.tags.*.id'));
    expect(output.join(), isNot(contains('cookie')));
    expect(await run(['inspect', 'sources/iwara', raw.path]), 0);
    final html = File(p.join(root.path, 'raw.html'))
      ..writeAsStringSync(
          '<a href="private-value" class="private-value">private-value</a>');
    expect(await run(['inspect', html.path]), 0);
    expect(output.join(), contains('a @href'));
    expect(await run(['inspect', 'sources/exhentai', html.path]), 1);
    expect(output.join(), isNot(contains('private-value')));
  });

  test('混合有效行与残缺行回放时对齐 FeedAvailability.incomplete', () async {
    final dir = p.join(root.path, 'mixed');
    await run(['create', dir, 'json', 'image']);
    final fixture = File(p.join(dir, 'fixtures', 'list.json'));
    final decoded = jsonDecode(fixture.readAsStringSync()) as Map;
    final items = decoded['items'] as List;
    items.add({
      'id': '99',
      'title': 'Broken',
      'media': '/broken.png',
      'tags': ['sky'],
      'rating': 'invalid-rating',
    });
    fixture.writeAsStringSync(jsonEncode(decoded));

    final suiteFile = File(p.join(dir, 'cases.json'));
    final suite =
        jsonDecode(suiteFile.readAsStringSync()) as Map<String, dynamic>;
    final cases = (suite['cases'] as List).cast<Map<String, dynamic>>();
    for (final entry in cases) {
      (entry['expect'] as Map<String, dynamic>).remove('incomplete');
    }
    suiteFile.writeAsStringSync(jsonEncode(suite));
    expect(await run(['test', dir]), 1);
    expect(output.last, contains('部分条目未通过检查'));

    for (final entry in cases) {
      (entry['expect'] as Map<String, dynamic>)['incomplete'] = true;
    }
    suiteFile.writeAsStringSync(jsonEncode(suite));
    expect(await run(['test', dir]), 0, reason: output.join('\n'));
  });
}
