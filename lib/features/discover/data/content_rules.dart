import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../model/feed_item.dart';

/// 顶栏 NSFW 快捷筛选模式。黑名单标签在所有模式下都会强制拦截。
enum NsfwFilter {
  /// 默认模式：隐藏成人内容（NSFW），保留全年龄和默认模糊的敏感内容。
  sfwOnly,

  /// 全部模式：显示全年龄、敏感和成人内容（敏感/成人仍默认模糊）。
  includeNsfw,

  /// 仅看 NSFW：在线源只显示明确分级的 R-18 / Explicit 作品。
  nsfwOnly;

  /// 点击顶栏快捷开关时循环切换的下一个模式。
  NsfwFilter get next => switch (this) {
        NsfwFilter.sfwOnly => NsfwFilter.includeNsfw,
        NsfwFilter.includeNsfw => NsfwFilter.nsfwOnly,
        NsfwFilter.nsfwOnly => NsfwFilter.sfwOnly,
      };

  String get label => switch (this) {
        NsfwFilter.sfwOnly => '隐藏 NSFW',
        NsfwFilter.includeNsfw => '含 NSFW',
        NsfwFilter.nsfwOnly => '仅 NSFW',
      };

  String get tooltip => switch (this) {
        NsfwFilter.sfwOnly => 'NSFW：已隐藏（点击显示）',
        NsfwFilter.includeNsfw => 'NSFW：显示全部（点击仅看 NSFW）',
        NsfwFilter.nsfwOnly => 'NSFW：仅看 NSFW（点击隐藏）',
      };

  /// 判断某条内容的分级是否符合当前筛选模式。
  bool matches(ContentRating rating) => switch (this) {
        NsfwFilter.sfwOnly => rating != ContentRating.adult,
        NsfwFilter.includeNsfw => true,
        NsfwFilter.nsfwOnly => rating == ContentRating.adult,
      };

  /// 在线条目同时需要单作品的明确信号，不能只用为安全而保守推断的
  /// 成人分级。R-18G 不属于仅 R-18；跨频道出现的 R-18G 标签也优先排除。
  bool matchesItem(FeedItem item, {Iterable<String>? tags}) =>
      matchesVerifiedRating(
        item.rating,
        confirmedAdult: item.hasExplicitAdultRating && item.pixivXRestrict != 2,
        tags: tags ?? item.tags,
      );

  /// Apply exactly the same strict match to live and persisted evidence.
  bool matchesVerifiedRating(
    ContentRating rating, {
    required bool confirmedAdult,
    required Iterable<String> tags,
  }) {
    if (!matches(rating)) return false;
    if (this != NsfwFilter.nsfwOnly) return true;
    return confirmedAdult && !tags.any(ContentRules.isR18GTag);
  }
}

/// 固定的内容规则，没有开关，所有来源都要经过这里。
///
/// - 标签黑名单：命中任一标签就整条不显示、不保存。涉及未成年人和真人的标签都放在这里。
/// - 分级：默认隐藏成人内容，可通过顶栏 NSFW 快捷开关切换。
///
/// 黑名单只是起步版本，需要 yuu 审阅并补充。匹配是完整匹配，不做子串匹配，避免误伤普通标签。
class ContentRules {
  const ContentRules({this.customBlockedTags = const <String>{}});

  /// 用户自定义的额外屏蔽标签（规范化后的小写形式）。仅叠加拦截，不能覆盖永久规则。
  final Set<String> customBlockedTags;

  static const blockedTags = <String>{
    // 未成年人相关
    'loli',
    'lolicon',
    'shota',
    'shotacon',
    'child',
    'children',
    'underage',
    'minor',
    'minors',
    'toddler',
    'infant',
    'ロリ',
    'ロリコン',
    'ショタ',
    '幼女',
    '幼児',
    '児童',
    '未成年',
    // 真人内容（本 app 只收二次元）
    'photo',
    'photograph',
    'photography',
    'real person',
    'cosplay',
    'irl',
    '実写',
    '写真',
    '真人',
    'コスプレ',
  };

