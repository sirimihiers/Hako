import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/artist_feed_sources.dart';
import 'data/artist_profile_parser.dart';
import 'data/bluesky_source.dart';
import 'data/booru_rankings.dart';
import 'data/custom_booru_source.dart';
import 'data/danbooru_source.dart';
import 'data/deviantart_source.dart';
import 'data/feed_source.dart';
import 'data/hanime_feed_cache.dart';
import 'data/hanime_parser.dart';
import 'data/hanime_source.dart';
import 'discover_tag_query.dart';
import 'data/pixiv_feed_sources.dart';
import 'data/pixiv_http_bridge.dart';
import 'data/pixiv_original_resolver.dart';
import 'data/plugins/contracts/source_contract.dart';
import 'data/plugins/install/source_installations.dart';
import 'data/plugins/manifest/source_manifest.dart';
import 'data/plugins/network/plugin_transport.dart';
import 'data/plugins/plugin_feed_source.dart';
import 'data/plugins/templates/booru_template.dart';
import 'model/feed_item.dart';
import 'data/sakugabooru_source.dart';
import 'data/source_session_vault.dart';
import 'data/tag_synonyms.dart';
import 'sources_config.dart' as cfg;
import 'source_request_queue.dart';

export 'data/artist_feed_sources.dart'
    show
        PixivArtistFeedSource,
        XArtistFeedSource,
        buildXMirrorFeedUri,
        extractCookieValue;
export 'data/artist_profile_parser.dart'
    show ArtistPlatform, FollowedArtist, parseArtistProfileUrl;
export 'data/custom_booru_source.dart'
    show CustomSourceConfig, CustomSourcePreset, CustomSourceType;
export 'data/source_session_vault.dart' show SourceSessionSite;
export 'data/pixiv_feed_sources.dart'
    show
        PixivFollowLatestFeedSource,
        PixivRankingFeedSource,
        PixivRankingMode,
        PixivTagSearchFeedSource,
        PixivTopFeedSource,
        parsePixivFollowLatestJson,
        parsePixivRankingJson,
        parsePixivTagSearchJson,
        parsePixivTopJson,
        parsePixivIllustMap,
        pixivMasterUrl;

part 'source_registry.dart';

typedef _SessionChange = ({String cookie, int generation});

/// 发现页的订阅源用户配置。
class SourcesPreferences {
  const SourcesPreferences({
    this.enableHanime = false,
    this.hanimeBookmarks = const [],
    this.enableSakugabooru = false,
    this.sakugabooruTags = '',
    this.enableDanbooru = false,
    this.danbooruTags = '',
    this.blueskyHandles = cfg.blueskyArtistHandles,
    this.deviantArtTags = cfg.deviantArtTags,
    this.customSources = const [],
    this.pluginRuntimes = const [],
    this.followedArtists = const [],
    this.xMirrorHost = '',
    this.xCookie = '',
    this.pixivCookie = '',
    this.enablePixivFollowLatest = false,
    this.enablePixivTop = false,
    this.enablePixivRanking = false,
    this.enablePixivRankingR18 = false,
    this.pixivRankingMode = PixivRankingMode.daily,
  });

  final bool enableHanime;
  final List<String> hanimeBookmarks;
  final bool enableSakugabooru;
  final String sakugabooruTags;
  final bool enableDanbooru;
  final String danbooruTags;
  final List<String> blueskyHandles;
  final List<String> deviantArtTags;
  final List<CustomSourceConfig> customSources;
  final List<PluginRuntime> pluginRuntimes;
  final List<FollowedArtist> followedArtists;
  final String xMirrorHost;
  final String xCookie;
  final String pixivCookie;
  final bool enablePixivFollowLatest;
  final bool enablePixivTop;
  final bool enablePixivRanking;
  final bool enablePixivRankingR18;
  final PixivRankingMode pixivRankingMode;

  bool get hasXSession =>
      extractCookieValue(xCookie, 'auth_token') != null &&
      extractCookieValue(xCookie, 'ct0') != null;

  bool get hasPixivSession =>
      extractCookieValue(pixivCookie, 'phpsessid') != null;

