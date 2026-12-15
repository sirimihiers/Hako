import '../discover_tag_query.dart';

/// 远端在线检索源的目标标签语种。
enum TagSynonymTarget {
  /// Danbooru / Sakugabooru / 自定义 Booru（英文下划线单标签）。
  booruEn,

  /// Pixiv（日文主标签）。
  pixivJa,

  /// Hanime1（中文标签）。
  hanimeZh,
}

/// 单条概念变化记录。
typedef TagSynonymChange = ({String from, String to});

/// 跨语种改写结果，保留原始语法结构并列出实际发生变化的标签。
class RewriteTagQueryResult {
  const RewriteTagQueryResult({
    required this.query,
    required this.includeQuery,
    required this.parsed,
    required this.changes,
  });

  /// 完整改写后的查询串（含 `OR`、`-tag` 与元标签）。
  final String query;

  /// 仅含正向与 `OR` 条件的查询串（不含 `-tag` 排除项）。
  final String includeQuery;

  /// 结构化改写结果。
  final DiscoverTagQuery parsed;

  /// 实际发生映射替换的标签列表。
  final List<TagSynonymChange> changes;

  bool get hasChanges => changes.isNotEmpty;
}

/// 一组跨中/英/日三语的二次元概念同义词。
class TagSynonymConcept {
  const TagSynonymConcept({
    required this.en,
    this.enAliases = const [],
    required this.ja,
    this.jaAliases = const [],
    required this.zh,
    this.zhAliases = const [],
  });

  /// Booru 标准主英文标签（单个下划线标签，不含空格）。
  final String en;
  final List<String> enAliases;

  /// Pixiv 标准日文主标签。
  final String ja;
  final List<String> jaAliases;

  /// 中文/Hanime1 主标签。
  final String zh;
  final List<String> zhAliases;
}

