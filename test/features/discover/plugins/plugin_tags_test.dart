import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/html/html_rules.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';
import 'package:hako/features/discover/data/plugins/plugin_feed_source.dart';
import 'package:hako/features/discover/data/plugins/templates/booru_template.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/source_request_queue.dart';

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

  test('parsePluginTags 在残缺或混合分隔标签中保留永久黑名单证据', () {
    final mixedSingle = parsePluginTags('1girl loli, cute');
    expect(mixedSingle.tags, isNull);
    expect(mixedSingle.blockedEvidence, contains('loli'));

    final mixedHash = parsePluginTags('1girl #loli, cute');
    expect(mixedHash.tags, isNull);
    expect(mixedHash.blockedEvidence, contains('loli'));

    final mixedPhrase = parsePluginTags('1girl real person, cute');
    expect(mixedPhrase.tags, isNull);
    expect(mixedPhrase.blockedEvidence, contains('real person'));

    final plainPhrase = parsePluginTags('1girl real person');
    expect(plainPhrase.tags, isNull);
    expect(plainPhrase.blockedEvidence, contains('real person'));

    final trailingEmpty = parsePluginTags('a, , loli');
    expect(trailingEmpty.tags, isNull);
    expect(trailingEmpty.blockedEvidence, contains('loli'));

    final brokenList = parsePluginTags(['loli', 'bad\nline']);
    expect(brokenList.tags, isNull);
    expect(brokenList.blockedEvidence, contains('loli'));
  });

  test('HTML 单节点多标签无法绕过永久黑名单，混合分隔仍保留黑名单证据', () {
    final rules = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'local.site.example.html',
      'name': 'HTML Test',
      'version': '1.0.0',
      'type': 'html',
      'baseUrl': 'https://html.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        },
      ],
      'rules': {
        'browse': '/list',
        'items': '.item',
        'fields': {
          'id': '.id',
          'media': 'img@src',
          'tags': '.tags',
          'rating': '.rating',
        },
        'pagination': 'none',
      },
    }))).rules!;
    final parsed = parseHtmlRules(
      rules,
      PluginResponse(
        Uri.parse('https://html.example/list'),
        200,
        utf8.encode('''
          <div class="item">
            <span class="id">1</span>
            <img src="https://html.example/1.jpg" />
            <div class="tags">loli, anime</div>
            <span class="rating">g</span>
          </div>
          <div class="item">
            <span class="id">2</span>
            <img src="https://html.example/2.jpg" />
            <span class="tags">real_person 1girl</span>
            <span class="rating">g</span>
          </div>
          <div class="item">
            <span class="id">3</span>
            <img src="https://html.example/3.jpg" />
            <div class="tags">1girl loli, cute</div>
            <span class="rating">g</span>
          </div>
          <div class="item">
            <span class="id">4</span>
            <img src="https://html.example/4.jpg" />
            <span class="tags">safe</span>
            <span class="tags">real_person 1girl</span>
            <span class="rating">g</span>
          </div>
        '''),
      ),
    );
    expect(parsed.rows[0].values['tags'], ['loli', 'anime']);
    expect(parsed.rows[0].blockedTagEvidence, contains('loli'));
    expect(parsed.rows[1].values['tags'], ['real_person', '1girl']);
    expect(parsed.rows[1].blockedTagEvidence, contains('real person'));
    expect(parsed.rows[2].values['tags'], isNull);
    expect(parsed.rows[2].blockedTagEvidence, contains('loli'));
    expect(parsed.rows[3].values['tags'], ['safe', 'real_person', '1girl']);
    expect(parsed.rows[3].blockedTagEvidence, contains('real person'));
  });

  test('混合分隔黑名单行残缺时仍将证据合入 detachedEvidence 并拦截同 ID 作品', () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.mixedtags',
      'name': 'Mixed Tags',
      'version': '1.0.0',
      'type': 'json',
      'baseUrl': 'https://mixed.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        },
      ],
      'rules': {
        'browse': '/posts',
        'items': 'items',
        'fields': {
          'id': 'id',
          'media': 'media',
          'tags': 'tags',
          'rating': 'rating',
        },
        'pagination': 'none',
      },
    })));
    final runtime = PluginRuntime(
      manifest,
      SourceRequestQueue(),
      (_) => _StaticTagsTransport(jsonEncode({
        'items': [
          {
            'id': 'same-id',
            'media': 'https://mixed.example/clean.jpg',
            'tags': ['landscape'],
            'rating': 'g',
          },
          {
            'id': 'same-id',
            'media': 'https://mixed.example/dirty.jpg',
            'tags': '1girl loli, cute',
            'rating': 'g',
          },
        ],
      })),
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [source]);
    addTearDown(() {
      controller.dispose();
      source.dispose();
      runtime.dispose();
    });
    await controller.refresh();
    expect(controller.items, isEmpty);
  });

  test('超长标签组、控制字符与超量 Booru 标签均保留永久黑名单证据并拦截同 ID 作品', () async {
    final overlong = parsePluginTags('${'a' * 121} loli, cute');
    expect(overlong.tags, isNull);
    expect(overlong.blockedEvidence, contains('loli'));

    final ctrlComma = parsePluginTags('ok, bad\nline real person');
    expect(ctrlComma.tags, isNull);
    expect(ctrlComma.blockedEvidence, contains('real person'));

    final ctrlList = parsePluginTags(['ok', 'bad\x00loli']);
    expect(ctrlList.tags, isNull);
    expect(ctrlList.blockedEvidence, contains('loli'));

    final ctrlSingle = parsePluginTags('${'a' * 121}\x00real\x00person');
    expect(ctrlSingle.tags, isNull);
    expect(ctrlSingle.blockedEvidence, contains('real person'));

    final booruTags = [
      for (var i = 0; i < 260; i++) 'tag_$i',
      'real_person',
    ].join(' ');
    final booruManifest = _booruManifest();
    final booruParsed = parseBooruPlugin(
      booruManifest,
      PluginResponse(
        Uri.parse('https://booru.example/post.json'),
        200,
        utf8.encode(jsonEncode([
          {
            'id': 77,
            'rating': 's',
            'tags': booruTags,
            'file_url': 'https://booru.example/77.jpg',
            'sample_url': 'https://booru.example/77-sample.jpg',
          }
        ])),
      ),
      null,
    );
    expect(booruParsed.rows.single.values['tags'], isNull);
    expect(booruParsed.rows.single.blockedTagEvidence, contains('real person'));

    final booruRuntime = PluginRuntime(
      booruManifest,
      SourceRequestQueue(),
      (_) => _StaticTagsTransport(jsonEncode([
        {
          'id': 77,
          'rating': 's',
          'tags': 'landscape',
          'file_url': 'https://booru.example/77-clean.jpg',
          'sample_url': 'https://booru.example/77-clean-sample.jpg',
        },
        {
          'id': 77,
          'rating': 's',
          'tags': booruTags,
          'file_url': 'https://booru.example/77-dirty.jpg',
          'sample_url': 'https://booru.example/77-dirty-sample.jpg',
        },
      ])),
    );
    final booruSource = PluginFeedSource(
      booruRuntime,
      booruManifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [booruSource]);
    addTearDown(() {
      controller.dispose();
      booruSource.dispose();
      booruRuntime.dispose();
    });
    await controller.refresh();
    expect(controller.items, isEmpty);
  });

  test('HTML 单节点普通多词标签保留完整整词，多词个人屏蔽词仍可命中', () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.htmlcustom',
      'name': 'HTML Custom',
      'version': '1.0.0',
      'type': 'html',
      'baseUrl': 'https://html.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        },
      ],
      'rules': {
        'browse': '/posts',
        'items': '.item',
        'fields': {
          'id': '.id',
          'media': 'img@src',
          'tags': '.tags',
          'rating': '.rating',
        },
        'pagination': 'none',
      },
    })));
    final htmlBody = '''
      <div class="item">
        <span class="id">1</span>
        <img src="https://html.example/1.jpg" />
        <span class="tags">blue sky</span>
        <span class="rating">g</span>
      </div>
    ''';
    final parsed = parseHtmlRules(
      manifest.rules!,
      PluginResponse(
        Uri.parse('https://html.example/posts'),
        200,
        utf8.encode(htmlBody),
      ),
    );
    expect(parsed.rows.single.values['tags'], ['blue sky']);

    final customStore = CustomBlockedTagsStore.memory(initial: ['blue sky']);
    final runtime = PluginRuntime(
      manifest,
      SourceRequestQueue(),
      (_) => _StaticTagsTransport(htmlBody),
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(
      sources: [source],
      customBlockedTagsStore: customStore,
    );
    addTearDown(() {
      controller.dispose();
      source.dispose();
      runtime.dispose();
      customStore.dispose();
    });
    await controller.refresh();
    expect(controller.items, isEmpty);
  });

  test('Danbooru 模板混合类型标签字段仍提取永久黑名单证据并按双顺序拦截同 ID 作品', () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.danbooru.mixed',
      'name': 'Danbooru Mixed',
      'version': '1.0.0',
      'type': 'booru',
      'template': 'danbooru',
      'baseUrl': 'https://danbooru.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        },
      ],
    })));
    const cleanRow = {
      'id': 91,
      'rating': 'g',
      'tag_string': 'landscape',
      'file_url': 'https://danbooru.example/91-clean.jpg',
      'large_file_url': 'https://danbooru.example/91-clean-sample.jpg',
      'file_ext': 'jpg',
    };
    const mixedRows = [
      {
        'id': 91,
        'rating': 'g',
        'tag_string': 'real_person',
        'tags': <Object?>[],
        'file_url': 'https://danbooru.example/91-dirty.jpg',
        'large_file_url': 'https://danbooru.example/91-dirty-sample.jpg',
        'file_ext': 'jpg',
      },
      {
        'id': 91,
        'rating': 'g',
        'tag_string': 'landscape',
        'tags': ['real_person'],
        'file_url': 'https://danbooru.example/91-dirty2.jpg',
        'large_file_url': 'https://danbooru.example/91-dirty2-sample.jpg',
        'file_ext': 'jpg',
      },
    ];
    for (final mixed in mixedRows) {
      final parsed = parseBooruPlugin(
        manifest,
        PluginResponse(
          Uri.parse('https://danbooru.example/posts.json'),
          200,
          utf8.encode(jsonEncode([mixed])),
        ),
        null,
      );
      expect(parsed.rows.single.values['tags'], isNull);
      expect(parsed.rows.single.blockedTagEvidence, contains('real person'));

      for (final order in [
        [cleanRow, mixed],
        [mixed, cleanRow],
      ]) {
        final runtime = PluginRuntime(
          manifest,
          SourceRequestQueue(),
          (_) => _StaticTagsTransport(jsonEncode(order)),
        );
        final source = PluginFeedSource(
          runtime,
          manifest.descriptor.channels.single,
          const PluginQuery(),
        );
        final controller = FeedController(sources: [source]);
        addTearDown(() {
          controller.dispose();
          source.dispose();
          runtime.dispose();
        });
        await controller.refresh();
        expect(controller.items, isEmpty);
      }
    }
  });
}

final class _StaticTagsTransport implements PluginTransport {
  _StaticTagsTransport(this.body);
  final String body;

  @override
  Future<PluginResponse> fetch(
    PluginRequest request,
    PluginCancellation token,
  ) async {
    token.check();
    return PluginResponse(request.uri, 200, utf8.encode(body));
  }
}
