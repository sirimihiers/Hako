import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';

FeedItem _item({
  ContentRating rating = ContentRating.general,
  List<String> tags = const [],
}) {
  return FeedItem(
    id: 'test:${tags.join(',')}:$rating',
    source: SourceId.bluesky,
    kind: MediaKind.image,
    rating: rating,
    hasExplicitAdultRating: rating == ContentRating.adult,
    mediaUrl: 'https://cdn.example.test/a.jpg',
    pageUrl: 'https://example.test/post/1',
    authorName: 'tester',
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 8),
  );
}

void main() {
  const rules = ContentRules();

  test('独立屏蔽使用完整标签，不改变普通成人分级', () {
    const heavy = ContentBlockPreferences(blockHeavy: true);
    const guro = ContentBlockPreferences(blockGuro: true);
    expect(heavy.allows(_item(tags: ['SCAT'])), isFalse);
    expect(guro.allows(_item(tags: ['R-18G'])), isFalse);
    expect(heavy.allows(_item(tags: ['guro'])), isTrue);
    expect(guro.allows(_item(tags: ['scat'])), isTrue);
    expect(guro.allows(_item(tags: ['gorgeous', 'R-18'])), isTrue);
    expect(heavy.allows(_item(rating: ContentRating.adult)), isTrue);
    expect(heavy.enabledGroups, {ContentBlockGroup.heavy});
    expect(guro.enabledGroups, {ContentBlockGroup.guro});
    expect(
      const ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.heavy},
      ).blockHeavy,
      isTrue,
    );
  });

  group('8 个内容屏蔽组引擎', () {
    test('枚举元数据完整且通用/NSFW 分界清晰', () {
      expect(ContentBlockGroup.values, hasLength(8));
      expect(
        ContentBlockGroup.values.map((g) => g.key).toSet(),
        hasLength(8),
      );
      expect(
        ContentBlockGroup.values.where((g) => !g.nsfwOnly),
        [
          ContentBlockGroup.aiGenerated,
          ContentBlockGroup.heavy,
          ContentBlockGroup.guro,
        ],
      );
      expect(
        ContentBlockGroup.values.where((g) => g.nsfwOnly),
        [
          ContentBlockGroup.nsfwMale,
          ContentBlockGroup.nsfwFurry,
          ContentBlockGroup.nsfwFutanari,
          ContentBlockGroup.nsfwNtr,
          ContentBlockGroup.nsfwTentacle,
        ],
      );
    });

    test('标签规范化去前导 #、下划线转空格、折叠空白并保持完整匹配', () {
      const prefs = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.aiGenerated},
      );
      for (final tag in [
        '#AI_Generated',
        '  ai__generated  ',
        'AI-Generated',
        'Stable_Diffusion',
        '#NovelAI',
        'AIイラスト',
        'AI绘画',
        'Midjourney',
        '#AI_Art',
      ]) {
        expect(
          prefs.allows(_item(rating: ContentRating.general, tags: [tag])),
          isFalse,
          reason: tag,
        );
      }
      // 不做子串误伤
      for (final safe in ['ai', 'maid', 'detail', 'painting', 'artist']) {
        expect(
          prefs.allows(_item(rating: ContentRating.adult, tags: [safe])),
          isTrue,
          reason: safe,
        );
      }
    });

    test('仅 NSFW 组绝不拦截全年龄内容，敏感与成人分级正常拦截', () {
      const allNsfw = ContentBlockPreferences(
        enabledGroups: {
          ContentBlockGroup.nsfwMale,
          ContentBlockGroup.nsfwFurry,
          ContentBlockGroup.nsfwFutanari,
          ContentBlockGroup.nsfwNtr,
          ContentBlockGroup.nsfwTentacle,
        },
      );
      final tags = ['yaoi', 'furry', 'futanari', 'ntr', 'tentacles'];
      expect(
        allNsfw.allows(_item(rating: ContentRating.general, tags: tags)),
        isTrue,
      );
      expect(
        allNsfw.allows(_item(rating: ContentRating.sensitive, tags: ['furry'])),
        isFalse,
      );
      expect(
        allNsfw.allows(_item(rating: ContentRating.adult, tags: ['ntr'])),
        isFalse,
      );
    });

    test('nsfwMale 直接拦截 BL/伪娘，纯男向仅在无女性标签时拦截以保护 BG', () {
      const prefs = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.nsfwMale},
      );
      // 明确 BL / 男同 / 伪娘直接拦截（即便带女性词）
      for (final tag in [
        'yaoi',
        'bara',
        'bl',
        'gay',
        'male_only',
        'male_focus',
        'solo_male',
        'otokonoko',
        'femboy',
        'trap',
        '腐向け',
        '男の娘',
        '耽美',
      ]) {
        expect(
          prefs
              .allows(_item(rating: ContentRating.adult, tags: [tag, '1girl'])),
          isFalse,
          reason: tag,
        );
      }
      // 非子串误伤
      expect(
        prefs.allows(_item(rating: ContentRating.adult, tags: ['trapdoor'])),
        isTrue,
      );

      // 条件男性标签：无女性标签时拦截
      for (final maleTag in [
        '1boy',
        'multiple_boys',
        'male',
        'boy',
        '男',
        '男性'
      ]) {
        expect(
          prefs.allows(_item(rating: ContentRating.sensitive, tags: [maleTag])),
          isFalse,
          reason: maleTag,
        );
      }

      // 含女性标签时保留正常男女向 BG
      for (final femaleTag in [
        '1girl',
        'multiple_girls',
        '2girls',
        'female',
        'girl',
        'girls',
        'woman',
        '女の子',
        '女性',
        '少女',
        '女',
        'yuri',
        '百合',
      ]) {
        expect(
          prefs.allows(
            _item(rating: ContentRating.adult, tags: ['1boy', femaleTag]),
          ),
          isTrue,
          reason: femaleTag,
        );
      }
    });

    test('nsfwFurry 拦截福瑞标签但保留兽耳娘', () {
      const prefs = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.nsfwFurry},
      );
      for (final furryTag in [
        'furry',
        'anthro',
        'kemono',
        'scalie',
        'feral',
        '獣人',
        'ケモノ',
        '兽人',
        '福瑞',
        'furry_male',
        'furry_female',
      ]) {
        expect(
          prefs.allows(_item(rating: ContentRating.adult, tags: [furryTag])),
          isFalse,
          reason: furryTag,
        );
      }
      for (final earTag in [
        'kemonomimi',
        'animal_ears',
        'cat_girl',
        'fox_girl',
        '猫耳',
        '狐耳',
        'ケモミミ',
      ]) {
        expect(
          prefs.allows(_item(rating: ContentRating.adult, tags: [earTag])),
          isTrue,
          reason: earTag,
        );
      }
    });

    test('nsfwFutanari / nsfwNtr / nsfwTentacle 精确拦截', () {
      const futanari = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.nsfwFutanari},
      );
      const ntr = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.nsfwNtr},
      );
      const tentacle = ContentBlockPreferences(
        enabledGroups: {ContentBlockGroup.nsfwTentacle},
      );
      expect(
        futanari.allows(_item(rating: ContentRating.adult, tags: ['ふたなり'])),
        isFalse,
      );
      expect(
        ntr.allows(_item(rating: ContentRating.sensitive, tags: ['寝取られ'])),
        isFalse,
      );
      expect(
        tentacle.allows(
          _item(rating: ContentRating.adult, tags: ['tentacle_sex']),
        ),
        isFalse,
      );
      expect(
        tentacle.allows(_item(rating: ContentRating.adult, tags: ['異種姦'])),
        isFalse,
      );
    });
  });

  test('SensitiveBlurStore 支持 8 组持久化、旧格式兼容、重置与备份只增不减', () async {
    final dir = await Directory.systemTemp.createTemp('content_groups_');
    addTearDown(() async {
      contentBlockPreferences.value = const ContentBlockPreferences();
      sensitiveBlurEnabled.value = true;
      await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/prefs.json');

    // 仅含旧版 blockHeavy/blockGuro 的文件兼容
    await file.writeAsString(
      '{"enabled":true,"blockHeavy":true,"blockGuro":false}',
    );
    final legacyStore = SensitiveBlurStore(resolveFile: () async => file);
    await legacyStore.load();
    expect(legacyStore.blockedGroups, {ContentBlockGroup.heavy});
    expect(legacyStore.blockHeavy, isTrue);
    expect(legacyStore.blockGuro, isFalse);

    await legacyStore.setGroupBlocked(ContentBlockGroup.aiGenerated, true);
    await legacyStore.setGroupBlocked(ContentBlockGroup.nsfwMale, true);
    expect(
      contentBlockPreferences.value.enabledGroups,
      {
        ContentBlockGroup.heavy,
        ContentBlockGroup.aiGenerated,
        ContentBlockGroup.nsfwMale,
      },
    );

    final reloaded = SensitiveBlurStore(resolveFile: () async => file);
    await reloaded.load();
    expect(
      reloaded.blockedGroups,
      {
        ContentBlockGroup.heavy,
        ContentBlockGroup.aiGenerated,
        ContentBlockGroup.nsfwMale,
      },
    );

    // 备份只增不减
    await reloaded.mergeBackupProtection(
      blur: false,
      heavy: false,
      guro: false,
      blockedGroups: const [ContentBlockGroup.nsfwFurry],
    );
    expect(
      reloaded.blockedGroups,
      {
        ContentBlockGroup.heavy,
        ContentBlockGroup.aiGenerated,
        ContentBlockGroup.nsfwMale,
        ContentBlockGroup.nsfwFurry,
      },
    );

    // 清空重置
    await reloaded.clearBlockedGroups();
    expect(reloaded.blockedGroups, isEmpty);
    final afterClear = SensitiveBlurStore(resolveFile: () async => file);
    await afterClear.load();
    expect(afterClear.blockedGroups, isEmpty);

    legacyStore.dispose();
    reloaded.dispose();
    afterClear.dispose();
  });

  test('兼容旧配置，快速切换后持久化最终状态', () async {
    final dir = await Directory.systemTemp.createTemp('content_prefs_');
    addTearDown(() async {
      contentBlockPreferences.value = const ContentBlockPreferences();
      sensitiveBlurEnabled.value = true;
      await dir.delete(recursive: true);
    });
    final file = File('${dir.path}/prefs.json');
    for (final old in ['false', '{"enabled":false}']) {
      await file.writeAsString(old);
      final store = SensitiveBlurStore(resolveFile: () async => file);
      await store.load();
      expect(store.enabled, isFalse);
      expect(store.blockHeavy, isFalse);
      expect(store.blockGuro, isFalse);
      await Future.wait([
        store.setBlockHeavy(true),
        store.setBlockGuro(true),
        store.setEnabled(true),
        store.setBlockHeavy(false),
      ]);
      final reloaded = SensitiveBlurStore(resolveFile: () async => file);
      await reloaded.load();
      expect(reloaded.enabled, isTrue);
      expect(reloaded.blockHeavy, isFalse);
      expect(reloaded.blockGuro, isTrue);
      store.dispose();
      reloaded.dispose();
    }
  });

  group('标签黑名单', () {
    test('大小写、首尾空白、前导 #、下划线和连续空白均等价匹配', () {
      expect(ContentRules.isBlockedTag('  Loli '), isTrue);
      expect(ContentRules.isBlockedTag('#Loli'), isTrue);
      expect(ContentRules.isBlockedTag('COSPLAY'), isTrue);
      expect(ContentRules.isBlockedTag('real_person'), isTrue);
      expect(ContentRules.isBlockedTag('  #REAL__PERSON  '), isTrue);
      expect(ContentRules.isBlockedTag('real   person'), isTrue);
      expect(ContentRules.isBlockedTag('###'), isFalse);
    });

    test('只做完整匹配，普通词不会被误伤', () {
      expect(ContentRules.isBlockedTag('childhood'), isFalse);
      expect(ContentRules.isBlockedTag('photoshop'), isFalse);
      expect(ContentRules.isBlockedTag('anime'), isFalse);
      expect(ContentRules.isBlockedTag('real_personality'), isFalse);
      expect(ContentRules.isBlockedTag('cosplayer'), isFalse);
    });

    test('个人屏蔽词在各入口统一规范化且不误伤子串', () async {
      const custom = ContentRules(customBlockedTags: {'blue_sky', 'my tag'});
      expect(custom.isBlockedByCustom('#BLUE   SKY'), isTrue);
      expect(custom.isBlockedByCustom('blue sky'), isTrue);
      expect(custom.isBlockedByCustom('#my__tag'), isTrue);
      expect(custom.isBlockedByCustom('blue_skyline'), isFalse);
      expect(custom.isBlockedByCustom('sky'), isFalse);
      expect(
        ContentRules.isBlockedByAny('#BLUE__SKY', const ['blue sky']),
        isTrue,
      );
      expect(
        ContentRules.isBlockedByAny('real_person', const []),
        isTrue,
      );
      expect(
        ContentRules.isBlockedByAny('blue_skyline', const ['blue sky']),
        isFalse,
      );

      final store = CustomBlockedTagsStore.memory(initial: ['blue sky']);
      addTearDown(store.dispose);
      expect(store.blocksTag('#BLUE__SKY'), isTrue);
      expect(store.blocksTag('#REAL_PERSON'), isTrue);
      expect(store.blocksTag('blue_skyline'), isFalse);
      expect(
        await store.add('#REAL_PERSON'),
        CustomTagAddResult.alreadyPermanent,
      );
    });

    test('命中黑名单的标签会让整条内容不可见', () {
      expect(rules.isVisible(_item(tags: ['anime', 'loli'])), isFalse);
      expect(rules.isVisible(_item(tags: ['anime', '写真'])), isFalse);
      expect(rules.isVisible(_item(tags: ['anime', '#real_person'])), isFalse);
      expect(rules.isVisible(_item(tags: ['anime', 'original'])), isTrue);
    });
  });

  group('分级', () {
    test('成人内容不进入发现页', () {
      expect(rules.isVisible(_item(rating: ContentRating.adult)), isFalse);
    });

    test('敏感内容可以显示，由界面负责模糊', () {
      expect(rules.isVisible(_item(rating: ContentRating.sensitive)), isTrue);
    });

    test('仅 NSFW 只显示成人内容，黑名单仍生效', () {
      expect(rules.isVisible(_item(), filter: NsfwFilter.nsfwOnly), isFalse);
      expect(
          rules.isVisible(_item(rating: ContentRating.sensitive),
              filter: NsfwFilter.nsfwOnly),
          isFalse);
      expect(
          rules.isVisible(_item(rating: ContentRating.adult),
              filter: NsfwFilter.nsfwOnly),
          isTrue);
      expect(
          rules.isVisible(_item(rating: ContentRating.adult, tags: ['loli']),
              filter: NsfwFilter.nsfwOnly),
          isFalse);
    });
  });

  group('正文里的 #标签', () {
    test('能取出中文、日文和英文标签', () {
      expect(
        ContentRules.hashtagsIn('新作 #原创 #illustration #絵描きさん 和 #fanart!'),
        ['原创', 'illustration', '絵描きさん', 'fanart'],
      );
    });

    test('没有标签时返回空列表', () {
      expect(ContentRules.hashtagsIn('没有标签的文字'), isEmpty);
    });
  });
}