  static String normalizeTag(String tag) => tag.trim().toLowerCase();

  /// 规范化用于内容屏蔽组匹配的标签：去除首尾空白与前导 `#`、`_` 转空格、折叠空白并转小写。
  static String normalizeBlockTag(String tag) => tag
      .trim()
      .replaceFirst(RegExp(r'^#+'), '')
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  static bool isR18Tag(String tag) => switch (normalizeTag(tag)) {
        'r-18' || 'r18' => true,
        _ => false,
      };

  static bool isR18GTag(String tag) => switch (normalizeTag(tag)) {
        'r-18g' || 'r18g' => true,
        _ => false,
      };

  /// 规范化用户输入的自定义屏蔽标签：去除首尾空白、前导 `#` 并统一小写。
  static String normalizeCustomTag(String tag) =>
      normalizeTag(tag.trim().replaceFirst(RegExp(r'^#+'), ''));

  static bool isBlockedTag(String tag) =>
      blockedTags.contains(normalizeTag(tag));

  /// 判断标签是否命中永久黑名单或传入的自定义屏蔽标签。
  static bool isBlockedByAny(String tag, Iterable<String> customTags) {
    if (isBlockedTag(tag)) return true;
    final normalized = normalizeTag(tag);
    if (normalized.isEmpty) return false;
    for (final custom in customTags) {
      if (normalizeCustomTag(custom) == normalized) return true;
    }
    return false;
  }

  /// 从正文里取出 #标签，支持中文、日文和英文。
  static List<String> hashtagsIn(String text) {
    final pattern = RegExp(r'#([\p{L}\p{N}_]+)', unicode: true);
    return [for (final match in pattern.allMatches(text)) match.group(1)!];
  }

  /// 是否命中用户自定义屏蔽标签。
  bool isBlockedByCustom(String tag) {
    if (customBlockedTags.isEmpty) return false;
    final normalized = normalizeTag(tag);
    if (normalized.isEmpty) return false;
    return customBlockedTags.contains(normalized) ||
        customBlockedTags.any((t) => normalizeCustomTag(t) == normalized);
  }

  /// 是否命中永久黑名单或自定义屏蔽标签。
  bool isBlocked(String tag) => isBlockedTag(tag) || isBlockedByCustom(tag);

  /// 是否通过标签黑名单检查（永久黑名单在所有模式下均生效，无开关；
  /// 若配置了自定义屏蔽标签则一并拦截）。
  bool isAllowedByBlacklist(FeedItem item) => !item.tags.any(isBlocked);

  /// 这条内容能否在默认发现页（隐藏 NSFW）中显示。
  bool isVisible(FeedItem item, {NsfwFilter filter = NsfwFilter.sfwOnly}) {
    if (!isAllowedByBlacklist(item)) return false;
    return filter.matchesItem(item);
  }
}

/// 添加自定义屏蔽标签的结果。
enum CustomTagAddResult {
  added,
  empty,
  duplicate,
  alreadyPermanent,
}

/// 持久化管理用户自定义屏蔽标签（个人雷区词），不影响永久黑名单规则。
class CustomBlockedTagsStore extends ChangeNotifier {
  CustomBlockedTagsStore({
    Iterable<String> initial = const [],
    Future<File> Function()? resolveFile,
  }) : _resolveFile = resolveFile {
    _tags = _sanitize(initial);
  }

  /// 纯内存模式（用于单元测试或临时状态）。
  CustomBlockedTagsStore.memory({
    Iterable<String> initial = const [],
  }) : _resolveFile = null {
    _tags = _sanitize(initial);
  }

  late List<String> _tags;
  final Future<File> Function()? _resolveFile;
  Future<void>? _pendingLoad;
  Future<void> _pendingWrite = Future.value();
  bool _loaded = false;
  bool _disposed = false;

