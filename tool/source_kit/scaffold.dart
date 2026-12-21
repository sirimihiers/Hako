import 'dart:convert';
import 'dart:io';

import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:path/path.dart' as p;

import 'workspace.dart';

/// Only writes to a new directory. The generated example can run immediately.
void scaffold(Directory dir, List<String> options) {
  final name = p.basename(p.normalize(dir.path));
  if (!RegExp(r'^[a-z][a-z0-9-]{0,31}$').hasMatch(name)) {
    throw const KitProblem('目录名应以小写字母开头，限 32 位小写字母、数字、短横线。');
  }
  final type = options.firstOrNull ?? 'json';
  final media = options.length > 1 ? options[1] : 'image';
  final host = options.length > 2 ? options[2] : '$name.example';
  if (options.length > 3 ||
      !{'json', 'html', 'booru', 'dart'}.contains(type) ||
      !{'image', 'video'}.contains(media) ||
      !isPluginPublicHost(host)) {
    throw const KitProblem('检查协议、媒体类型和 HTTPS 主机名。');
  }
  if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw const KitProblem('目标已存在，未覆盖任何文件。');
  }
  final html = type == 'html';
  final booru = type == 'booru';
  final video = media == 'video';
  final native = type == 'dart';
  final file = 'list.${html ? "html" : "json"}';
  final asset = '/42.${video ? "mp4" : "jpg"}';
  final row = {
    'id': 42,
    'rating': 'g',
    if (booru) ...{
      'tag_string': 'sky',
      'file_ext': video ? 'mp4' : 'jpg',
      'file_url': 'https://$host$asset',
    } else ...{
      'title': 'Clouds',
      'tags': ['sky'],
      'page': '/works/42',
      'media': asset,
      if (video) 'download_url': asset,
    }
  };
  final manifest = {
    'schemaVersion': 1,
    'id': 'local.$name',
    'name': name,
    'version': '1.0.0',
    'type': type,
    'baseUrl': 'https://$host',
    'media': [media],
    'channels': [
      {
        'id': 'latest',
        'features': ['browse', 'search']
      },
    ],
    if (booru)
      'template': 'danbooru'
    else
      'rules': {
        'browse': '/list?page={page}&limit={limit}',
        'search': '/search?q={query}&page={page}&limit={limit}',
        'pagination': 'page',
        'items': html ? 'article' : 'items',
        'fields': html
            ? {
                'id': 'a@data-id',
                'title': 'h2',
                'rating': 'a@data-rating',
                'media': '.file@href',
                'tags': '.tag',
                'page': '.work@href'
              }
            : {
                for (final key in [
                  'id',
                  'title',
                  'rating',
                  'media',
                  'tags',
                  'page'
                ])
                  key: key
              },
      },
  };
  String pretty(Object data) =>
      '${const JsonEncoder.withIndent('  ').convert(data)}\n';
  if (!native) SourceManifest.fromBytes(utf8.encode(pretty(manifest)));
  final testCase = {
    'file': file,
    'expect': {
      'items': [
        {
          'id': '42',
          'tags': ['sky'],
          if (!booru) 'title': 'Clouds',
          if (!native) ...{'kind': media, 'save': true},
        },
      ],
      'next': null,
    },
  };
  dir.createSync(recursive: true);
  void write(String path, String data) {
    File(p.join(dir.path, path))
      ..createSync(recursive: true, exclusive: true)
      ..writeAsStringSync(data);
  }

  if (native) {
    write('adapter.dart', _parser);
  } else {
    write('source.json', pretty(manifest));
  }
  write(
      'cases.json',
      pretty({
        if (native) 'parser': name,
        'cases': [
          testCase,
          if (!native && !booru)
            {
              ...testCase,
              'query': 'sky',
              'request': '/search?q=sky&page=1&limit=25'
            },
        ],
      }));
  write(
      'fixtures/$file',
      html
          ? '''<article>
  <a class="work" data-id="42" data-rating="g" href="/works/42"><h2>Clouds</h2></a>
  <a class="file" href="$asset" download>File</a>
  <span class="tag">sky</span>
</article>
'''
          : pretty(booru
              ? [row]
              : {
                  'items': [row]
                }));
}

const _parser = """import 'dart:convert';

import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';

RuleResult parse(PluginResponse response) {
  final doc = jsonDecode(decodePluginText(response));
  if (doc is! Map || doc['items'] is! List) {
    throw const PluginDocumentError('作品列表缺失。');
  }
  return RuleResult([
    for (final row in doc['items'] as List)
      PluginRow({
        'id': pluginText(row['id']),
        'title': pluginText(row['title']),
        'tags': pluginTags(row['tags']),
        'rating': pluginRating(row['rating'])?.name,
      }),
  ]);
}
""";