/// 与 [DiscoverTagQuery] 一致的标签规范化：去除前导 `#`、下划线转空格、合并空白并转小写。
String normalizeTagSynonymToken(String raw) => raw
    .trim()
    .replaceFirst(RegExp(r'^#+'), '')
    .replaceAll('_', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .toLowerCase();

/// 仅用于测试与校验的只读概念词表。
const List<TagSynonymConcept> tagSynonymConcepts = _concepts;

/// 输入任意语种标签（忽略 `#`、`_`/空格、大小写），返回该概念组的全部规范化等价词集合（含自身）；
/// 未命中词库时返回仅含规范化自身的单元素集合。
Set<String> expandLocalEquivalents(String token) {
  final normalized = normalizeTagSynonymToken(token);
  if (normalized.isEmpty) return const <String>{};
  return _index.equivalentsFor(normalized) ?? <String>{normalized};
}

/// 将单个标签映射为目标源站的最佳主标签；
/// 若原本已属于目标语种、为元标签或不在词库中，则原样保留。
String translateForTarget(String token, TagSynonymTarget target) {
  final trimmed = token.trim();
  if (trimmed.isEmpty || _isMetatagToken(trimmed)) return token;
  final normalized = normalizeTagSynonymToken(trimmed);
  if (normalized.isEmpty) return token;
  final entry = _index.conceptFor(normalized);
  if (entry == null) return token;
  return switch (target) {
    TagSynonymTarget.booruEn =>
      entry.enTerms.contains(normalized) ? token : entry.concept.en,
    TagSynonymTarget.pixivJa =>
      entry.jaTerms.contains(normalized) ? token : entry.concept.ja,
    TagSynonymTarget.hanimeZh =>
      entry.zhTerms.contains(normalized) ? token : entry.concept.zh,
  };
}

/// 改写 [DiscoverTagQuery] 中的普通标签为目标源站语种，完整保留 `OR`、`-tag` 排除与元标签。
RewriteTagQueryResult rewriteQuery(
  DiscoverTagQuery query,
  TagSynonymTarget target,
) {
  if (query.isEmpty) {
    return RewriteTagQueryResult(
      query: '',
      includeQuery: '',
      parsed: query,
      changes: const [],
    );
  }

  final changes = <TagSynonymChange>[];
  final seenChanges = <String>{};

  String mapToken(String token, {bool excluded = false}) {
    if (_isMetatagToken(token)) return token;
    final mapped = translateForTarget(token, target);
    if (mapped != token) {
      final from = excluded ? '-$token' : token;
      final to = excluded ? '-$mapped' : mapped;
      if (seenChanges.add('$from\u0000$to')) {
        changes.add((from: from, to: to));
      }
    }
    return mapped;
  }

  final includes = <String>[];
  final seenIncludes = <String>{};
  for (final token in query.includeTags) {
    final mapped = mapToken(token);
    if (mapped.isNotEmpty && seenIncludes.add(mapped.toLowerCase())) {
      includes.add(mapped);
    }
  }

  final orGroups = <List<String>>[];
  for (final group in query.orGroups) {
    final mappedGroup = <String>[];
    final seenGroup = <String>{};
    for (final token in group) {
      final mapped = mapToken(token);
      if (mapped.isNotEmpty && seenGroup.add(mapped.toLowerCase())) {
        mappedGroup.add(mapped);
      }
    }
    if (mappedGroup.length >= 2) {
      orGroups.add(List.unmodifiable(mappedGroup));
    } else if (mappedGroup.length == 1 &&
        seenIncludes.add(mappedGroup.first.toLowerCase())) {
      includes.add(mappedGroup.first);
    }
  }

  final excludes = <String>[];
  final seenExcludes = <String>{};
  for (final token in query.excludeTags) {
    final mapped = mapToken(token, excluded: true);
    if (mapped.isNotEmpty && seenExcludes.add(mapped.toLowerCase())) {
      excludes.add(mapped);
    }
  }

  final parsed = DiscoverTagQuery(
    includeTags: List.unmodifiable(includes),
    excludeTags: List.unmodifiable(excludes),
    orGroups: List.unmodifiable(orGroups),
  );
  return RewriteTagQueryResult(
    query: parsed.normalized,
    includeQuery: parsed.includeQuery,
    parsed: parsed,
    changes: List.unmodifiable(changes),
  );
}

bool _isMetatagToken(String token) {
  final colon = token.indexOf(':');
  return colon > 0 && colon < token.length - 1;
}

class _IndexedConcept {
  const _IndexedConcept({
    required this.concept,
    required this.enTerms,
    required this.jaTerms,
    required this.zhTerms,
    required this.allTerms,
  });

  final TagSynonymConcept concept;
  final Set<String> enTerms;
  final Set<String> jaTerms;
  final Set<String> zhTerms;
  final Set<String> allTerms;
}

class _TagSynonymIndex {
  _TagSynonymIndex._(this._byTerm);

  factory _TagSynonymIndex.build(List<TagSynonymConcept> concepts) {
    final byTerm = <String, _IndexedConcept>{};
    for (final concept in concepts) {
      final enTerms = <String>{
        normalizeTagSynonymToken(concept.en),
        for (final alias in concept.enAliases) normalizeTagSynonymToken(alias),
      }..remove('');
      final jaTerms = <String>{
        normalizeTagSynonymToken(concept.ja),
        for (final alias in concept.jaAliases) normalizeTagSynonymToken(alias),
      }..remove('');
      final zhTerms = <String>{
        normalizeTagSynonymToken(concept.zh),
        for (final alias in concept.zhAliases) normalizeTagSynonymToken(alias),
      }..remove('');
      final allTerms = Set<String>.unmodifiable(<String>{
        ...enTerms,
        ...jaTerms,
        ...zhTerms,
      });
      final entry = _IndexedConcept(
        concept: concept,
        enTerms: Set.unmodifiable(enTerms),
        jaTerms: Set.unmodifiable(jaTerms),
        zhTerms: Set.unmodifiable(zhTerms),
        allTerms: allTerms,
      );
      for (final term in allTerms) {
        byTerm.putIfAbsent(term, () => entry);
      }
    }
    return _TagSynonymIndex._(byTerm);
  }

  final Map<String, _IndexedConcept> _byTerm;

  _IndexedConcept? conceptFor(String normalized) => _byTerm[normalized];

  Set<String>? equivalentsFor(String normalized) => _byTerm[normalized]?.allTerms;
}

final _TagSynonymIndex _index = _TagSynonymIndex.build(_concepts);

const List<TagSynonymConcept> _concepts = [
  // ===========================================================================
  // 1. 发色与发型
  // ===========================================================================
  TagSynonymConcept(
    en: 'white_hair',
    enAliases: ['albino_hair'],
    ja: '白髪',
    jaAliases: ['しろがみ', 'ホワイトヘア'],
    zh: '白毛',
    zhAliases: ['白发', '白髮'],
  ),
  TagSynonymConcept(
    en: 'silver_hair',
    enAliases: ['grey_hair', 'gray_hair'],
    ja: '銀髪',
    jaAliases: ['灰髪', 'ぎんぱつ'],
    zh: '银发',
    zhAliases: ['銀髮', '银毛', '銀毛', '灰发', '灰髮'],
  ),
  TagSynonymConcept(
    en: 'black_hair',
    ja: '黒髪',
    jaAliases: ['くろかみ'],
    zh: '黑发',
    zhAliases: ['黑髮', '黑毛'],
  ),
  TagSynonymConcept(
    en: 'straight_hair',
    ja: '黒髪ロング',
    jaAliases: ['ストレートヘア'],
    zh: '黑长直',
    zhAliases: ['黑長直', '直发', '直髮'],
  ),
  TagSynonymConcept(
    en: 'blonde_hair',
    enAliases: ['blond_hair'],
    ja: '金髪',
    jaAliases: ['ブロンド', 'きんぱつ'],
    zh: '金发',
    zhAliases: ['金髮', '金毛', '黄毛', '黃毛'],
  ),
  TagSynonymConcept(
    en: 'brown_hair',
    enAliases: ['brunette'],
    ja: '茶髪',
    jaAliases: ['栗色'],
    zh: '棕发',
    zhAliases: ['棕髮', '茶发', '茶髮', '褐发', '褐髮'],
  ),
  TagSynonymConcept(
    en: 'red_hair',
    enAliases: ['crimson_hair'],
    ja: '赤髪',
    jaAliases: ['あかがみ', '紅髪'],
    zh: '红发',
    zhAliases: ['紅髮', '红毛', '紅毛'],
  ),
  TagSynonymConcept(
    en: 'pink_hair',
    ja: 'ピンク髪',
    jaAliases: ['桃髪', '桜髪'],
    zh: '粉毛',
    zhAliases: ['粉发', '粉髮'],
  ),
  TagSynonymConcept(
    en: 'blue_hair',
    ja: '青髪',
    jaAliases: ['蒼髪'],
    zh: '蓝发',
    zhAliases: ['藍髮', '蓝毛', '藍毛'],
  ),
  TagSynonymConcept(
    en: 'aqua_hair',
    enAliases: ['light_blue_hair'],
    ja: '水色髪',
    zh: '水蓝发',
    zhAliases: ['水藍髮', '浅蓝发', '淺藍髮', '冰蓝发'],
  ),
  TagSynonymConcept(
    en: 'purple_hair',
    enAliases: ['violet_hair'],
    ja: '紫髪',
    zh: '紫发',
    zhAliases: ['紫髮', '紫毛'],
  ),
  TagSynonymConcept(
    en: 'green_hair',
    ja: '緑髪',
    zh: '绿发',
    zhAliases: ['綠髮', '绿毛', '綠毛'],
  ),
  TagSynonymConcept(
    en: 'orange_hair',
    ja: 'オレンジ髪',
    zh: '橙发',
    zhAliases: ['橙髮', '橘发', '橘髮', '橙毛'],
  ),
  TagSynonymConcept(
    en: 'multicolored_hair',
    enAliases: ['gradient_hair', 'two-tone_hair'],
    ja: 'メッシュ',
    jaAliases: ['グラデーションヘアー', 'インナーカラー'],
    zh: '挑染',
    zhAliases: ['渐变发', '漸變髮', '双色发', '雙色髮'],
  ),
  TagSynonymConcept(
    en: 'short_hair',
    ja: 'ショートヘア',
    jaAliases: ['ショートカット', '短髪'],
    zh: '短发',
    zhAliases: ['短髮'],
  ),
  TagSynonymConcept(
    en: 'medium_hair',
    ja: 'ミディアムヘア',
    jaAliases: ['セミロング'],
    zh: '中长发',
    zhAliases: ['中長髮', '及肩发', '及肩髮'],
  ),
  TagSynonymConcept(
    en: 'long_hair',
    ja: 'ロングヘア',
    jaAliases: ['長髪'],
    zh: '长发',
    zhAliases: ['長髮'],
  ),
  TagSynonymConcept(
    en: 'very_long_hair',
    enAliases: ['absurdly_long_hair'],
    ja: '超ロングヘア',
    zh: '超长发',
    zhAliases: ['超長髮', '及地长发'],
  ),
  TagSynonymConcept(
    en: 'twintails',
    enAliases: ['twin_tails'],
    ja: 'ツインテール',
    jaAliases: ['ツインテ'],
    zh: '雙馬尾',
    zhAliases: ['双马尾'],
  ),
  TagSynonymConcept(
    en: 'ponytail',
    ja: 'ポニーテール',
    jaAliases: ['ポニテ'],
    zh: '马尾',
    zhAliases: ['馬尾', '单马尾', '單馬尾'],
  ),
  TagSynonymConcept(
    en: 'side_ponytail',
    ja: 'サイドテール',
    zh: '侧马尾',
    zhAliases: ['側馬尾'],
  ),
  TagSynonymConcept(
    en: 'high_ponytail',
    ja: 'ハイポニーテール',
    zh: '高马尾',
    zhAliases: ['高馬尾'],
  ),
  TagSynonymConcept(
    en: 'low_twintails',
    ja: '二つ結び',
    jaAliases: ['おさげ'],
    zh: '低双马尾',
    zhAliases: ['低雙馬尾', '双麻花'],
  ),
  TagSynonymConcept(
    en: 'braid',
    enAliases: ['twin_braids', 'french_braid'],
    ja: '三つ編み',
    jaAliases: ['編み込み'],
    zh: '麻花辫',
    zhAliases: ['麻花辮', '编发', '編髮', '辫子', '辮子'],
  ),
  TagSynonymConcept(
    en: 'curly_hair',
    enAliases: ['wavy_hair', 'ringlets'],
    ja: '巻き髪',
    jaAliases: ['ウェーブヘア', '縦ロール'],
    zh: '卷发',
    zhAliases: ['捲髮', '波浪卷', '波浪捲', '螺旋卷'],
  ),
  TagSynonymConcept(
    en: 'hair_bun',
    enAliases: ['double_bun'],
    ja: 'お団子ヘア',
    jaAliases: ['お団子頭'],
    zh: '丸子头',
    zhAliases: ['丸子頭', '包子头', '包子頭', '团子头', '團子頭'],
  ),
  TagSynonymConcept(
    en: 'bob_cut',
    ja: 'ボブカット',
    jaAliases: ['ボブヘア'],
    zh: '波波头',
    zhAliases: ['波波頭', '妹妹头', '妹妹頭'],
  ),
  TagSynonymConcept(
    en: 'hime_cut',
    ja: '姫カット',
    zh: '姬发式',
    zhAliases: ['姬髮式', '公主切'],
  ),
  TagSynonymConcept(
    en: 'ahoge',
    ja: 'アホ毛',
    zh: '呆毛',
  ),
  TagSynonymConcept(
    en: 'drill_hair',
    ja: 'ドリルヘアー',
    zh: '双钻头',
    zhAliases: ['雙鑽頭', '钻头卷', '鑽頭捲'],
  ),
  TagSynonymConcept(
    en: 'hair_over_one_eye',
    ja: 'メカクレ',
    jaAliases: ['片目隠れ'],
    zh: '遮单眼',
    zhAliases: ['遮單眼', '半遮眼'],
  ),
  TagSynonymConcept(
    en: 'blunt_bangs',
    enAliases: ['hime_bangs'],
    ja: 'ぱっつん',
    zh: '齐刘海',
    zhAliases: ['齊劉海', '齐浏海'],
  ),
  TagSynonymConcept(
    en: 'messy_hair',
    ja: 'ボサボサ髪',
    jaAliases: ['寝癖'],
    zh: '乱发',
    zhAliases: ['亂髮', '睡醒乱发'],
  ),
  TagSynonymConcept(
    en: 'floating_hair',
    ja: 'なびく髪',
    zh: '飘逸长发',
    zhAliases: ['飄逸長髮', '飘发', '飄髮'],
  ),
  TagSynonymConcept(
    en: 'wet_hair',
    ja: '濡れ髪',
    zh: '湿发',
    zhAliases: ['濕髮'],
  ),

  // ===========================================================================
  // 2. 瞳色与外貌特征
  // ===========================================================================
  TagSynonymConcept(
    en: 'heterochromia',
    enAliases: ['odd_eyes'],
    ja: 'オッドアイ',
    jaAliases: ['ヘテロクロミア', '左右瞳色違い'],
    zh: '异色瞳',
    zhAliases: ['異色瞳', '异瞳', '異瞳', '阴阳眼', '陰陽眼'],
  ),
  TagSynonymConcept(
    en: 'red_eyes',
    ja: '赤目',
    jaAliases: ['赤瞳'],
    zh: '红瞳',
    zhAliases: ['紅瞳', '红眼', '紅眼'],
  ),
  TagSynonymConcept(
    en: 'blue_eyes',
    ja: '青目',
    jaAliases: ['碧眼', '蒼瞳'],
    zh: '蓝瞳',
    zhAliases: ['藍瞳', '蓝眼', '藍眼'],
  ),
  TagSynonymConcept(
    en: 'golden_eyes',
    enAliases: ['yellow_eyes'],
    ja: '金目',
    jaAliases: ['黄金の瞳', '黄目'],
    zh: '金瞳',
    zhAliases: ['金眼', '黄瞳', '黃瞳'],
  ),
  TagSynonymConcept(
    en: 'green_eyes',
    ja: '緑目',
    jaAliases: ['翠瞳'],
    zh: '绿瞳',
    zhAliases: ['綠瞳', '绿眼', '綠眼', '翠瞳'],
  ),
  TagSynonymConcept(
    en: 'purple_eyes',
    enAliases: ['violet_eyes'],
    ja: '紫目',
    jaAliases: ['紫瞳'],
    zh: '紫瞳',
    zhAliases: ['紫眼'],
  ),
  TagSynonymConcept(
    en: 'pink_eyes',
    ja: 'ピンク目',
    zh: '粉瞳',
    zhAliases: ['粉眼'],
  ),
  TagSynonymConcept(
    en: 'glowing_eyes',
    ja: '光る目',
    zh: '发光瞳',
    zhAliases: ['發光瞳', '亮眼'],
  ),
  TagSynonymConcept(
    en: 'tareme',
    ja: 'タレ目',
    jaAliases: ['垂れ目'],
    zh: '下垂眼',
    zhAliases: ['垂眼'],
  ),
  TagSynonymConcept(
    en: 'tsurime',
    ja: 'ツリ目',
    jaAliases: ['釣り目'],
    zh: '上挑眼',
    zhAliases: ['吊眼', '猫眼'],
  ),
  TagSynonymConcept(
    en: 'cat_ears',
    enAliases: ['nekomimi'],
    ja: '猫耳',
    jaAliases: ['ネコミミ', 'ねこみみ'],
    zh: '猫耳',
    zhAliases: ['貓耳'],
  ),
  TagSynonymConcept(
    en: 'fox_ears',
    ja: '狐耳',
    jaAliases: ['きつねみみ'],
    zh: '狐耳',
    zhAliases: ['狐狸耳'],
  ),
  TagSynonymConcept(
    en: 'rabbit_ears',
    enAliases: ['bunny_ears'],
    ja: 'うさみみ',
    jaAliases: ['ウサ耳', '兎耳'],
    zh: '兔耳',
    zhAliases: ['兔耳朵'],
  ),
  TagSynonymConcept(
    en: 'wolf_ears',
    ja: '狼耳',
    zh: '狼耳',
  ),
  TagSynonymConcept(
    en: 'dog_ears',
    ja: '犬耳',
    jaAliases: ['いぬみみ'],
    zh: '犬耳',
    zhAliases: ['狗耳'],
  ),
  TagSynonymConcept(
    en: 'pointy_ears',
    enAliases: ['elf_ears'],
    ja: 'エルフ耳',
    jaAliases: ['尖り耳'],
    zh: '精灵耳',
    zhAliases: ['精靈耳', '尖耳'],
  ),
  TagSynonymConcept(
    en: 'horns',
    enAliases: ['demon_horns', 'dragon_horns'],
    ja: '角',
    jaAliases: ['悪魔の角', '龍の角'],
    zh: '恶魔角',
    zhAliases: ['惡魔角', '兽角', '獸角', '龙角', '龍角'],
  ),
  TagSynonymConcept(
    en: 'wings',
    ja: '翼',
    jaAliases: ['羽'],
    zh: '翅膀',
    zhAliases: ['羽翼'],
  ),
  TagSynonymConcept(
    en: 'angel_wings',
    enAliases: ['feathered_wings'],
    ja: '天使の羽',
    zh: '天使羽翼',
    zhAliases: ['天使翅膀', '白翼'],
  ),
  TagSynonymConcept(
    en: 'demon_wings',
    enAliases: ['bat_wings'],
    ja: '悪魔の羽',
    zh: '恶魔翅膀',
    zhAliases: ['惡魔翅膀', '蝙蝠翼'],
  ),
  TagSynonymConcept(
    en: 'tail',
    ja: '尻尾',
    jaAliases: ['しっぽ'],
    zh: '尾巴',
  ),
  TagSynonymConcept(
    en: 'cat_tail',
    ja: '猫尻尾',
    zh: '猫尾',
    zhAliases: ['貓尾', '猫尾巴'],
  ),
  TagSynonymConcept(
    en: 'fox_tail',
    ja: '狐尻尾',
    jaAliases: ['九尾'],
    zh: '狐尾',
    zhAliases: ['狐狸尾巴', '九尾'],
  ),
  TagSynonymConcept(
    en: 'halo',
    ja: 'ヘイロー',
    jaAliases: ['天使の輪', '光輪'],
    zh: '光环',
    zhAliases: ['光環', '天使光环', '頭頂光環'],
  ),
  TagSynonymConcept(
    en: 'glasses',
    enAliases: ['eyewear', 'megane'],
    ja: '眼鏡',
    jaAliases: ['メガネ', 'めがね'],
    zh: '眼镜',
    zhAliases: ['眼鏡'],
  ),
  TagSynonymConcept(
    en: 'sunglasses',
    ja: 'サングラス',
    zh: '墨镜',
    zhAliases: ['墨鏡', '太阳镜', '太陽鏡'],
  ),
  TagSynonymConcept(
    en: 'eyepatch',
    ja: '眼帯',
    zh: '眼罩',
  ),
  TagSynonymConcept(
    en: 'mole_under_eye',
    ja: '泣きぼくろ',
    zh: '泪痣',
    zhAliases: ['淚痣'],
  ),
  TagSynonymConcept(
    en: 'fang',
    enAliases: ['fangs', 'skin_fang'],
    ja: '八重歯',
    jaAliases: ['牙', 'ギザ歯'],
    zh: '虎牙',
    zhAliases: ['小虎牙', '尖牙'],
  ),
  TagSynonymConcept(
    en: 'blush',
    ja: '赤面',
    jaAliases: ['照れ'],
    zh: '脸红',
    zhAliases: ['臉紅', '害羞脸红'],
  ),
  TagSynonymConcept(
    en: 'tears',
    enAliases: ['crying'],
    ja: '涙',
    jaAliases: ['泣き顔'],
    zh: '眼泪',
    zhAliases: ['眼淚', '流泪', '流淚', '哭泣'],
  ),
  TagSynonymConcept(
    en: 'smile',
    ja: '笑顔',
    jaAliases: ['スマイル'],
    zh: '微笑',
    zhAliases: ['笑颜', '笑顏', '笑容'],
  ),
  TagSynonymConcept(
    en: 'expressionless',
    enAliases: ['kuudere'],
    ja: '無表情',
    jaAliases: ['クーデレ'],
    zh: '无表情',
    zhAliases: ['無表情', '三无', '三無', '面瘫', '面癱'],
  ),
  TagSynonymConcept(
    en: 'dark_skin',
    enAliases: ['tan'],
    ja: '褐色肌',
    jaAliases: ['日焼け'],
    zh: '小麦色肌肤',
    zhAliases: ['小麥色肌膚', '黑皮', '褐色皮肤', '褐色皮膚'],
  ),
  TagSynonymConcept(
    en: 'large_breasts',
    ja: '巨乳',
    jaAliases: ['ダイナマイトボディ'],
    zh: '巨乳',
    zhAliases: ['大胸', '丰满', '豐滿'],
  ),
  TagSynonymConcept(
    en: 'flat_chest',
    enAliases: ['small_breasts'],
    ja: '貧乳',
    jaAliases: ['微乳'],
    zh: '贫乳',
    zhAliases: ['貧乳', '平胸', '微乳'],
  ),
  TagSynonymConcept(
    en: 'tattoo',
    ja: 'タトゥー',
    jaAliases: ['刺青'],
    zh: '纹身',
    zhAliases: ['紋身', '刺青'],
  ),

  // ===========================================================================
  // 3. 角色与属性
  // ===========================================================================
  TagSynonymConcept(
    en: '1girl',
    ja: '女の子',
    zh: '少女',
    zhAliases: ['女孩', '美少女'],
  ),
  TagSynonymConcept(
    en: 'solo',
    ja: 'ソロ',
    zh: '单人',
    zhAliases: ['單人'],
  ),
  TagSynonymConcept(
    en: '1boy',
    ja: '男の子',
    zh: '少年',
    zhAliases: ['男孩', '美少年'],
  ),
  TagSynonymConcept(
    en: 'mature_female',
    ja: 'お姉さん',
    jaAliases: ['お姉様'],
    zh: '御姐',
    zhAliases: ['大姐姐', '熟女'],
  ),
  TagSynonymConcept(
    en: 'maid',
    enAliases: ['maid_outfit'],
    ja: 'メイド',
    jaAliases: ['メイド服'],
    zh: '女僕',
    zhAliases: ['女仆', '女仆装', '女僕裝'],
  ),
  TagSynonymConcept(
    en: 'miko',
    enAliases: ['shrine_maiden'],
    ja: '巫女',
    zh: '巫女',
  ),
  TagSynonymConcept(
    en: 'nun',
    ja: 'シスター',
    jaAliases: ['修道女'],
    zh: '修女',
  ),
  TagSynonymConcept(
    en: 'nurse',
    ja: 'ナース',
    jaAliases: ['看護師'],
    zh: '护士',
    zhAliases: ['護士'],
  ),
  TagSynonymConcept(
    en: 'witch',
    ja: '魔女',
    zh: '魔女',
    zhAliases: ['女巫'],
  ),
  TagSynonymConcept(
    en: 'magical_girl',
    ja: '魔法少女',
    zh: '魔法少女',
  ),
  TagSynonymConcept(
    en: 'vampire',
    ja: '吸血鬼',
    jaAliases: ['ヴァンパイア'],
    zh: '吸血鬼',
  ),
  TagSynonymConcept(
    en: 'angel',
    ja: '天使',
    zh: '天使',
  ),
  TagSynonymConcept(
    en: 'demon',
    enAliases: ['devil', 'demon_girl'],
    ja: '悪魔',
    zh: '恶魔',
    zhAliases: ['惡魔'],
  ),
  TagSynonymConcept(
    en: 'succubus',
    ja: 'サキュバス',
    jaAliases: ['淫魔'],
    zh: '魅魔',
  ),
  TagSynonymConcept(
    en: 'elf',
    ja: 'エルフ',
    zh: '精灵',
    zhAliases: ['精靈'],
  ),
  TagSynonymConcept(
    en: 'kemonomimi',
    enAliases: ['animal_ears', 'animal_ear_girl'],
    ja: 'ケモミミ',
    jaAliases: ['獣耳', 'けもみみ'],
    zh: '兽耳娘',
    zhAliases: ['獸耳娘', '兽耳', '獸耳'],
  ),
  TagSynonymConcept(
    en: 'cat_girl',
    enAliases: ['nekomusume'],
    ja: '猫娘',
    jaAliases: ['ねこむすめ'],
    zh: '猫娘',
    zhAliases: ['貓娘'],
  ),
  TagSynonymConcept(
    en: 'kitsune',
    enAliases: ['fox_girl'],
    ja: '狐娘',
    jaAliases: ['きつねむすめ'],
    zh: '狐娘',
    zhAliases: ['狐狸娘'],
  ),
  TagSynonymConcept(
    en: 'dragon_girl',
    ja: '竜娘',
    jaAliases: ['ドラゴン娘'],
    zh: '龙娘',
    zhAliases: ['龍娘'],
  ),
  TagSynonymConcept(
    en: 'mermaid',
    ja: '人魚',
    jaAliases: ['マーメイド'],
    zh: '人鱼',
    zhAliases: ['人魚', '美人鱼', '美人魚'],
  ),
  TagSynonymConcept(
    en: 'mecha_musume',
    enAliases: ['android', 'cyborg', 'robot_girl'],
    ja: 'メカ娘',
    jaAliases: ['アンドロイド', 'ロボット娘'],
    zh: '机娘',
    zhAliases: ['機娘', '机械娘', '機械娘', '仿生人'],
  ),
  TagSynonymConcept(
    en: 'monster_girl',
    ja: '人外',
    jaAliases: ['亜人', 'モンスター娘'],
    zh: '人外',
    zhAliases: ['魔物娘', '亚人', '亞人'],
  ),
  TagSynonymConcept(
    en: 'idol',
    ja: 'アイドル',
    zh: '偶像',
  ),
  TagSynonymConcept(
    en: 'princess',
    ja: 'お姫様',
    jaAliases: ['姫', 'プリンセス'],
    zh: '公主',
  ),
  TagSynonymConcept(
    en: 'knight',
    ja: '騎士',
    jaAliases: ['女騎士'],
    zh: '骑士',
    zhAliases: ['騎士', '女骑士', '女騎士'],
  ),
  TagSynonymConcept(
    en: 'samurai',
    ja: '侍',
    jaAliases: ['武士'],
    zh: '武士',
    zhAliases: ['剑士', '劍士'],
  ),
  TagSynonymConcept(
    en: 'ninja',
    enAliases: ['kunoichi'],
    ja: '忍者',
    jaAliases: ['くノ一'],
    zh: '忍者',
    zhAliases: ['女忍者'],
  ),
  TagSynonymConcept(
    en: 'ghost',
    ja: '幽霊',
    jaAliases: ['ゴースト'],
    zh: '幽灵',
    zhAliases: ['幽靈'],
  ),
  TagSynonymConcept(
    en: 'yandere',
    ja: 'ヤンデレ',
    zh: '病娇',
    zhAliases: ['病嬌'],
  ),
  TagSynonymConcept(
    en: 'tsundere',
    ja: 'ツンデレ',
    zh: '傲娇',
    zhAliases: ['傲嬌'],
  ),
  TagSynonymConcept(
    en: 'gyaru',
    ja: 'ギャル',
    zh: '辣妹',
  ),
  TagSynonymConcept(
    en: 'teacher',
    ja: '先生',
    jaAliases: ['女教師'],
    zh: '老师',
    zhAliases: ['老師', '女教师', '女教師'],
  ),
  TagSynonymConcept(
    en: 'office_lady',
    ja: 'OL',
    zh: '职场女性',
    zhAliases: ['職場女性', 'OL', '白领', '白領'],
  ),
  TagSynonymConcept(
    en: 'housewife',
    ja: '人妻',
    zh: '人妻',
  ),
  TagSynonymConcept(
    en: 'twin_sisters',
    enAliases: ['twins'],
    ja: '双子',
    zh: '双胞胎',
    zhAliases: ['雙胞胎', '双子', '雙子'],
  ),
  TagSynonymConcept(
    en: 'vtuber',
    enAliases: ['virtual_youtuber'],
    ja: 'VTuber',
    jaAliases: ['バーチャルYouTuber'],
    zh: '虚拟主播',
    zhAliases: ['虛擬主播', 'VTB'],
  ),

  // ===========================================================================
  // 4. 服饰与配饰
  // ===========================================================================
  TagSynonymConcept(
    en: 'swimsuit',
    enAliases: ['swimwear', 'bathing_suit'],
    ja: '水着',
    zh: '泳裝',
    zhAliases: ['泳装', '泳衣'],
  ),
  TagSynonymConcept(
    en: 'bikini',
    ja: 'ビキニ',
    zh: '比基尼',
  ),
  TagSynonymConcept(
    en: 'school_swimsuit',
    ja: 'スク水',
    jaAliases: ['スクール水着'],
    zh: '死庫水',
    zhAliases: ['死库水', '校园泳衣', '校園泳衣'],
  ),
  TagSynonymConcept(
    en: 'one-piece_swimsuit',
    ja: 'ワンピース水着',
    zh: '连体泳衣',
    zhAliases: ['連體泳衣', '连身泳衣'],
  ),
  TagSynonymConcept(
    en: 'black_pantyhose',
    enAliases: ['black_tights', 'black_stockings'],
    ja: '黒タイツ',
    jaAliases: ['黒スト', '黒ストッキング'],
    zh: '黑絲',
    zhAliases: ['黑丝', '黑色丝袜', '黑色絲襪'],
  ),
  TagSynonymConcept(
    en: 'white_pantyhose',
    enAliases: ['white_tights', 'white_stockings'],
    ja: '白タイツ',
    jaAliases: ['白スト', '白ニーソ'],
    zh: '白絲',
    zhAliases: ['白丝', '白色丝袜', '白色絲襪'],
  ),
  TagSynonymConcept(
    en: 'pantyhose',
    enAliases: ['tights', 'stockings'],
    ja: 'タイツ',
    jaAliases: ['ストッキング'],
    zh: '丝袜',
    zhAliases: ['絲襪', '连裤袜', '連褲襪'],
  ),
  TagSynonymConcept(
    en: 'thighhighs',
    enAliases: ['thigh_highs', 'overknees', 'knee_highs'],
    ja: 'ニーソックス',
    jaAliases: ['ニーソ', '絶対領域'],
    zh: '過膝襪',
    zhAliases: ['过膝袜', '绝对领域', '絕對領域', '长筒袜', '長筒襪'],
  ),
  TagSynonymConcept(
    en: 'fishnets',
    enAliases: ['fishnet_stockings'],
    ja: '網タイツ',
    zh: '渔网袜',
    zhAliases: ['漁網襪', '网袜', '網襪'],
  ),
  TagSynonymConcept(
    en: 'bare_legs',
    ja: '生足',
    zh: '光腿',
    zhAliases: ['裸足美腿', '白腿'],
  ),
  TagSynonymConcept(
    en: 'barefoot',
    ja: '裸足',
    jaAliases: ['素足'],
    zh: '赤脚',
    zhAliases: ['赤腳', '光脚', '光腳', '裸足'],
  ),
  TagSynonymConcept(
    en: 'serafuku',
    enAliases: ['sailor_uniform'],
    ja: 'セーラー服',
    zh: '水手服',
  ),
  TagSynonymConcept(
    en: 'school_uniform',
    ja: '制服',
    jaAliases: ['女子高生', 'JK'],
    zh: '校服',
    zhAliases: ['JK', 'jk制服', 'JK制服', '学生制服', '學生制服'],
  ),
  TagSynonymConcept(
    en: 'blazer',
    ja: 'ブレザー',
    zh: '西式校服',
    zhAliases: ['西装校服', '西裝校服'],
  ),
  TagSynonymConcept(
    en: 'kimono',
    ja: '着物',
    zh: '和服',
  ),
  TagSynonymConcept(
    en: 'yukata',
    ja: '浴衣',
    zh: '浴衣',
  ),
  TagSynonymConcept(
    en: 'china_dress',
    enAliases: ['cheongsam', 'qipao'],
    ja: 'チャイナドレス',
    jaAliases: ['チャイナ服'],
    zh: '旗袍',
  ),
  TagSynonymConcept(
    en: 'hanfu',
    ja: '漢服',
    zh: '汉服',
    zhAliases: ['漢服', '古装', '古裝'],
  ),
  TagSynonymConcept(
    en: 'wedding_dress',
    enAliases: ['bride'],
    ja: 'ウェディングドレス',
    jaAliases: ['花嫁'],
    zh: '婚紗',
    zhAliases: ['婚纱', '新娘'],
  ),
  TagSynonymConcept(
    en: 'dress',
    enAliases: ['evening_gown', 'evening_dress'],
    ja: 'ドレス',
    jaAliases: ['ワンピース'],
    zh: '礼服',
    zhAliases: ['禮服', '连衣裙', '連衣裙', '洋装', '洋裝'],
  ),
  TagSynonymConcept(
    en: 'gothic_lolita',
    ja: 'ゴスロリ',
    jaAliases: ['ゴシックロリータ'],
    zh: '哥特萝莉',
    zhAliases: ['哥特蘿莉', '哥德蘿莉', '哥特风', '哥特風'],
  ),
  TagSynonymConcept(
    en: 'playboy_bunny',
    enAliases: ['bunny_girl'],
    ja: 'バニーガール',
    jaAliases: ['バニー'],
    zh: '兔女郎',
  ),
  TagSynonymConcept(
    en: 'lingerie',
    enAliases: ['underwear', 'bra'],
    ja: '下着',
    jaAliases: ['ランジェリー'],
    zh: '內衣',
    zhAliases: ['内衣', '情趣内衣', '情趣內衣'],
  ),
  TagSynonymConcept(
    en: 'panties',
    ja: 'パンツ',
    jaAliases: ['ぱんつ'],
    zh: '内裤',
    zhAliases: ['內褲', '胖次'],
  ),
  TagSynonymConcept(
    en: 'bloomers',
    enAliases: ['buruma'],
    ja: 'ブルマ',
    zh: '体操服',
    zhAliases: ['體操服', '灯笼裤', '燈籠褲'],
  ),
  TagSynonymConcept(
    en: 'leotard',
    ja: 'レオタード',
    zh: '紧身连衣裤',
    zhAliases: ['緊身連衣褲', '紧身衣', '緊身衣'],
  ),
  TagSynonymConcept(
    en: 'bodysuit',
    enAliases: ['plugsuit'],
    ja: 'ボディスーツ',
    jaAliases: ['プラグスーツ'],
    zh: '紧身战斗服',
    zhAliases: ['緊身戰鬥服', '驾驶服', '駕駛服'],
  ),
  TagSynonymConcept(
    en: 'hoodie',
    ja: 'パーカー',
    zh: '卫衣',
    zhAliases: ['衛衣', '连帽衫', '連帽衫'],
  ),
  TagSynonymConcept(
    en: 'sweater',
    ja: 'セーター',
    jaAliases: ['ニット'],
    zh: '毛衣',
    zhAliases: ['针织衫', '針織衫'],
  ),
  TagSynonymConcept(
    en: 'virgin_killer_sweater',
    ja: '童貞を殺すセーター',
    zh: '露背毛衣',
  ),
  TagSynonymConcept(
    en: 'oversized_shirt',
    enAliases: ['boyfriend_shirt'],
    ja: '彼シャツ',
    zh: '男友衬衫',
    zhAliases: ['男友襯衫', '宽大衬衫', '寬大襯衫'],
  ),
  TagSynonymConcept(
    en: 'suit',
    ja: 'スーツ',
    zh: '西装',
    zhAliases: ['西裝', '正装', '正裝'],
  ),
  TagSynonymConcept(
    en: 'military_uniform',
    ja: '軍服',
    zh: '军服',
    zhAliases: ['軍服', '军装', '軍裝'],
  ),
  TagSynonymConcept(
    en: 'armor',
    ja: '鎧',
    jaAliases: ['アーマー'],
    zh: '铠甲',
    zhAliases: ['鎧甲', '盔甲'],
  ),
  TagSynonymConcept(
    en: 'pleated_skirt',
    enAliases: ['miniskirt'],
    ja: 'ミニスカート',
    jaAliases: ['プリーツスカート'],
    zh: '百褶裙',
    zhAliases: ['短裙', '迷你裙'],
  ),
  TagSynonymConcept(
    en: 'apron',
    enAliases: ['naked_apron'],
    ja: 'エプロン',
    jaAliases: ['裸エプロン'],
    zh: '围裙',
    zhAliases: ['圍裙', '裸体围裙', '裸體圍裙'],
  ),
  TagSynonymConcept(
    en: 'pajamas',
    ja: 'パジャマ',
    zh: '睡衣',
  ),
  TagSynonymConcept(
    en: 'cape',
    enAliases: ['cloak'],
    ja: 'マント',
    zh: '披风',
    zhAliases: ['披風', '斗篷'],
  ),
  TagSynonymConcept(
    en: 'scarf',
    ja: 'マフラー',
    zh: '围巾',
    zhAliases: ['圍巾'],
  ),
  TagSynonymConcept(
    en: 'ribbon',
    enAliases: ['hair_ribbon'],
    ja: 'リボン',
    zh: '丝带',
    zhAliases: ['絲帶', '蝴蝶结', '蝴蝶結'],
  ),
  TagSynonymConcept(
    en: 'choker',
    ja: 'チョーカー',
    zh: '颈环',
    zhAliases: ['頸環', '项圈', '項圈'],
  ),
  TagSynonymConcept(
    en: 'headphones',
    ja: 'ヘッドホン',
    zh: '耳机',
    zhAliases: ['耳機', '头戴式耳机'],
  ),

  // ===========================================================================
  // 5. 场景、构图与画风
  // ===========================================================================
  TagSynonymConcept(
    en: 'scenery',
    enAliases: ['landscape'],
    ja: '風景',
    jaAliases: ['景色'],
    zh: '风景',
    zhAliases: ['風景', '景色'],
  ),
  TagSynonymConcept(
    en: 'sky',
    ja: '空',
    zh: '天空',
  ),
  TagSynonymConcept(
    en: 'blue_sky',
    ja: '青空',
    zh: '蓝天',
    zhAliases: ['藍天', '晴空'],
  ),
  TagSynonymConcept(
    en: 'sunset',
    enAliases: ['dusk'],
    ja: '夕焼け',
    jaAliases: ['夕暮れ', '夕方'],
    zh: '夕阳',
    zhAliases: ['夕陽', '黄昏', '黃昏', '日落', '晚霞'],
  ),
  TagSynonymConcept(
    en: 'sunrise',
    enAliases: ['dawn'],
    ja: '朝焼け',
    jaAliases: ['夜明け'],
    zh: '日出',
    zhAliases: ['黎明', '朝霞'],
  ),
  TagSynonymConcept(
    en: 'starry_sky',
    ja: '星空',
    jaAliases: ['夜空'],
    zh: '星空',
    zhAliases: ['夜空'],
  ),
  TagSynonymConcept(
    en: 'night',
    enAliases: ['night_view', 'nightscape'],
    ja: '夜景',
    jaAliases: ['夜'],
    zh: '夜景',
    zhAliases: ['夜晚'],
  ),
  TagSynonymConcept(
    en: 'moon',
    enAliases: ['full_moon'],
    ja: '月',
    jaAliases: ['満月'],
    zh: '月亮',
    zhAliases: ['满月', '滿月'],
  ),
  TagSynonymConcept(
    en: 'cherry_blossoms',
    enAliases: ['sakura'],
    ja: '桜',
    jaAliases: ['サクラ', 'さくら'],
    zh: '樱花',
    zhAliases: ['櫻花'],
  ),
  TagSynonymConcept(
    en: 'beach',
    enAliases: ['ocean', 'seaside', 'sea'],
    ja: '海',
    jaAliases: ['ビーチ', '砂浜'],
    zh: '海边',
    zhAliases: ['海邊', '大海', '海滩', '海灘', '沙滩', '沙灘'],
  ),
  TagSynonymConcept(
    en: 'rain',
    enAliases: ['raining'],
    ja: '雨',
    zh: '雨天',
    zhAliases: ['下雨', '雨景'],
  ),
  TagSynonymConcept(
    en: 'snow',
    enAliases: ['snowing'],
    ja: '雪',
    jaAliases: ['雪景色'],
    zh: '雪景',
    zhAliases: ['下雪', '雪天'],
  ),
  TagSynonymConcept(
    en: 'cityscape',
    enAliases: ['city', 'urban'],
    ja: '街並み',
    jaAliases: ['都市', '都会'],
    zh: '城市',
    zhAliases: ['都市', '街景'],
  ),
  TagSynonymConcept(
    en: 'forest',
    enAliases: ['woods'],
    ja: '森',
    zh: '森林',
    zhAliases: ['树林', '樹林'],
  ),
  TagSynonymConcept(
    en: 'classroom',
    ja: '教室',
    zh: '教室',
  ),
  TagSynonymConcept(
    en: 'bedroom',
    ja: 'ベッド',
    jaAliases: ['寝室'],
    zh: '卧室',
    zhAliases: ['臥室', '床'],
  ),
  TagSynonymConcept(
    en: 'bathroom',
    enAliases: ['bath', 'onsen'],
    ja: 'お風呂',
    jaAliases: ['温泉'],
    zh: '浴室',
    zhAliases: ['温泉', '溫泉', '泡澡'],
  ),
  TagSynonymConcept(
    en: 'shrine',
    ja: '神社',
    jaAliases: ['鳥居'],
    zh: '神社',
    zhAliases: ['鸟居', '鳥居'],
  ),
  TagSynonymConcept(
    en: 'ruins',
    ja: '廃墟',
    zh: '废墟',
    zhAliases: ['廢墟', '遗迹', '遺跡'],
  ),
  TagSynonymConcept(
    en: 'watercolor_(medium)',
    enAliases: ['watercolor'],
    ja: '水彩',
    jaAliases: ['水彩画'],
    zh: '水彩',
    zhAliases: ['水彩画', '水彩畫'],
  ),
  TagSynonymConcept(
    en: 'impasto',
    enAliases: ['painterly'],
    ja: '厚塗り',
    zh: '厚涂',
    zhAliases: ['厚塗'],
  ),
  TagSynonymConcept(
    en: 'cel_shading',
    ja: 'アニメ塗り',
    zh: '赛璐璐',
    zhAliases: ['賽璐璐', '平涂', '平塗', '赛璐珞'],
  ),
  TagSynonymConcept(
    en: 'cyberpunk',
    ja: 'サイバーパンク',
    zh: '赛博朋克',
    zhAliases: ['賽博朋克', '赛博', '賽博'],
  ),
  TagSynonymConcept(
    en: 'steampunk',
    ja: 'スチームパンク',
    zh: '蒸汽朋克',
  ),
  TagSynonymConcept(
    en: 'pixel_art',
    ja: 'ドット絵',
    jaAliases: ['ピクセルアート'],
    zh: '像素风',
    zhAliases: ['像素風', '像素画', '像素畫'],
  ),
  TagSynonymConcept(
    en: 'monochrome',
    enAliases: ['manga', 'greyscale'],
    ja: 'モノクロ',
    jaAliases: ['白黒', '漫画'],
    zh: '黑白漫画',
    zhAliases: ['黑白漫畫', '黑白', '单色', '單色', '漫画', '漫畫'],
  ),
  TagSynonymConcept(
    en: 'sketch',
    enAliases: ['lineart'],
    ja: '落書き',
    jaAliases: ['線画', 'スケッチ'],
    zh: '草稿',
    zhAliases: ['涂鸦', '塗鴉', '线稿', '線稿', '素描'],
  ),
  TagSynonymConcept(
    en: 'retro_artstyle',
    enAliases: ['1990s_(style)'],
    ja: 'レトロ',
    zh: '复古画风',
    zhAliases: ['復古畫風', '复古风', '復古風'],
  ),
  TagSynonymConcept(
    en: 'original',
    ja: 'オリジナル',
    jaAliases: ['創作'],
    zh: '原創',
    zhAliases: ['原创', '原创角色', '原創角色'],
  ),
  TagSynonymConcept(
    en: 'background',
    ja: '背景',
    zh: '背景',
  ),
  TagSynonymConcept(
    en: 'close-up',
    enAliases: ['closeup', 'portrait'],
    ja: 'アップ',
    jaAliases: ['顔アップ'],
    zh: '特写',
    zhAliases: ['特寫', '大头', '大頭'],
  ),
  TagSynonymConcept(
    en: 'full_body',
    ja: '全身',
    zh: '全身',
  ),
  TagSynonymConcept(
    en: 'upper_body',
    ja: 'バストアップ',
    zh: '半身',
    zhAliases: ['半身像'],
  ),
  TagSynonymConcept(
    en: 'from_behind',
    ja: '後ろ姿',
    jaAliases: ['背中'],
    zh: '背影',
    zhAliases: ['背面'],
  ),
  TagSynonymConcept(
    en: 'looking_at_viewer',
    ja: 'カメラ目線',
    jaAliases: ['こっち見ろ'],
    zh: '看镜头',
    zhAliases: ['看鏡頭', '直视', '直視'],
  ),
  TagSynonymConcept(
    en: 'chibi',
    enAliases: ['super_deformed'],
    ja: 'ちびキャラ',
    jaAliases: ['デフォルメ', 'ミニキャラ'],
    zh: 'Q版',
    zhAliases: ['Q版人物', '二头身', '二頭身'],
  ),
  TagSynonymConcept(
    en: 'dynamic_angle',
    enAliases: ['foreshortening'],
    ja: 'パース',
    jaAliases: ['煽り', '俯瞰'],
    zh: '大透视',
    zhAliases: ['大透視', '仰视', '俯视'],
  ),
  TagSynonymConcept(
    en: 'backlighting',
    ja: '逆光',
    zh: '逆光',
  ),

  // ===========================================================================
  // 6. 常见题材与常用成人通用词（不含任何黑名单敏感词）
  // ===========================================================================
  TagSynonymConcept(
    en: 'yuri',
    enAliases: ['girls_love'],
    ja: '百合',
    zh: '百合',
    zhAliases: ['女同', '橘势', '橘勢'],
  ),
  TagSynonymConcept(
    en: 'yaoi',
    enAliases: ['boys_love'],
    ja: 'BL',
    jaAliases: ['ボーイズラブ'],
    zh: '耽美',
    zhAliases: ['BL', '腐向'],
  ),
  TagSynonymConcept(
    en: 'fantasy',
    ja: 'ファンタジー',
    zh: '奇幻',
    zhAliases: ['幻想'],
  ),
  TagSynonymConcept(
    en: 'science_fiction',
    enAliases: ['sci-fi'],
    ja: 'SF',
    zh: '科幻',
  ),
  TagSynonymConcept(
    en: 'mecha',
    ja: 'メカ',
    jaAliases: ['ロボット'],
    zh: '机甲',
    zhAliases: ['機甲', '机器人', '機器人'],
  ),
  TagSynonymConcept(
    en: 'magic',
    ja: '魔法',
    zh: '魔法',
  ),
  TagSynonymConcept(
    en: 'sword',
    enAliases: ['katana'],
    ja: '刀',
    jaAliases: ['日本刀', '剣'],
    zh: '刀剑',
    zhAliases: ['刀劍', '太刀', '长剑', '長劍'],
  ),
  TagSynonymConcept(
    en: 'gun',
    enAliases: ['firearm', 'rifle'],
    ja: '銃',
    zh: '枪械',
    zhAliases: ['槍械', '枪', '槍'],
  ),
  TagSynonymConcept(
    en: 'umbrella',
    ja: '傘',
    jaAliases: ['和傘'],
    zh: '雨伞',
    zhAliases: ['雨傘', '伞', '傘'],
  ),
  TagSynonymConcept(
    en: 'flower',
    enAliases: ['flowers'],
    ja: '花',
    zh: '花朵',
    zhAliases: ['鲜花', '鮮花'],
  ),
  TagSynonymConcept(
    en: 'butterfly',
    ja: '蝶',
    zh: '蝴蝶',
  ),
  TagSynonymConcept(
    en: 'cat',
    ja: '猫',
    jaAliases: ['ねこ'],
    zh: '猫咪',
    zhAliases: ['貓咪', '猫', '貓'],
  ),
  TagSynonymConcept(
    en: 'fox',
    ja: '狐',
    zh: '狐狸',
  ),
  TagSynonymConcept(
    en: 'dragon',
    ja: 'ドラゴン',
    jaAliases: ['龍'],
    zh: '巨龙',
    zhAliases: ['巨龍', '龙', '龍'],
  ),
  TagSynonymConcept(
    en: 'couple',
    ja: 'カップル',
    jaAliases: ['男女'],
    zh: '情侣',
    zhAliases: ['情侶', 'CP'],
  ),
  TagSynonymConcept(
    en: 'harem',
    ja: 'ハーレム',
    zh: '後宮',
    zhAliases: ['后宫'],
  ),
  TagSynonymConcept(
    en: 'romance',
    enAliases: ['vanilla'],
    ja: '純愛',
    jaAliases: ['恋愛'],
    zh: '純愛',
    zhAliases: ['纯爱', '恋爱', '戀愛'],
  ),
  TagSynonymConcept(
    en: 'nude',
    enAliases: ['completely_nude'],
    ja: '全裸',
    zh: '全裸',
    zhAliases: ['裸体', '裸體'],
  ),
  TagSynonymConcept(
    en: 'topless',
    ja: 'トップレス',
    zh: '裸上身',
    zhAliases: ['半裸'],
  ),
  TagSynonymConcept(
    en: 'cleavage',
    ja: '谷間',
    jaAliases: ['胸の谷間'],
    zh: '乳沟',
    zhAliases: ['乳溝'],
  ),
  TagSynonymConcept(
    en: 'thighs',
    ja: '太もも',
    zh: '大腿',
    zhAliases: ['肉腿'],
  ),
  TagSynonymConcept(
    en: 'ass',
    enAliases: ['butt'],
    ja: 'お尻',
    jaAliases: ['尻'],
    zh: '美臀',
    zhAliases: ['屁股', '翘臀', '翹臀'],
  ),
  TagSynonymConcept(
    en: 'feet',
    enAliases: ['foot_focus'],
    ja: '足裏',
    jaAliases: ['足フェチ'],
    zh: '足控',
    zhAliases: ['玉足', '脚底', '腳底'],
  ),
  TagSynonymConcept(
    en: 'navel',
    enAliases: ['midriff'],
    ja: 'へそ',
    zh: '肚脐',
    zhAliases: ['肚臍', '露脐', '露臍'],
  ),
  TagSynonymConcept(
    en: 'armpits',
    ja: '腋',
    jaAliases: ['ワキ'],
    zh: '腋下',
  ),
  TagSynonymConcept(
    en: 'collarbone',
    ja: '鎖骨',
    zh: '锁骨',
    zhAliases: ['鎖骨'],
  ),
  TagSynonymConcept(
    en: 'bondage',
    enAliases: ['tied_up'],
    ja: '拘束',
    jaAliases: ['緊縛'],
    zh: '拘束',
    zhAliases: ['捆绑', '捆綁', '紧缚', '緊縛'],
  ),
  TagSynonymConcept(
    en: 'tentacles',
    ja: '触手',
    zh: '觸手',
    zhAliases: ['触手'],
  ),
  TagSynonymConcept(
    en: 'cowgirl_position',
    ja: '騎乗位',
    zh: '騎乘位',
    zhAliases: ['骑乘位'],
  ),
  TagSynonymConcept(
    en: 'paizuri',
    ja: 'パイズリ',
    zh: '乳交',
  ),
  TagSynonymConcept(
    en: 'oral',
    enAliases: ['fellatio'],
    ja: 'フェラ',
    zh: '口交',
  ),
  TagSynonymConcept(
    en: 'sweat',
    ja: '汗',
    zh: '汗水',
    zhAliases: ['流汗'],
  ),
  TagSynonymConcept(
    en: 'ahegao',
    ja: 'アヘ顔',
    zh: '阿黑顏',
    zhAliases: ['阿黑颜', '高潮脸', '高潮臉'],
  ),
  TagSynonymConcept(
    en: 'animation',
    enAliases: ['animated'],
    ja: 'うごイラ',
    jaAliases: ['アニメーション'],
    zh: '动图',
    zhAliases: ['動圖', '动画', '動畫'],
  ),
];