  List<String> get tags => List<String>.unmodifiable(_tags);
  bool get loaded => _resolveFile == null || _loaded;

  bool blocksTag(String tag) => _tags.contains(ContentRules.normalizeTag(tag));

  ContentRules toRules() => ContentRules(customBlockedTags: _tags.toSet());

  Future<void> load() {
    final resolver = _resolveFile;
    if (resolver == null) return Future.value();
    return _pendingLoad ??= _loadFromDisk(resolver);
  }

  Future<void> _loadFromDisk(Future<File> Function() resolver) async {
    try {
      final file = await Future.sync(resolver);
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        _tags = _sanitize(decoded.whereType<String>());
      }
    } catch (_) {
      // 配置文件损坏或无法读取时回退当前内存状态。
    } finally {
      _loaded = true;
      if (!_disposed) notifyListeners();
    }
  }

  /// Adds imported blocks without clearing or replacing existing rules.
  Future<void> mergeBackupTags(Iterable<String> incoming) async {
    await load();
    final sanitized = _sanitize(incoming);
    if (sanitized.isEmpty) return;
    final queued = _pendingWrite.then((_) async {
      final next = _sanitize([..._tags, ...sanitized]);
      if (next.length == _tags.length) return;
      final resolver = _resolveFile;
      if (resolver != null) {
        await _writeBackupPreferences(await resolver(), next);
      }
      _tags = _sanitize([..._tags, ...sanitized]);
      if (!_disposed) notifyListeners();
    });
    _pendingWrite = queued.catchError((Object _) {});
    await queued;
  }

  Future<CustomTagAddResult> add(String raw) async {
    if (!loaded) await load();
    final normalized = ContentRules.normalizeCustomTag(raw);
    if (normalized.isEmpty) return CustomTagAddResult.empty;
    if (ContentRules.isBlockedTag(normalized)) {
      return CustomTagAddResult.alreadyPermanent;
    }
    if (_tags.contains(normalized)) return CustomTagAddResult.duplicate;

    _tags = [..._tags, normalized];
    if (!_disposed) notifyListeners();
    await _persist();
    return CustomTagAddResult.added;
  }

  Future<bool> remove(String tag) async {
    if (!loaded) await load();
    final normalized = ContentRules.normalizeCustomTag(tag);
    if (!_tags.contains(normalized)) return false;

    _tags = _tags.where((t) => t != normalized).toList();
    if (!_disposed) notifyListeners();
    await _persist();
    return true;
  }

  Future<void> _persist() {
    final resolver = _resolveFile;
    if (resolver == null) return Future.value();
    final snapshot = _tags;
    return _pendingWrite = _pendingWrite.then((_) async {
      try {
        final file = await resolver();
        await file.parent.create(recursive: true);
        await file.writeAsString(jsonEncode(snapshot), flush: true);
      } catch (_) {
        // 忽略写入异常，内存状态仍生效。
      }
    });
  }

  static List<String> _sanitize(Iterable<String> rawTags) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawTags) {
      final normalized = ContentRules.normalizeCustomTag(raw);
      if (normalized.isEmpty || ContentRules.isBlockedTag(normalized)) {
        continue;
      }
      if (seen.add(normalized)) {
        result.add(normalized);
      }
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

CustomBlockedTagsStore createDefaultCustomBlockedTagsStore() {
  return CustomBlockedTagsStore(
    resolveFile: () async {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'custom_blocked_tags.json'));
    },
  );
}