  int get enabledCount =>
      (enableHanime ? 1 : 0) +
      (enableSakugabooru ? 1 : 0) +
      (enableDanbooru ? 1 : 0) +
      (blueskyHandles.isNotEmpty ? 1 : 0) +
      (deviantArtTags.isNotEmpty ? 1 : 0) +
      customSources.where((s) => s.enabled).length +
      pluginRuntimes.where((r) => r.enabled).length +
      followedArtists.where((a) => a.enabled).length +
      (enablePixivFollowLatest && hasPixivSession ? 1 : 0) +
      (enablePixivTop && hasPixivSession ? 1 : 0) +
      (enablePixivRanking && hasPixivSession ? 1 : 0);

  String get summary {
    final enabledArtists = followedArtists.where((a) => a.enabled).length;
    final active = <String>[
      if (enabledArtists > 0) '关注画师($enabledArtists)',
      if (enableHanime) 'Hanime1',
      if (enableSakugabooru) 'Sakugabooru',
      if (enableDanbooru) 'Danbooru',
      if (blueskyHandles.isNotEmpty) 'Bluesky(${blueskyHandles.length})',
      if (deviantArtTags.isNotEmpty) 'DeviantArt(${deviantArtTags.length})',
      if (enablePixivFollowLatest && hasPixivSession) 'Pixiv 关注动态',
      if (enablePixivTop && hasPixivSession) 'Pixiv 热门',
      if (enablePixivRanking && hasPixivSession)
        'Pixiv ${pixivRankingMode.label}${enablePixivRankingR18 ? ' + R-18' : ''}',
      for (final custom in customSources)
        if (custom.enabled) custom.name,
      for (final runtime in pluginRuntimes)
        if (runtime.enabled) runtime.manifest.name,
    ];
    if (active.isEmpty) return '未启用任何在线来源（点击配置视频与图片源）';
    return '已启用：${active.join(' · ')}';
  }

  SourceRegistry get registry => SourceRegistry(this);

  Iterable<BooruRanking> get booruRankings => registry.booruRankings;

  List<BooruRankingFeedSource> buildBooruRankingSources({
    required Set<String> selectedKeys,
    http.Client? client,
  }) =>
      registry.buildBooruRankingSources(
          selectedKeys: selectedKeys, client: client);

  List<FeedSource> buildSources({
    http.Client? client,
    String? tagOverride,
    PixivHttpBridge? pixivBridge,
    Iterable<PixivRankingMode>? rankingModes,
  }) =>
      registry.buildSources(
        client: client,
        tagOverride: tagOverride,
        pixivBridge: pixivBridge,
        rankingModes: rankingModes,
      );

