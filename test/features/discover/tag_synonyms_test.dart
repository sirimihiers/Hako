import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/data/tag_synonyms.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('词表约束与完整性', () {
    test('收录不少于 200 组高频概念，英文主标签严格为单个无空格 Booru 标签', () {
      expect(tagSynonymConcepts.length, greaterThanOrEqualTo(200));
      for (final concept in tagSynonymConcepts) {
        expect(concept.en, isNotEmpty);
        expect(
          RegExp(r'\s').hasMatch(concept.en),
          isFalse,
          reason: '${concept.en} 不应包含空白，避免触发 Danbooru 多标签上限',
        );
        expect(concept.en, equals(concept.en.toLowerCase()));
        expect(concept.en.startsWith('#'), isFalse);
        expect(concept.en.startsWith('-'), isFalse);
        expect(concept.en.startsWith('~'), isFalse);
        expect(concept.ja, isNotEmpty);
        expect(concept.zh, isNotEmpty);
      }
    });

    test('词库严禁包含任何永久黑名单敏感词及其变体', () {
      final blockedNormalized = <String>{
        for (final tag in ContentRules.blockedTags) ...[
          ContentRules.normalizeTag(tag),
          normalizeTagSynonymToken(tag),
        ],
      };
      for (final concept in tagSynonymConcepts) {
        final terms = <String>[
          concept.en,
          ...concept.enAliases,
          concept.ja,
          ...concept.jaAliases,
          concept.zh,
          ...concept.zhAliases,
        ];
        for (final term in terms) {
          final rawLower = ContentRules.normalizeTag(term);
          final normalized = normalizeTagSynonymToken(term);
          expect(
            blockedNormalized.contains(rawLower) ||
                blockedNormalized.contains(normalized) ||
                ContentRules.isBlockedTag(term),
            isFalse,
            reason: '词库绝不允许出现黑名单敏感词: $term',
          );
        }
      }
    });

    test('所有规范化词条归属唯一概念，不产生跨组歧义冲突', () {
      final seen = <String, String>{};
      for (final concept in tagSynonymConcepts) {
        final terms = <String>{
          normalizeTagSynonymToken(concept.en),
          for (final a in concept.enAliases) normalizeTagSynonymToken(a),
          normalizeTagSynonymToken(concept.ja),
          for (final a in concept.jaAliases) normalizeTagSynonymToken(a),
          normalizeTagSynonymToken(concept.zh),
          for (final a in concept.zhAliases) normalizeTagSynonymToken(a),
        }..remove('');
        for (final term in terms) {
          final existing = seen[term];
          expect(
            existing,
            isNull,
            reason: '词条 "$term" 同时出现在 "${concept.en}" 与 "$existing"',
          );
          seen[term] = concept.en;
        }
      }
    });
  });

  group('expandLocalEquivalents', () {
    test('支持中/英/日互映，忽略 #、下划线/空格与大小写', () {
      final fromZh = expandLocalEquivalents('白毛');
      final fromZhTrad = expandLocalEquivalents('白髮');
      final fromEn = expandLocalEquivalents('#White_Hair');
      final fromEnSpace = expandLocalEquivalents('  white   hair ');
      final fromJa = expandLocalEquivalents('白髪');

      expect(fromZh, equals(fromZhTrad));
      expect(fromZh, equals(fromEn));
      expect(fromZh, equals(fromEnSpace));
      expect(fromZh, equals(fromJa));
      expect(
        fromZh,
        containsAll(['white hair', '白髪', '白毛', '白发', '白髮']),
      );
    });

    test('支持简繁变体与常见二次元俗称展开', () {
      expect(
        expandLocalEquivalents('黑丝'),
        containsAll(['black pantyhose', '黒タイツ', '黒スト', '黑絲', '黑丝']),
      );
      expect(
        expandLocalEquivalents('雙馬尾'),
        containsAll(['twintails', 'ツインテール', '雙馬尾', '双马尾']),
      );
      expect(
        expandLocalEquivalents('jk制服'),
        containsAll(['school uniform', '制服', '女子高生', '校服', 'jk']),
      );
    });

    test('未命中词库时返回规范化自身的单元素集合，空输入返回空集', () {
      expect(expandLocalEquivalents('#Custom_Tag_XYZ'), {'custom tag xyz'});
      expect(expandLocalEquivalents(''), isEmpty);
      expect(expandLocalEquivalents('###'), isEmpty);
    });
  });

  group('translateForTarget', () {
    test('按目标源站语种返回最佳主标签，已属目标语种或未知词原样保留', () {
      expect(translateForTarget('白毛', TagSynonymTarget.booruEn), 'white_hair');
      expect(translateForTarget('白毛', TagSynonymTarget.pixivJa), '白髪');
      expect(translateForTarget('白毛', TagSynonymTarget.hanimeZh), '白毛');

      expect(
        translateForTarget('white_hair', TagSynonymTarget.booruEn),
        'white_hair',
      );
      expect(translateForTarget('white_hair', TagSynonymTarget.pixivJa), '白髪');
      expect(
        translateForTarget('white_hair', TagSynonymTarget.hanimeZh),
        '白毛',
      );

      expect(translateForTarget('白髪', TagSynonymTarget.booruEn), 'white_hair');
      expect(translateForTarget('白髪', TagSynonymTarget.pixivJa), '白髪');
      expect(translateForTarget('白髪', TagSynonymTarget.hanimeZh), '白毛');

      expect(
        translateForTarget('黑丝', TagSynonymTarget.booruEn),
        'black_pantyhose',
      );
      expect(translateForTarget('黑丝', TagSynonymTarget.pixivJa), '黒タイツ');
      expect(translateForTarget('黑丝', TagSynonymTarget.hanimeZh), '黑丝');

      expect(
        translateForTarget('MyCustom_Tag', TagSynonymTarget.booruEn),
        'MyCustom_Tag',
      );
      expect(
        translateForTarget('rating:safe', TagSynonymTarget.pixivJa),
        'rating:safe',
      );
    });
  });

  group('rewriteQuery', () {
    test('严格 1 对 1 改写普通标签并保留 OR、-tag 与全部元标签', () {
      final parsed = DiscoverTagQuery.parse(
        '白毛 蓝瞳 OR 红瞳 -眼镜 rating:safe type:image is:sfw filetype:png width:>=1200 height:>800 order:score',
      );

      final booru = rewriteQuery(parsed, TagSynonymTarget.booruEn);
      expect(
        booru.query,
        'white_hair rating:safe type:image is:sfw filetype:png width:>=1200 height:>800 order:score blue_eyes OR red_eyes -glasses',
      );
      expect(
        booru.includeQuery,
        'white_hair rating:safe type:image is:sfw filetype:png width:>=1200 height:>800 order:score blue_eyes OR red_eyes',
      );
      expect(booru.changes, [
        (from: '白毛', to: 'white_hair'),
        (from: '蓝瞳', to: 'blue_eyes'),
        (from: '红瞳', to: 'red_eyes'),
        (from: '-眼镜', to: '-glasses'),
      ]);

      final pixiv = rewriteQuery(parsed, TagSynonymTarget.pixivJa);
      expect(
        pixiv.includeQuery,
        '白髪 rating:safe type:image is:sfw filetype:png width:>=1200 height:>800 order:score 青目 OR 赤目',
      );
    });

    test('双标签不会膨胀超过 Danbooru 匿名 2 标签上限', () {
      final parsed = DiscoverTagQuery.parse('白毛 蓝瞳');
      final booru = rewriteQuery(parsed, TagSynonymTarget.booruEn);
      expect(booru.query, 'white_hair blue_eyes');
      expect(booru.query.split(' '), hasLength(2));
    });

    test('未发生跨语言改写时 changes 为空', () {
      final parsed = DiscoverTagQuery.parse('white_hair -glasses rating:g');
      final booru = rewriteQuery(parsed, TagSynonymTarget.booruEn);
      expect(booru.hasChanges, isFalse);
      expect(booru.query, 'white_hair rating:g -glasses');
    });
  });

  group('SourcesPreferences 多源语种映射', () {
    test('buildTagSearchSources 与 buildDiscoverTagSources 按目标源站自动改写', () {
      final client = MockClient((_) async => http.Response('[]', 200));
      addTearDown(client.close);

      const prefs = SourcesPreferences(
        pixivCookie: 'PHPSESSID=s',
        enableDanbooru: true,
        enableSakugabooru: true,
        enableHanime: true,
        customSources: [
          CustomSourceConfig(
            id: 'yande',
            name: 'Yande',
            type: CustomSourceType.moebooru,
            host: 'yande.re',
          ),
        ],
      );

      final searchSources =
          prefs.buildTagSearchSources('白毛 -眼镜', client: client);
      expect(
        searchSources.whereType<PixivTagSearchFeedSource>().single.word,
        '白髪',
      );
      expect(
        searchSources.whereType<HanimeFeedSource>().single.query,
        '白毛',
      );
      expect(
        searchSources.whereType<DanbooruFeedSource>().single.tags,
        'white_hair -glasses',
      );
      expect(
        searchSources.whereType<SakugabooruFeedSource>().single.tags,
        'white_hair -glasses',
      );
      expect(
        searchSources.whereType<CustomBooruFeedSource>().single.tags,
        'white_hair -glasses',
      );

      final hanimeFromEn = prefs.buildTagSearchSources('white_hair', client: client);
      expect(
        hanimeFromEn.whereType<HanimeFeedSource>().single.query,
        '白毛',
      );
      expect(
        hanimeFromEn.whereType<DanbooruFeedSource>().single.tags,
        'white_hair',
      );

      final discoverSources = prefs.buildDiscoverTagSources(
        tagQuery: '黑丝 -眼镜',
        pixivWord: '黑丝',
        client: client,
      );
      expect(
        discoverSources.whereType<PixivTagSearchFeedSource>().single.word,
        '黒タイツ',
      );
      expect(
        discoverSources.whereType<DanbooruFeedSource>().single.tags,
        'black_pantyhose -glasses',
      );
      expect(
        discoverSources.whereType<HanimeFeedSource>().single.query,
        '黑丝',
      );
    });
  });
}
