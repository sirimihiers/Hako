import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';
import 'package:hako/features/discover/data/plugins/templates/booru_template.dart';

SourceManifest _booruManifest() => SourceManifest.fromBytes(
      utf8.encode(jsonEncode({
        'schemaVersion': 1,
        'id': 'local.site.example.booru',
        'name': 'Booru Test',
        'version': '1.0.0',
        'type': 'booru',
        'template': 'moebooru',
        'baseUrl': 'https://booru.example',
        'media': ['image'],
        'channels': [
          {
            'id': 'latest',
            'features': ['browse', 'search']
          },
        ],
      })),
    );

void main() {
  test('JSON 数组保留每个元素内部空格并执行长度与控制字符校验', () {
    expect(
      pluginTags(['real person', 'blue eyes', 'real person']),
      ['real person', 'blue eyes'],
    );
    expect(pluginTags([]), isNull);
    expect(pluginTags(List.filled(257, 'ok')), isNull);
    expect(pluginTags(['ok', 'bad\nline']), isNull);
    expect(pluginTags(['ok', 'a' * 121]), isNull);
  });

  test('Booru 固定模板显式按空白分隔解析，不拆逗号', () {
    expect(
      pluginTags(
        '1girl blue_eyes real_person 1,000_yen',
        whitespaceSeparated: true,
      ),
      ['1girl', 'blue_eyes', 'real_person', '1,000_yen'],
    );
    final result = parseBooruPlugin(
      _booruManifest(),
      PluginResponse(
        Uri.parse('https://booru.example/post.json'),
        200,
        utf8.encode(jsonEncode([
          {
            'id': 1,
            'rating': 's',
            'tags': '1girl blue_eyes real_person 1,000_yen',
            'file_url': 'https://booru.example/image.jpg',
            'sample_url': 'https://booru.example/sample.jpg',
            'preview_url': 'https://booru.example/preview.jpg',
          }
        ])),
      ),
      null,
    );
    final tags = result.rows.single.values['tags'] as List<String>;
    expect(tags, ['1girl', 'blue_eyes', 'real_person', '1,000_yen']);
    expect(tags.any(ContentRules.isBlockedTag), isTrue);
  });

  test('通用逗号字符串保留组内空格，并拦截混合分隔夹带的黑名单标签', () {
    expect(pluginTags('real person, 1girl'), ['real person', '1girl']);
    expect(pluginTags('blue eyes, 1girl'), ['blue eyes', '1girl']);
    expect(
      pluginTags('real personality, childhood'),
      ['real personality', 'childhood'],
    );
    expect(pluginTags('1girl loli, cute'), isNull);
    expect(pluginTags('1girl #loli, cute'), isNull);
    expect(pluginTags('1girl real person, cute'), isNull);
    expect(pluginTags('a, , b'), isNull);
    expect(pluginTags('a,'), isNull);
  });

  test('通用无逗号字符串保留多词黑名单证据并兼容普通空白分隔', () {
    expect(pluginTags('real person'), ['real person']);
    expect(pluginTags('  #REAL__PERSON  '), ['#REAL__PERSON']);
    expect(
      pluginTags('real person')!.any(ContentRules.isBlockedTag),
      isTrue,
    );
    expect(pluginTags('1girl real person'), isNull);
    expect(pluginTags('1girl blue eyes'), ['1girl', 'blue', 'eyes']);
    expect(pluginTags('1girl loli'), ['1girl', 'loli']);
    expect(
        pluginTags('1girl real personality'), ['1girl', 'real', 'personality']);
    expect(pluginTags('   '), isNull);
  });
}