  List<FeedSource> buildTagSearchSources(
    String tagQuery, {
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) =>
      registry.buildTagSearchSources(tagQuery,
          client: client, pixivBridge: pixivBridge);

  List<FeedSource> buildDiscoverTagSources({
    required String tagQuery,
    required String pixivWord,
    Iterable<PixivRankingMode>? rankingModes,
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) =>
      registry.buildDiscoverTagSources(
        tagQuery: tagQuery,
        pixivWord: pixivWord,
        rankingModes: rankingModes,
        client: client,
        pixivBridge: pixivBridge,
      );

  List<FeedSource> buildSelectedOnlineSearchSources(
    String tagQuery, {
    bool Function(FeedSource source)? selectedMatches,
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) =>
      registry.buildSelectedOnlineSearchSources(
        tagQuery,
        selectedMatches: selectedMatches,
        client: client,
        pixivBridge: pixivBridge,
      );

  SourcesPreferences copyWith({
    bool? enableHanime,
    List<String>? hanimeBookmarks,
    bool? enableSakugabooru,
    String? sakugabooruTags,
    bool? enableDanbooru,
    String? danbooruTags,
    List<String>? blueskyHandles,
    List<String>? deviantArtTags,
    List<CustomSourceConfig>? customSources,
    List<PluginRuntime>? pluginRuntimes,
    List<FollowedArtist>? followedArtists,
    String? xMirrorHost,
    String? xCookie,
    String? pixivCookie,
    bool? enablePixivFollowLatest,
    bool? enablePixivTop,
    bool? enablePixivRanking,
    bool? enablePixivRankingR18,
    PixivRankingMode? pixivRankingMode,
  }) {
    return SourcesPreferences(
      enableHanime: enableHanime ?? this.enableHanime,
      hanimeBookmarks: hanimeBookmarks ?? this.hanimeBookmarks,
      enableSakugabooru: enableSakugabooru ?? this.enableSakugabooru,
      sakugabooruTags: sakugabooruTags ?? this.sakugabooruTags,
      enableDanbooru: enableDanbooru ?? this.enableDanbooru,
      danbooruTags: danbooruTags ?? this.danbooruTags,
      blueskyHandles: blueskyHandles ?? this.blueskyHandles,
      deviantArtTags: deviantArtTags ?? this.deviantArtTags,
      customSources: customSources ?? this.customSources,
      pluginRuntimes: pluginRuntimes ?? this.pluginRuntimes,
      followedArtists: followedArtists ?? this.followedArtists,
      xMirrorHost: xMirrorHost ?? this.xMirrorHost,
      xCookie: xCookie ?? this.xCookie,
      pixivCookie: pixivCookie ?? this.pixivCookie,
      enablePixivFollowLatest:
          enablePixivFollowLatest ?? this.enablePixivFollowLatest,
      enablePixivTop: enablePixivTop ?? this.enablePixivTop,
      enablePixivRanking: enablePixivRanking ?? this.enablePixivRanking,
      enablePixivRankingR18:
          enablePixivRankingR18 ?? this.enablePixivRankingR18,
      pixivRankingMode: pixivRankingMode ?? this.pixivRankingMode,
    );
  }

  Map<String, Object?> toJson() => {
        'enableHanime': enableHanime,
        'hanimeBookmarks': hanimeBookmarks,
        'enableSakugabooru': enableSakugabooru,
        'sakugabooruTags': sakugabooruTags,
        'enableDanbooru': enableDanbooru,
        'danbooruTags': danbooruTags,
        'blueskyHandles': blueskyHandles,
        'deviantArtTags': deviantArtTags,
        'customSources': [for (final s in customSources) s.toJson()],
        'followedArtists': [for (final a in followedArtists) a.toJson()],
        'xMirrorHost': xMirrorHost,
        'enablePixivFollowLatest': enablePixivFollowLatest,
        'enablePixivTop': enablePixivTop,
        'enablePixivRanking': enablePixivRanking,
        'enablePixivRankingR18': enablePixivRankingR18,
        'pixivRankingMode': pixivRankingMode.name,
      };

  factory SourcesPreferences.fromJson(Map<String, Object?> json) {
    List<String> stringList(Object? raw, List<String> fallback) {
      if (raw is! List) return fallback;
      return raw
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    final rawCustom = json['customSources'];
    final customSources = rawCustom is List
        ? rawCustom
            .map(CustomSourceConfig.tryFromJson)
            .whereType<CustomSourceConfig>()
            .toList()
        : const <CustomSourceConfig>[];

    final rawArtists = json['followedArtists'];
    final followedArtists = rawArtists is List
        ? rawArtists
            .map(FollowedArtist.tryFromJson)
            .whereType<FollowedArtist>()
            .toList()
        : const <FollowedArtist>[];

    return SourcesPreferences(
      enableHanime: json['enableHanime'] == true,
      hanimeBookmarks: stringList(json['hanimeBookmarks'], const [])
          .where(isHanimeId)
          .toSet()
          .toList(),
      enableSakugabooru: json['enableSakugabooru'] == true,
      sakugabooruTags: (json['sakugabooruTags'] as String? ?? '').trim(),
      enableDanbooru: json['enableDanbooru'] == true,
      danbooruTags: (json['danbooruTags'] as String? ?? '').trim(),
      blueskyHandles:
          stringList(json['blueskyHandles'], cfg.blueskyArtistHandles),
      deviantArtTags: stringList(json['deviantArtTags'], cfg.deviantArtTags),
      customSources: customSources,
      followedArtists: followedArtists,
      xMirrorHost: (json['xMirrorHost'] as String? ?? '').trim(),
      enablePixivFollowLatest: json['enablePixivFollowLatest'] == true,
      enablePixivTop: json['enablePixivTop'] == true,
      enablePixivRanking: json['enablePixivRanking'] == true,
      enablePixivRankingR18: json['enablePixivRankingR18'] == true,
      pixivRankingMode: PixivRankingMode.fromName(json['pixivRankingMode']),
    );
  }
}

/// 持久化管理发现页订阅源配置，变更时通知发现页自动刷新。
class SourcesStore extends ChangeNotifier {
  SourcesStore({
    SourcesPreferences initial = const SourcesPreferences(),
    Future<File> Function()? resolveFile,
    SourceSessionVault sessionVault = const PlatformSourceSessionVault(),
    SourceInstallations? pluginInstallations,
    PluginTransportFactory pluginTransport = PinnedPluginTransport.new,
    bool Function(Iterable<String>)? pluginDetailTagsAllowed,
  })  : _prefs = initial,
        _resolveFile = resolveFile,
        _sessionVault = sessionVault,
        _pluginInstallations = pluginInstallations ?? SourceInstallations(),
        _pluginTransport = pluginTransport,
        _pluginDetailTagsAllowed = pluginDetailTagsAllowed;

  /// 纯内存模式（用于单元测试）。
  SourcesStore.memory({
    SourcesPreferences initial = const SourcesPreferences(),
    SourceInstallations? pluginInstallations,
    PluginTransportFactory pluginTransport = PinnedPluginTransport.new,
    bool Function(Iterable<String>)? pluginDetailTagsAllowed,
  })  : _prefs = initial,
        _resolveFile = null,
        _sessionVault = null,
        _pluginInstallations = pluginInstallations ?? SourceInstallations(),
        _pluginTransport = pluginTransport,
        _pluginDetailTagsAllowed = pluginDetailTagsAllowed;

  static const SourceSessions _emptySessions = (pixivCookie: '', xCookie: '');
  static const _sessionUnavailable = '无法访问设备安全存储。请重试同步或清除会话。';
  static const _preferencesUnavailable = '订阅设置未能写入本机。请重试保存。';
  SourcesPreferences _prefs;
  final Future<File> Function()? _resolveFile;
  final SourceSessionVault? _sessionVault;
  final SourceInstallations _pluginInstallations;
  final PluginTransportFactory _pluginTransport;
  final bool Function(Iterable<String>)? _pluginDetailTagsAllowed;
  final _pluginRuntimes = <String, PluginRuntime>{};
  String? _pluginLoadError;
  Future<void> _pending = Future.value();
  Future<void>? _loading;
  bool _loaded = false;
  bool _disposed = false;
  bool _preferencesReadable = false;
  bool _hasLegacyFields = false;
  SourceSessions _legacySessions = _emptySessions;
  Set<SourceSessionSite>? _diskRevocations;
  final _pendingRevocations = <SourceSessionSite>{};
  final _clearGenerations = <SourceSessionSite, int>{};
  String? _sessionStorageError;
  String? _preferencesStorageError;
  PixivOriginalResolver? _pixivOriginals;

  final requestQueue = SourceRequestQueue();

  Iterable<InstalledSource> get installedPlugins =>
      _pluginInstallations.snapshot.sources.values;
  String? get pluginStorageWarning =>
      _pluginLoadError ?? _pluginInstallations.warning;

  Future<SourceInstallPreview> previewPlugin(List<int> bytes) async {
    final manifest = SourceManifest.fromBytes(bytes);
    await _pluginInstallations.load();
    return _pluginInstallations.preview(manifest);
  }

  Future<SourceInstallPreview> detectPlugin(
    String address,
    PluginCancellation token,
  ) async {
    final manifest = await probeBooruPlugin(address,
        token: token, transport: _pluginTransport);
    token.check();
    await _pluginInstallations.load();
    return _pluginInstallations.preview(manifest);
  }

  Future<void> installPlugin(SourceInstallPreview preview, {bool? enableNew}) =>
      _modifyPlugins(
          () => _pluginInstallations.install(preview, enableNew: enableNew));

  Future<void> enablePlugin(String id, bool enabled) =>
      _modifyPlugins(() => _pluginInstallations.setEnabled(id, enabled));

  Future<void> rollbackPlugin(String id) =>
      _modifyPlugins(() => _pluginInstallations.rollback(id));

  Future<void> uninstallPlugin(String id) =>
      _modifyPlugins(() => _pluginInstallations.uninstall(id));

  Future<void> _modifyPlugins(Future<void> Function() modify) =>
      _enqueue(() async {
        await modify();
        _pluginLoadError = null;
        _syncPlugins();
        if (!_disposed) _replacePreferences(_prefs);
      });

  void _syncPlugins() {
    final snapshot = _pluginInstallations.snapshot.sources;
    for (final id in _pluginRuntimes.keys.toList()) {
      final entry = snapshot[id];
      final runtime = _pluginRuntimes[id]!;
      if (entry == null ||
          !entry.enabled ||
          entry.current.canonical != runtime.manifest.canonical) {
        _pluginRuntimes.remove(id)!.dispose();
      }
    }
    for (final entry in snapshot.values) {
      if (entry.enabled) {
        _pluginRuntimes.putIfAbsent(
          entry.current.id,
          () => PluginRuntime(
            entry.current,
            requestQueue,
            _pluginTransport,
            detailTagsAllowed: _pluginDetailTagsAllowed,
          ),
        );
      }
    }
  }

  SourcesPreferences get prefs => _prefs;
  bool get loaded => _loaded;
  String? get sessionStorageError => _sessionStorageError;
  String? get preferencesStorageError => _preferencesStorageError;
  int sessionClearGeneration(SourceSessionSite site) =>
      _clearGenerations[site] ?? 0;

  Future<String?> resolvePixivOriginal(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    final cookie = _prefs.pixivCookie.trim();
    if (cookie.isEmpty) return null;
    final resolver = _pixivOriginals ??= PixivOriginalResolver();
    final result = await resolver.resolve(item,
        cookie: cookie,
        stillNeeded: stillNeeded,
        refresh: refresh,
        foreground: foreground);
    return identical(_pixivOriginals, resolver) ? result : null;
  }

  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    final cookie = _prefs.pixivCookie.trim();
    if (cookie.isEmpty) return null;
    final resolver = _pixivOriginals ??= PixivOriginalResolver();
    final result = await resolver.resolvePages(
      item,
      cookie: cookie,
      stillNeeded: stillNeeded,
      refresh: refresh,
      foreground: foreground,
    );
    return stillNeeded() && identical(_pixivOriginals, resolver)
        ? result
        : null;
  }

  void _replacePreferences(SourcesPreferences next) {
    if (_prefs.pixivCookie.trim() != next.pixivCookie.trim()) {
      _pixivOriginals?.dispose();
      _pixivOriginals = null;
    }
    _syncPlugins();
    _prefs = next.copyWith(
      pluginRuntimes: List<PluginRuntime>.unmodifiable(_pluginRuntimes.values),
    );
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final runtime in _pluginRuntimes.values) {
      runtime.dispose();
    }
    _pluginRuntimes.clear();
    _pixivOriginals?.dispose();
    _pixivOriginals = null;
    super.dispose();
  }

  Future<void> load() => _loading ??= _enqueue(_load).whenComplete(() {
        if (_resolveFile != null && !_preferencesReadable) _loading = null;
      });

  Future<void> _load() async {
    try {
      await _pluginInstallations.load();
      _pluginLoadError = null;
      _syncPlugins();
    } on Exception {
      _pluginLoadError = _pluginInstallations.warning ?? '无法读取本地插件索引。';
    }
    final resolver = _resolveFile;
    var next = _prefs;
    try {
      if (resolver == null) return;
      final file = await resolver();
      var json = next.toJson();
      try {
        if (await file.exists()) {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is! Map<String, Object?>) {
            throw const FormatException('Invalid source preferences.');
          }
          _hasLegacyFields = decoded.containsKey('pixivCookie') ||
              decoded.containsKey('xCookie');
          _legacySessions = (
            pixivCookie: _readLegacyCookie(decoded.remove('pixivCookie')),
            xCookie: _readLegacyCookie(decoded.remove('xCookie')),
          );
          json = decoded;
          next = SourcesPreferences.fromJson(json);
        }
        _preferencesReadable = true;
      } catch (_) {
        // 仍可从系统存储恢复会话。
      }
      next = await _syncSessions(file, json, next, const {}, writePrefs: false);
    } catch (_) {
      _sessionStorageError = _sessionUnavailable;
    } finally {
      _loaded = true;
      if (resolver != null || installedPlugins.isNotEmpty) {
        _replacePreferences(next);
      }
    }
  }

  static String _readLegacyCookie(Object? value) =>
      value is String ? value.trim() : '';

  /// Merges numeric watch IDs only; never enables the source or writes the
  /// session vault. Ordinary source validation still runs on display.
  Future<void> mergeHanimeBookmarkIds(Iterable<String> incoming) async {
    final ids = incoming.where(isHanimeId).toSet();
    if (ids.isEmpty) return;
    await load();
    return _enqueue(() async {
      final previous = _prefs;
      final merged = {...previous.hanimeBookmarks, ...ids};
      if (merged.length == previous.hanimeBookmarks.length) return;
      final next = previous.copyWith(hanimeBookmarks: merged.toList());
      final resolver = _resolveFile;
      if (resolver != null) {
        if (!_preferencesReadable || _hasLegacyFields) {
          throw const FileSystemException('无法安全更新订阅设置');
        }
        await _writeJson(await resolver(), next.toJson());
      }
      _replacePreferences(next);
    });
  }

  Future<void> toggleHanimeBookmark(FeedItem item) async {
    final id = hanimeVideoId(Uri.tryParse(item.pageUrl));
    if (item.source != SourceId.hanime ||
        id == null ||
        item.id != 'hanime:$id' ||
        !eligibleHanimeTags(item.tags)) {
      return;
    }
    await load();
    return _enqueue(() async {
      if (!_prefs.enableHanime) return;
      final ids = [..._prefs.hanimeBookmarks];
      if (!ids.remove(id)) ids.insert(0, id);
      await _persistUpdate({'hanimeBookmarks': ids}, const {});
    });
  }

  Future<void> update(SourcesPreferences next) => _update(next);

  Future<void> clearSession(
    SourceSessionSite site, {
    SourcesPreferences? preferences,
  }) {
    final next = preferences ?? _prefs;
    return _update(
      switch (site) {
        SourceSessionSite.pixiv => next.copyWith(pixivCookie: ''),
        SourceSessionSite.x => next.copyWith(xCookie: ''),
      },
      clears: {site},
    );
  }

  /// Invalidate the mirrored browser sessions together, without changing
  /// the remaining subscription preferences.
  Future<void> clearAllSessions() => _update(
        _prefs.copyWith(pixivCookie: '', xCookie: ''),
        clears: SourceSessionSite.values.toSet(),
      );

  Future<void> _update(
    SourcesPreferences next, {
    Set<SourceSessionSite> clears = const {},
  }) async {
    final previous = _prefs;
    final cookies = <SourceSessionSite, String>{
      if (next.pixivCookie != previous.pixivCookie ||
          clears.contains(SourceSessionSite.pixiv))
        SourceSessionSite.pixiv: next.pixivCookie,
      if (next.xCookie != previous.xCookie ||
          clears.contains(SourceSessionSite.x))
        SourceSessionSite.x: next.xCookie,
    };
    for (final entry in cookies.entries) {
      if (entry.value.isEmpty) {
        _clearGenerations[entry.key] = sessionClearGeneration(entry.key) + 1;
        if (_resolveFile != null) _pendingRevocations.add(entry.key);
      }
    }
    if (_resolveFile == null) {
      _replacePreferences(next);
      return;
    }
    final previousJson = previous.toJson();
    final changes = <String, Object?>{
      for (final entry in next.toJson().entries)
        if (jsonEncode(previousJson[entry.key]) != jsonEncode(entry.value))
          entry.key: entry.value,
    };
    final sessionChanges = <SourceSessionSite, _SessionChange>{
      for (final entry in cookies.entries)
        entry.key: (
          cookie: entry.value,
          generation: sessionClearGeneration(entry.key),
        ),
    };
    load();
    return _enqueue(() => _persistUpdate(changes, sessionChanges));
  }

  Future<void> _persistUpdate(
    Map<String, Object?> changes,
    Map<SourceSessionSite, _SessionChange> cookies,
  ) async {
    final json = {..._prefs.toJson(), ...changes};
    var merged = SourcesPreferences.fromJson(json).copyWith(
      pixivCookie: _prefs.pixivCookie,
      xCookie: _prefs.xCookie,
    );
    final resolver = _resolveFile;
    if (resolver == null) {
      _replacePreferences(merged);
      return;
    }
    _pendingRevocations.addAll([
      for (final entry in cookies.entries)
        if (entry.value.cookie.isEmpty) entry.key,
    ]);
    try {
      merged = await _syncSessions(
        await resolver(),
        json,
        merged,
        cookies,
        writePrefs: true,
      );
    } catch (_) {
      _sessionStorageError = _sessionUnavailable;
      _preferencesStorageError = _preferencesUnavailable;
      merged = _applySessions(merged, _withoutRevoked(_sessionsOf(merged)));
    }
    _replacePreferences(merged);
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final queued = _pending.then((_) => operation());
    _pending = queued.catchError((Object _) {});
    return queued;
  }

  Future<SourcesPreferences> _syncSessions(
    File file,
    Map<String, Object?> json,
    SourcesPreferences next,
    Map<SourceSessionSite, _SessionChange> changes, {
    required bool writePrefs,
  }) async {
    final vault = _sessionVault!;
    final revocations =
        File(p.join(file.parent.path, 'sources_session_revocations.json'));
    final pendingRevocations = {..._pendingRevocations};
    var sessions = _sessionsOf(next);
    var preferencesWritten = false;
    try {
      // A cleared session stays hidden across restarts until native storage
      // and any remaining legacy preferences have both been updated.
      _diskRevocations ??= await _readRevocations(revocations);
      if (!_diskRevocations!.containsAll(pendingRevocations)) {
        final revoked = {..._diskRevocations!, ...pendingRevocations};
        try {
          await _writeJson(
              revocations, revoked.map((site) => site.name).toList());
          _diskRevocations = revoked;
        } on FileSystemException {
          // Secure storage may still be able to erase the session directly.
        }
      }
      final stored = await vault.read();
      final current = _withoutRevoked(stored ?? _legacySessions);
      if (stored != null) sessions = current;
      String? requestedCookie(SourceSessionSite site) {
        final change = changes[site];
        return change?.generation == sessionClearGeneration(site)
            ? change?.cookie
            : null;
      }

      final desired = (
        pixivCookie:
            requestedCookie(SourceSessionSite.pixiv) ?? current.pixivCookie,
        xCookie: requestedCookie(SourceSessionSite.x) ?? current.xCookie,
      );
      if (desired != (stored ?? _emptySessions)) {
        await vault.write(desired);
      }
      sessions = desired;
      // The legacy file is replaced only after secure storage accepts the
      // migrated credentials.
      if (_hasLegacyFields && _preferencesReadable) {
        await _writeJson(file, json);
        preferencesWritten = true;
        _hasLegacyFields = false;
        _legacySessions = _emptySessions;
      }
      if (_diskRevocations!.isNotEmpty && _preferencesReadable) {
        await revocations.delete();
        _diskRevocations = {};
      }
      _pendingRevocations.removeAll(pendingRevocations);
      _sessionStorageError = _diskRevocations!.isEmpty && !_hasLegacyFields
          ? null
          : _sessionUnavailable;
    } catch (_) {
      _sessionStorageError = _sessionUnavailable;
      sessions =
          _diskRevocations == null ? _emptySessions : _withoutRevoked(sessions);
    }
    if (writePrefs) {
      if (!preferencesWritten && !_hasLegacyFields && _preferencesReadable) {
        try {
          await _writeJson(file, json);
          preferencesWritten = true;
        } catch (_) {
          // 内存中的订阅设置仍可使用。
        }
      }
      _preferencesStorageError =
          preferencesWritten ? null : _preferencesUnavailable;
    }
    return _applySessions(next, _withoutRevoked(sessions));
  }

  SourceSessions _withoutRevoked(SourceSessions sessions) => (
        pixivCookie:
            _isRevoked(SourceSessionSite.pixiv) ? '' : sessions.pixivCookie,
        xCookie: _isRevoked(SourceSessionSite.x) ? '' : sessions.xCookie,
      );

  bool _isRevoked(SourceSessionSite site) =>
      _pendingRevocations.contains(site) ||
      (_diskRevocations?.contains(site) ?? false);

  static SourceSessions _sessionsOf(SourcesPreferences prefs) =>
      (pixivCookie: prefs.pixivCookie, xCookie: prefs.xCookie);

  static SourcesPreferences _applySessions(
    SourcesPreferences prefs,
    SourceSessions sessions,
  ) =>
      prefs.copyWith(
          pixivCookie: sessions.pixivCookie, xCookie: sessions.xCookie);

  static Future<Set<SourceSessionSite>> _readRevocations(File file) async {
    if (!await file.exists()) return {};
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      throw const FormatException('Invalid session revocations.');
    }
    return SourceSessionSite.values
        .where((site) => decoded.contains(site.name))
        .toSet();
  }