/// 在线内容屏蔽分组。通用组在所有分级下生效；NSFW 组仅在敏感/成人分级生效，绝不拦截全年龄内容。
enum ContentBlockGroup {
  aiGenerated(
    key: 'aiGenerated',
    title: 'AI 生成',
    description: '屏蔽明确标注 AI 绘图的标签',
    nsfwOnly: false,
  ),
  heavy(
    key: 'heavy',
    title: '重口',
    description: '屏蔽排泄、Scat 等重口味内容',
    nsfwOnly: false,
  ),
  guro(
    key: 'guro',
    title: '猎奇',
    description: '屏蔽 R-18G 与血腥猎奇内容',
    nsfwOnly: false,
  ),
  nsfwMale(
    key: 'nsfwMale',
    title: '男性',
    description: '屏蔽 BL / 男同 / 伪娘与纯男向（保留男女向）',
    nsfwOnly: true,
  ),
  nsfwFurry(
    key: 'nsfwFurry',
    title: '福瑞',
    description: '屏蔽兽人 / Furry（保留兽耳娘）',
    nsfwOnly: true,
  ),
  nsfwFutanari(
    key: 'nsfwFutanari',
    title: '扶她',
    description: '屏蔽扶她 / Futanari 相关作品',
    nsfwOnly: true,
  ),
  nsfwNtr(
    key: 'nsfwNtr',
    title: 'NTR',
    description: '屏蔽 NTR / 寝取相关作品',
    nsfwOnly: true,
  ),
  nsfwTentacle(
    key: 'nsfwTentacle',
    title: '触手 / 异种',
    description: '屏蔽触手、异种奸、虫奸等相关作品',
    nsfwOnly: true,
  );

  const ContentBlockGroup({
    required this.key,
    required this.title,
    required this.description,
    required this.nsfwOnly,
  });

  final String key;
  final String title;
  final String description;
  final bool nsfwOnly;

  String get summaryTitle => nsfwOnly ? 'NSFW $title' : title;

  static ContentBlockGroup? fromKey(String key) {
    for (final group in values) {
      if (group.key == key) return group;
    }
    return null;
  }
}

/// 在线内容的独立屏蔽偏好，不影响保存及永久黑名单。
@immutable
class ContentBlockPreferences {
  const ContentBlockPreferences({
    bool blockHeavy = false,
    bool blockGuro = false,
    Set<ContentBlockGroup> enabledGroups = const <ContentBlockGroup>{},
  })  : _blockHeavy = blockHeavy,
        _blockGuro = blockGuro,
        _enabledGroups = enabledGroups;

  final bool _blockHeavy;
  final bool _blockGuro;
  final Set<ContentBlockGroup> _enabledGroups;

  bool get blockHeavy =>
      _blockHeavy || _enabledGroups.contains(ContentBlockGroup.heavy);
  bool get blockGuro =>
      _blockGuro || _enabledGroups.contains(ContentBlockGroup.guro);

  Set<ContentBlockGroup> get enabledGroups {
    if (!_blockHeavy && !_blockGuro) {
      return Set<ContentBlockGroup>.unmodifiable(_enabledGroups);
    }
    return Set<ContentBlockGroup>.unmodifiable({
      ..._enabledGroups,
      if (_blockHeavy) ContentBlockGroup.heavy,
      if (_blockGuro) ContentBlockGroup.guro,
    });
  }

  bool isEnabled(ContentBlockGroup group) => switch (group) {
        ContentBlockGroup.heavy => blockHeavy,
        ContentBlockGroup.guro => blockGuro,
        _ => _enabledGroups.contains(group),
      };

  static const aiGeneratedTags = <String>{
    'ai-generated',
    'ai generated',
    'novelai',
    'stable diffusion',
    'stablediffusion',
    'ai生成',
    'aiイラスト',
    'ai画',
    'ai绘图',
    'ai绘画',
    'ai作画',
    'ai作品',
    'ai絵',
    'midjourney',
    'ai art',
    'ai-art',
    'ai illustration',
    'ai generated art',
    'ai-generated art',
    'generated by ai',
  };

  static const heavyTags = <String>{
    '重口',
    '重口味',
    '重口向',
    'scat',
    'scatology',
    'coprophilia',
    '排泄',
    'スカトロ',
    'スカトロジー',
  };

  static const guroTags = <String>{
    '猎奇',
    '獵奇',
    '猟奇',
    'グロ',
    'グロテスク',
    'guro',
    'gore',
    'r-18g',
    'r18g',
  };