  static Future<void> _writeJson(File file, Object json) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString(jsonEncode(json), flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

SourcesStore createDefaultSourcesStore({
  bool Function(Iterable<String>)? pluginDetailTagsAllowed,
}) {
  return SourcesStore(
    pluginDetailTagsAllowed: pluginDetailTagsAllowed,
    pluginInstallations: SourceInstallations(directory: () async {
      final root = await getApplicationSupportDirectory();
      return Directory(p.join(root.path, 'source_plugins'));
    }),
    resolveFile: () async {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'sources_prefs.json'));
    },
  );
}

/// 把内置浏览器读到的 Pixiv Cookie 写入配置。
///
/// 第一次从「未登录」变为「已登录」时，自动开启关注动态 / 热门 / 今日榜，
/// 这样用户在内置网页登录完回到发现页就能直接看到内容。
/// 返回 Cookie 是否真的发生了变化。
Future<bool> applyPixivCookie(
  SourcesStore store,
  String cookieHeader, {
  int? expectedClearGeneration,
}) async {
  final header = cookieHeader.trim();
  if (extractCookieValue(header, 'phpsessid') == null) return false;
  await store.load();
  if (expectedClearGeneration != null &&
      expectedClearGeneration !=
          store.sessionClearGeneration(SourceSessionSite.pixiv)) {
    return false;
  }
  final before = store.prefs;
  if (before.pixivCookie == header) return false;

  var next = before.copyWith(pixivCookie: header);
  if (!before.hasPixivSession) {
    next = next.copyWith(
      enablePixivFollowLatest: true,
      enablePixivTop: true,
      enablePixivRanking: true,
    );
  }
  await store.update(next);
  return store.prefs.pixivCookie == header;
}

/// 把内置浏览器读到的 X Cookie 写入配置。返回 Cookie 是否真的发生了变化。
Future<bool> applyXCookie(
  SourcesStore store,
  String cookieHeader, {
  int? expectedClearGeneration,
}) async {
  final header = cookieHeader.trim();
  if (extractCookieValue(header, 'auth_token') == null ||
      extractCookieValue(header, 'ct0') == null) {
    return false;
  }
  await store.load();
  if (expectedClearGeneration != null &&
      expectedClearGeneration !=
          store.sessionClearGeneration(SourceSessionSite.x)) {
    return false;
  }
  if (store.prefs.xCookie == header) return false;
  await store.update(store.prefs.copyWith(xCookie: header));
  return store.prefs.xCookie == header;
}