  static const nsfwMaleDirectTags = <String>{
    'yaoi',
    'bara',
    'bl',
    'gay',
    'male only',
    'male focus',
    'solo male',
    'otokonoko',
    'femboy',
    'trap',
    'crossdressing',
    '腐向け',
    'ゲイ',
    'ホモ',
    '男の娘',
    '男同士',
    '男性のみ',
    '耽美',
    '男同',
  };

  static const nsfwMaleConditionalTags = <String>{
    '1boy',
    'multiple boys',
    'male',
    'boy',
    '男',
    '男性',
  };

  static const nsfwMaleFemaleTags = <String>{
    '1girl',
    'multiple girls',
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
  };

  static const nsfwFurryTags = <String>{
    'furry',
    'anthro',
    'kemono',
    'scalie',
    'feral',
    '獣人',
    'ケモノ',
    'メスケモ',
    'オスケモ',
    '兽人',
    '福瑞',
    '獸人',
    'furry male',
    'furry female',
  };

  static const nsfwFutanariTags = <String>{
    'futanari',
    'futa',
    'ふたなり',
    '扶她',
    '扶他',
    'shemale',
    'hermaphrodite',
  };

  static const nsfwNtrTags = <String>{
    'ntr',
    'netorare',
    '寝取られ',
    '寝取り',
    'cuckold',
    '牛头人',
  };

  static const nsfwTentacleTags = <String>{
    'tentacles',
    'tentacle sex',
    'tentacle',
    '触手',
    '触手責め',
    '異種姦',
    '虫姦',
    'bestiality',
    '异种奸',
    '虫奸',
  };

  /// [tags] 可传入同一作品跨来源频道的标签并集；默认使用条目自身标签。
  bool allows(FeedItem item, {Iterable<String>? tags}) {
    final groups = enabledGroups;
    if (groups.isEmpty) return true;
    if (groups.contains(ContentBlockGroup.guro) && item.pixivXRestrict == 2) {
      return false;
    }
    final normalized = <String>{
      for (final raw in tags ?? item.tags)
        if (ContentRules.normalizeBlockTag(raw) case final tag
            when tag.isNotEmpty)
          tag,
    };
    if (normalized.isEmpty) return true;

    if (groups.contains(ContentBlockGroup.aiGenerated) &&
        normalized.any(aiGeneratedTags.contains)) {
      return false;
    }
    if (groups.contains(ContentBlockGroup.heavy) &&
        normalized.any(heavyTags.contains)) {
      return false;
    }
    if (groups.contains(ContentBlockGroup.guro) &&
        normalized.any(guroTags.contains)) {
      return false;
    }

    final isNsfw = item.rating == ContentRating.sensitive ||
        item.rating == ContentRating.adult;
    if (!isNsfw) return true;

    if (groups.contains(ContentBlockGroup.nsfwMale)) {
      if (normalized.any(nsfwMaleDirectTags.contains)) return false;
      if (normalized.any(nsfwMaleConditionalTags.contains) &&
          !normalized.any(nsfwMaleFemaleTags.contains)) {
        return false;
      }
    }
    if (groups.contains(ContentBlockGroup.nsfwFurry) &&
        normalized.any(nsfwFurryTags.contains)) {
      return false;
    }
    if (groups.contains(ContentBlockGroup.nsfwFutanari) &&
        normalized.any(nsfwFutanariTags.contains)) {
      return false;
    }
    if (groups.contains(ContentBlockGroup.nsfwNtr) &&
        normalized.any(nsfwNtrTags.contains)) {
      return false;
    }
    if (groups.contains(ContentBlockGroup.nsfwTentacle) &&
        normalized.any(nsfwTentacleTags.contains)) {
      return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ContentBlockPreferences &&
          setEquals(enabledGroups, other.enabledGroups);

  @override
  int get hashCode => Object.hashAllUnordered(enabledGroups);
}

/// 供在线列表监听；调用 [ContentBlockPreferences.allows] 进行非破坏性过滤。
final ValueNotifier<ContentBlockPreferences> contentBlockPreferences =
    ValueNotifier<ContentBlockPreferences>(const ContentBlockPreferences());

/// 敏感 / NSFW 内容缩略图模糊全局开关（默认开启，确保既有安全默认行为不变）。
final ValueNotifier<bool> sensitiveBlurEnabled = ValueNotifier<bool>(true);

/// 持久化管理「敏感 / NSFW 缩略图模糊」开关，同步驱动全局 [sensitiveBlurEnabled]。
class SensitiveBlurStore extends ChangeNotifier {
  SensitiveBlurStore({
    bool initial = true,
    Future<File> Function()? resolveFile,
  })  : _enabled = initial,
        _resolveFile = resolveFile;

  /// 纯内存模式（用于单元测试或临时状态）。
  SensitiveBlurStore.memory({
    bool initial = true,
  })  : _enabled = initial,
        _resolveFile = null;

  bool _enabled;
  final Future<File> Function()? _resolveFile;
  bool _loaded = false;
  bool _disposed = false;
  final Set<ContentBlockGroup> _blockedGroups = <ContentBlockGroup>{};
  bool _blurChanged = false;
  final Set<ContentBlockGroup> _dirtyGroups = <ContentBlockGroup>{};
  Future<void> _pendingWrite = Future.value();
  Future<void>? _loadFuture;

  Set<ContentBlockGroup> get blockedGroups =>
      Set<ContentBlockGroup>.unmodifiable(_blockedGroups);
  bool isGroupBlocked(ContentBlockGroup group) =>
      _blockedGroups.contains(group);
  bool get blockHeavy => _blockedGroups.contains(ContentBlockGroup.heavy);
  bool get blockGuro => _blockedGroups.contains(ContentBlockGroup.guro);
  bool get enabled => _enabled;
  bool get loaded => _loaded;

  Future<void> load() => _loadFuture ??= _load();

  Future<void> _load() async {
    _loaded = true;
    final resolver = _resolveFile;
    if (resolver == null) {
      _syncGlobal(_enabled);
      _syncBlocks();
      return;
    }
    try {
      final file = await resolver();
      if (!await file.exists()) {
        _syncGlobal(_enabled);
        _syncBlocks();
        return;
      }
      final decoded = jsonDecode(await file.readAsString());
      bool? parsed;
      if (decoded is Map<String, dynamic> && decoded['enabled'] is bool) {
        parsed = decoded['enabled'] as bool;
      } else if (decoded is bool) {
        parsed = decoded;
      }
      if (parsed != null) {
        if (!_blurChanged) _enabled = parsed;
      }
      if (decoded is Map) {
        if (decoded['blockedGroups'] is List) {
          for (final raw in decoded['blockedGroups'] as List) {
            if (raw is String) {
              final group = ContentBlockGroup.fromKey(raw);
              if (group != null && !_dirtyGroups.contains(group)) {
                _blockedGroups.add(group);
              }
            }
          }
        }
        if (!_dirtyGroups.contains(ContentBlockGroup.heavy) &&
            decoded['blockHeavy'] == true) {
          _blockedGroups.add(ContentBlockGroup.heavy);
        }
        if (!_dirtyGroups.contains(ContentBlockGroup.guro) &&
            decoded['blockGuro'] == true) {
          _blockedGroups.add(ContentBlockGroup.guro);
        }
      }
      _syncBlocks();
      _syncGlobal(_enabled);
      if (!_disposed) notifyListeners();
    } catch (_) {
      // 配置文件损坏或无法读取时回退当前内存状态。
      _syncGlobal(_enabled);
      _syncBlocks();
    }
  }

  Future<void> setEnabled(bool value) async {
    final changed = _enabled != value;
    _blurChanged = true;
    _enabled = value;
    _syncGlobal(value);
    if (changed && !_disposed) {
      notifyListeners();
    }
    await _persist();
  }

  void _syncGlobal(bool value) {
    if (sensitiveBlurEnabled.value != value) {
      sensitiveBlurEnabled.value = value;
    }
  }

  Future<void> setGroupBlocked(ContentBlockGroup group, bool value) async {
    _dirtyGroups.add(group);
    final changed = value
        ? _blockedGroups.add(group)
        : _blockedGroups.remove(group);
    _syncBlocks();
    if (changed && !_disposed) notifyListeners();
    await _persist();
  }

  Future<void> clearBlockedGroups() async {
    _dirtyGroups.addAll(ContentBlockGroup.values);
    if (_blockedGroups.isNotEmpty) {
      _blockedGroups.clear();
      _syncBlocks();
      if (!_disposed) notifyListeners();
    }
    await _persist();
  }

  Future<void> setBlockHeavy(bool value) =>
      setGroupBlocked(ContentBlockGroup.heavy, value);

  Future<void> setBlockGuro(bool value) =>
      setGroupBlocked(ContentBlockGroup.guro, value);

  /// Backups can turn protections on but never turn them off.
  Future<void> mergeBackupProtection({
    required bool blur,
    bool heavy = false,
    bool guro = false,
    Iterable<ContentBlockGroup> blockedGroups = const [],
  }) async {
    await load();
    final incoming = <ContentBlockGroup>{
      ...blockedGroups,
      if (heavy) ContentBlockGroup.heavy,
      if (guro) ContentBlockGroup.guro,
    };
    final queued = _pendingWrite.then((_) async {
      final added = incoming.difference(_blockedGroups);
      if ((!blur || _enabled) && added.isEmpty) {
        return;
      }
      final nextEnabled = _enabled || blur;
      final nextGroups = {..._blockedGroups, ...added};
      final resolver = _resolveFile;
      if (resolver != null) {
        await _writeBackupPreferences(
          await resolver(),
          _encodePrefs(nextEnabled, nextGroups),
        );
      }
      _enabled = nextEnabled;
      _blockedGroups
        ..clear()
        ..addAll(nextGroups);
      _syncGlobal(_enabled);
      _syncBlocks();
      if (!_disposed) notifyListeners();
    });
    _pendingWrite = queued.catchError((Object _) {});
    await queued;
  }

  void _syncBlocks() {
    final next = ContentBlockPreferences(
      enabledGroups: Set<ContentBlockGroup>.of(_blockedGroups),
    );
    if (contentBlockPreferences.value == next) return;
    contentBlockPreferences.value = next;
  }

  static Map<String, Object?> _encodePrefs(
    bool enabled,
    Set<ContentBlockGroup> groups,
  ) =>
      {
        'enabled': enabled,
        'blockHeavy': groups.contains(ContentBlockGroup.heavy),
        'blockGuro': groups.contains(ContentBlockGroup.guro),
        'blockedGroups': [
          for (final group in ContentBlockGroup.values)
            if (groups.contains(group)) group.key,
        ],
      };

  Future<void> _persist() {
    final resolver = _resolveFile;
    if (resolver == null) return Future.value();
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await load();
        final snapshot = jsonEncode(_encodePrefs(_enabled, _blockedGroups));
        final file = await resolver();
        await file.parent.create(recursive: true);
        await file.writeAsString(snapshot, flush: true);
      } catch (_) {
        // 忽略写入异常，内存状态仍生效。
      }
    });
    return _pendingWrite;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

SensitiveBlurStore createDefaultSensitiveBlurStore() {
  return SensitiveBlurStore(
    resolveFile: () async {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'sensitive_blur_prefs.json'));
    },
  );
}

Future<void> _writeBackupPreferences(File file, Object value) async {
  await file.parent.create(recursive: true);
  final temporary = File('${file.path}.backup.tmp');
  try {
    await temporary.writeAsString(jsonEncode(value), flush: true);
    await temporary.rename(file.path);
  } finally {
    if (await temporary.exists()) await temporary.delete();
  }
}
