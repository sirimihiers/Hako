import '../saved/data/saved_database.dart';
import 'data/booru_rankings.dart';
import 'data/custom_booru_source.dart'
    show CustomBooruFeedSource, CustomSourceConfig, normalizeCustomSourceHost;
import 'data/danbooru_source.dart';
import 'data/deviantart_source.dart';
import 'data/feed_source.dart';
import 'data/hanime_source.dart';
import 'data/plugins/contracts/source_contract.dart';
import 'data/plugins/manifest/source_manifest.dart';
import 'data/plugins/plugin_feed_source.dart';
import 'data/sakugabooru_source.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';
import 'sources_store.dart';

/// 来源选项的逻辑分类，用于区分共享 [SourceId.custom] 与同平台下的各个独立频道/订阅。
enum DiscoverSourceKind {
  builtIn,
  deviantArtTag,
  pixivFollowLatest,
  pixivTop,
  pixivRanking,
  pixivTagSearch,
  pixivArtist,
  xArtist,
  pixiv,
  x,
  customSite,
  booruArtist,
  plugin,
  customFallback,
}

/// 发现页与筛选页共用的单个可选来源/频道模型。
class DiscoverSourceOption {
  const DiscoverSourceOption({
    required this.key,
    required this.label,
    required this.kind,
    this.sourceId,
    this.host,
    this.subtitle,
    this.matchLabels = const {},
    this.matchConfigIds = const {},
    this.booruRanking,
    this.supportsRemoteTagSearch = false,
  });

  factory DiscoverSourceOption.forBooruRanking(BooruRanking ranking) {
    return DiscoverSourceOption(
      key: ranking.key,
      label: ranking.label,
      kind: ranking.sourceId == SourceId.custom
          ? DiscoverSourceKind.customSite
          : DiscoverSourceKind.builtIn,
      sourceId: ranking.sourceId,
      host: ranking.host,
      subtitle: ranking.mode.label,
      booruRanking: ranking,
    );
  }

  factory DiscoverSourceOption.builtIn(SourceId id, {String? subtitle}) {
    assert(id != SourceId.custom);
    return DiscoverSourceOption(
      key: id.name,
      label: id.label,
      kind: DiscoverSourceKind.builtIn,
      sourceId: id,
      subtitle: subtitle,
      matchLabels: {id.label.toLowerCase()},
    );
  }

  factory DiscoverSourceOption.deviantArtTag(String tag) {
    final clean = tag.trim();
    return DiscoverSourceOption(
      key: 'deviantart:$clean',
      label: 'DeviantArt · #$clean',
      kind: DiscoverSourceKind.deviantArtTag,
      sourceId: SourceId.deviantArt,
      subtitle: 'DeviantArt 标签源',
      matchLabels: {clean.toLowerCase()},
    );
  }

  factory DiscoverSourceOption.pixivFollowLatest() {
    return const DiscoverSourceOption(
      key: 'pixiv:follow_latest',
      label: 'Pixiv 关注动态',
      kind: DiscoverSourceKind.pixivFollowLatest,
      sourceId: SourceId.custom,
      matchLabels: {'pixiv 关注'},
    );
  }

  factory DiscoverSourceOption.pixivTop() {
    return const DiscoverSourceOption(
      key: 'pixiv:top',
      label: 'Pixiv 热门推荐',
      kind: DiscoverSourceKind.pixivTop,
      sourceId: SourceId.custom,
      matchLabels: {'pixiv 热门'},
    );
  }

  factory DiscoverSourceOption.pixivRanking({
    PixivRankingMode mode = PixivRankingMode.daily,
    bool includeR18 = false,
    String? sourceKey,
  }) {
    final resolvedKey =
        sourceKey ?? 'pixiv:ranking:${mode.name}:${includeR18 ? 'r18' : 'sfw'}';
    final r18Suffix = includeR18 ? ' · 含 R-18' : '';
    return DiscoverSourceOption(
      key: resolvedKey,
      label: 'Pixiv 排行榜',
      kind: DiscoverSourceKind.pixivRanking,
      sourceId: SourceId.custom,
      subtitle: '${mode.label}$r18Suffix',
      matchLabels: const {'pixiv 榜单'},
    );
  }

  factory DiscoverSourceOption.pixivTagSearch() {
    return const DiscoverSourceOption(
      key: 'pixiv:tag_search',
      label: 'Pixiv 标签搜索',
      kind: DiscoverSourceKind.pixivTagSearch,
      sourceId: SourceId.custom,
      subtitle: '全站标签检索',
      matchLabels: {'pixiv 标签'},
    );
  }

  factory DiscoverSourceOption.pixivArtist(FollowedArtist artist) {
    return DiscoverSourceOption(
      key: 'pixiv:artist:${artist.id}',
      label: 'Pixiv · ${artist.name}',
      kind: DiscoverSourceKind.pixivArtist,
      sourceId: SourceId.custom,
      subtitle: 'UID ${artist.identifier}',
      matchLabels: {artist.name.trim().toLowerCase()},
      matchConfigIds: {artist.id},
    );
  }

  factory DiscoverSourceOption.xArtist(FollowedArtist artist) {
    return DiscoverSourceOption(
      key: 'x:artist:${artist.id}',
      label: 'X · ${artist.name}',
      kind: DiscoverSourceKind.xArtist,
      sourceId: SourceId.custom,
      subtitle: '@${artist.identifier}',
      matchLabels: {
        artist.name.trim().toLowerCase(),
        '@${artist.identifier.trim().toLowerCase()}',
        artist.identifier.trim().toLowerCase(),
      },
      matchConfigIds: {artist.id},
    );
  }

  factory DiscoverSourceOption.booruArtist(FollowedArtist artist) {
    final host = _bareHost(normalizeCustomSourceHost(artist.host));
    return DiscoverSourceOption(
      key: 'custom:${artist.id}',
      label: artist.name,
      kind: DiscoverSourceKind.booruArtist,
      sourceId: SourceId.custom,
      host: host.isEmpty ? null : host,
      subtitle: '${artist.platform.label} · ${artist.identifier}',
      matchLabels: {artist.name.trim().toLowerCase()},
      matchConfigIds: {artist.id},
    );
  }

  /// 本地已保存或通用兜底用的 Pixiv 归类选项。
  factory DiscoverSourceOption.pixiv({String? subtitle}) {
    return DiscoverSourceOption(
      key: 'pixiv',
      label: 'Pixiv',
      kind: DiscoverSourceKind.pixiv,
      sourceId: SourceId.custom,
      subtitle: subtitle,
      matchLabels: const {'pixiv'},
    );
  }

  /// 本地已保存或通用兜底用的 X 归类选项。
  factory DiscoverSourceOption.x({String? subtitle}) {
    return DiscoverSourceOption(
      key: 'x',
      label: 'X',
      kind: DiscoverSourceKind.x,
      sourceId: SourceId.custom,
      subtitle: subtitle,
      matchLabels: const {'x'},
    );
  }

  /// 按启用态本地插件频道生成一等公民来源选项。
  factory DiscoverSourceOption.fromPluginChannel(
    PluginRuntime runtime,
    SourceChannel channel,
  ) {
    final descriptor = runtime.manifest.descriptor;
    final label = descriptor.channels.length == 1
        ? runtime.manifest.name
        : '${runtime.manifest.name} · ${channel.id}';
    final host = _bareHost(runtime.siteKey);
    final capabilities = runtime.capabilitiesFor(channel);
    return DiscoverSourceOption(
      key: descriptor.channelKey(pluginSubscriptionId, channel.id),
      label: label,
      kind: DiscoverSourceKind.plugin,
      sourceId: SourceId.custom,
      host: host.isEmpty ? null : host,
      subtitle: host.isEmpty ? null : host,
      matchLabels: {
        if (label.trim().isNotEmpty) label.trim().toLowerCase(),
      },
      matchConfigIds: {descriptor.pluginId},
      supportsRemoteTagSearch: capabilities.supportsRemoteTagSearch,
    );
  }

  /// 按真实订阅配置 [CustomSourceConfig] 生成独立选项，复用 `custom:<id>` 身份，
  /// 确保同域名不同标签/配置不会被合并。
  factory DiscoverSourceOption.fromCustomConfig(
    CustomSourceConfig config, {
    String? subtitle,
  }) {
    final host = _bareHost(normalizeCustomSourceHost(config.host));
    final configId = config.id.trim();
    final label = config.name.trim().isNotEmpty ? config.name.trim() : host;
    final tagHint = config.tags.trim();
    final computedSubtitle = subtitle ??
        (tagHint.isNotEmpty
            ? (host.isNotEmpty ? '$host · $tagHint' : tagHint)
            : (host.isNotEmpty ? host : null));
    final key = configId.isNotEmpty
        ? 'custom:$configId'
        : (host.isNotEmpty
            ? 'custom_host:$host'
            : 'custom_label:${label.toLowerCase()}');
    return DiscoverSourceOption(
      key: key,
      label: label,
      kind: DiscoverSourceKind.customSite,
      sourceId: SourceId.custom,
      host: host.isEmpty ? null : host,
      subtitle: computedSubtitle,
      matchLabels: {
        if (label.isNotEmpty) label.toLowerCase(),
        if (_knownCustomSiteLabel(host) != null)
          _knownCustomSiteLabel(host)!.toLowerCase(),
      },
      matchConfigIds: {if (configId.isNotEmpty) configId},
    );
  }

  /// 本地已保存记录按站点域名归类用的自定义站选项。
  factory DiscoverSourceOption.customHost({
    required String host,
    required String label,
    String? subtitle,
  }) {
    final bare = _bareHost(host);
    return DiscoverSourceOption(
      key: 'custom_host:$bare',
      label: label,
      kind: DiscoverSourceKind.customSite,
      sourceId: SourceId.custom,
      host: bare.isEmpty ? null : bare,
      subtitle: subtitle ?? (bare.isEmpty ? null : bare),
      matchLabels: {label.toLowerCase()},
    );
  }

  final String key;
  final String label;
  final DiscoverSourceKind kind;
  final SourceId? sourceId;
  final String? host;
  final String? subtitle;
  final Set<String> matchLabels;
  final Set<String> matchConfigIds;
  final BooruRanking? booruRanking;
  final bool supportsRemoteTagSearch;

  /// 是否是支持将用户搜索标签直接发送到远端标签检索接口的来源。
  bool get isRemoteTagSearchChannel =>
      booruRanking == null &&
      switch (kind) {
        DiscoverSourceKind.pixivTagSearch ||
        DiscoverSourceKind.customSite ||
        DiscoverSourceKind.booruArtist =>
          true,
        DiscoverSourceKind.plugin => supportsRemoteTagSearch,
        DiscoverSourceKind.builtIn =>
          sourceId?.supportsBuiltInTagSearch ?? false,
        _ => false,
      };

  DiscoverSourceOption merge(DiscoverSourceOption other) {
    if (key != other.key) return this;
    return DiscoverSourceOption(
      key: key,
      label: label.isNotEmpty ? label : other.label,
      kind: kind,
      sourceId: sourceId ?? other.sourceId,
      host: host ?? other.host,
      subtitle: subtitle ?? other.subtitle,
      matchLabels: {...matchLabels, ...other.matchLabels},
      matchConfigIds: {...matchConfigIds, ...other.matchConfigIds},
      booruRanking: booruRanking ?? other.booruRanking,
      supportsRemoteTagSearch:
          supportsRemoteTagSearch || other.supportsRemoteTagSearch,
    );
  }

  String get selectionLabel =>
      kind == DiscoverSourceKind.pixivRanking && subtitle != null
          ? 'Pixiv ${subtitle!}'
          : label;

  /// 最新与榜单为同一订阅的不同模式；操作一个站点不清空其他来源。
  void toggleIn(Set<DiscoverSourceOption> draft) {
    if (draft.remove(this)) return;
    final parent = booruRanking?.parentKey ?? key;
    draft.removeWhere(
        (old) => (old.booruRanking?.parentKey ?? old.key) == parent);
    draft.add(this);
  }

  bool matchesFeedSource(FeedSource source) {
    if (booruRanking != null || source is BooruRankingFeedSource) {
      return key == source.key;
    }
    switch (kind) {
      case DiscoverSourceKind.builtIn:
        return source.id == sourceId && source is! DeviantArtFeedSource;
      case DiscoverSourceKind.deviantArtTag:
        return source.key == key;
      case DiscoverSourceKind.pixivFollowLatest:
        return source is PixivFollowLatestFeedSource ||
            source.key == 'pixiv:follow_latest';
      case DiscoverSourceKind.pixivTop:
        return source is PixivTopFeedSource || source.key == 'pixiv:top';
      case DiscoverSourceKind.pixivRanking:
        return (source is PixivRankingFeedSource ||
                source.key.startsWith('pixiv:ranking:')) &&
            source.key == key;
      case DiscoverSourceKind.pixivTagSearch:
        return source is PixivTagSearchFeedSource ||
            source.key == 'pixiv:tag_search' ||
            source.key.startsWith('pixiv:tag_search:');
      case DiscoverSourceKind.pixivArtist:
      case DiscoverSourceKind.xArtist:
      case DiscoverSourceKind.booruArtist:
        return source.key == key;
      case DiscoverSourceKind.pixiv:
        return _isPixivFeedSource(source);
      case DiscoverSourceKind.x:
        return _isXFeedSource(source);
      case DiscoverSourceKind.customSite:
        if (source is CustomBooruFeedSource) {
          final cfg = source.config;
          if (matchConfigIds.isNotEmpty) {
            return matchConfigIds.contains(cfg.id.trim()) || source.key == key;
          }
          final sourceHost = _bareHost(normalizeCustomSourceHost(cfg.host));
          if (host != null && sourceHost.isNotEmpty) {
            return sourceHost == host;
          }
          final nameLower = cfg.name.trim().toLowerCase();
          return nameLower.isNotEmpty && matchLabels.contains(nameLower);
        }
        return source.key == key;
      case DiscoverSourceKind.plugin:
        return source.key == key;
      case DiscoverSourceKind.customFallback:
        return source.id == SourceId.custom &&
            !_isPixivFeedSource(source) &&
            !_isXFeedSource(source) &&
            source is! CustomBooruFeedSource &&
            source is! PluginFeedSource;
    }
  }

  bool matchesFeedItem(FeedItem item) {
    // 同一作品可能出现在多个榜单；仅来源 key 能证明归属。
    if (booruRanking != null) return false;
    switch (kind) {
      case DiscoverSourceKind.builtIn:
        return item.source == sourceId;
      case DiscoverSourceKind.deviantArtTag:
        if (item.source != SourceId.deviantArt) return false;
        return item.tags
            .any((t) => matchLabels.contains(t.trim().toLowerCase()));
      case DiscoverSourceKind.pixivFollowLatest:
        return item.source == SourceId.custom &&
            _isPixivFeedItem(item) &&
            _pixivLabel(item) == 'pixiv 关注';
      case DiscoverSourceKind.pixivTop:
        return item.source == SourceId.custom &&
            _isPixivFeedItem(item) &&
            _pixivLabel(item) == 'pixiv 热门';
      case DiscoverSourceKind.pixivRanking:
        return item.source == SourceId.custom &&
            _isPixivFeedItem(item) &&
            _pixivLabel(item) == 'pixiv 榜单';
      case DiscoverSourceKind.pixivTagSearch:
        return item.source == SourceId.custom &&
            _isPixivFeedItem(item) &&
            _pixivLabel(item) == 'pixiv 标签';
      case DiscoverSourceKind.pixivArtist:
        return item.source == SourceId.custom &&
            _isPixivFeedItem(item) &&
            _pixivLabel(item) == 'pixiv' &&
            matchLabels.contains(item.authorName.trim().toLowerCase());
      case DiscoverSourceKind.xArtist:
        if (item.source != SourceId.custom || !_isXFeedItem(item)) return false;
        final label = (item.sourceLabelOverride ?? '').trim().toLowerCase();
        return matchLabels.any(
          (m) => label == 'x · $m' || label == 'x·$m' || label == m,
        );
      case DiscoverSourceKind.booruArtist:
        if (item.source != SourceId.custom) return false;
        final configId = _extractCustomConfigId(item.id);
        return configId != null && matchConfigIds.contains(configId);
      case DiscoverSourceKind.pixiv:
        return item.source == SourceId.custom && _isPixivFeedItem(item);
      case DiscoverSourceKind.x:
        return item.source == SourceId.custom && _isXFeedItem(item);
      case DiscoverSourceKind.customSite:
        if (item.source != SourceId.custom) return false;
        if (_isPixivFeedItem(item) || _isXFeedItem(item) || item.isPluginWork) {
          return false;
        }

        final configId = _extractCustomConfigId(item.id);
        if (configId != null && matchConfigIds.isNotEmpty) {
          return matchConfigIds.contains(configId);
        }

        final pageHost = _bareHost(_hostOfUrl(item.pageUrl));
        final optionHost = host == null ? '' : _bareHost(host!);
        if (optionHost.isNotEmpty && pageHost.isNotEmpty) {
          return pageHost == optionHost;
        }

        final overrideLower =
            (item.sourceLabelOverride ?? '').trim().toLowerCase();
        return overrideLower.isNotEmpty && matchLabels.contains(overrideLower);
      case DiscoverSourceKind.plugin:
        if (item.source != SourceId.custom || !item.isPluginWork) return false;
        final pluginId = _extractPluginId(item.id);
        if (pluginId == null || !matchConfigIds.contains(pluginId)) {
          return false;
        }
        final overrideLower =
            (item.sourceLabelOverride ?? '').trim().toLowerCase();
        if (overrideLower.isNotEmpty && matchLabels.isNotEmpty) {
          return matchLabels.contains(overrideLower);
        }
        return true;
      case DiscoverSourceKind.customFallback:
        return item.source == SourceId.custom &&
            !_isPixivFeedItem(item) &&
            !_isXFeedItem(item) &&
            !item.isPluginWork;
    }
  }

  bool matchesSavedItem(SavedItem item) {
    if (booruRanking != null) return false;
    switch (kind) {
      case DiscoverSourceKind.builtIn:
        return item.source == sourceId?.name;
      case DiscoverSourceKind.pixiv:
      case DiscoverSourceKind.pixivFollowLatest:
      case DiscoverSourceKind.pixivTop:
      case DiscoverSourceKind.pixivRanking:
      case DiscoverSourceKind.pixivTagSearch:
      case DiscoverSourceKind.pixivArtist:
        return item.source == SourceId.custom.name &&
            _isPixivHost(_hostOfUrl(item.pageUrl));
      case DiscoverSourceKind.x:
      case DiscoverSourceKind.xArtist:
        return item.source == SourceId.custom.name &&
            _isXHost(_hostOfUrl(item.pageUrl));
      case DiscoverSourceKind.deviantArtTag:
        return item.source == SourceId.deviantArt.name;
      case DiscoverSourceKind.customSite:
      case DiscoverSourceKind.booruArtist:
      case DiscoverSourceKind.plugin:
        if (item.source != SourceId.custom.name) return false;
        final pageHost = _bareHost(_hostOfUrl(item.pageUrl));
        if (_isPixivHost(pageHost) || _isXHost(pageHost)) return false;
        final optionHost = host == null ? '' : _bareHost(host!);
        return optionHost.isNotEmpty && pageHost == optionHost;
      case DiscoverSourceKind.customFallback:
        if (item.source != SourceId.custom.name) return false;
        final pageHost = _bareHost(_hostOfUrl(item.pageUrl));
        return pageHost.isEmpty ||
            (!_isPixivHost(pageHost) && !_isXHost(pageHost));
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoverSourceOption && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Booru 与 Hanime1 的远端检索可以解析别名和服务端元标签。
/// Pixiv 的搜索结果仍需用作品的实际标签校验。
bool trustsRemoteTagSearch(FeedSource source, {required String tagQuery}) {
  if (tagQuery.trim().isEmpty) return false;
  if (!source.capabilities.trustsRemoteTagAliases) return false;
  if (source is HanimeFeedSource) return source.query.trim().isNotEmpty;
  if (source is DanbooruFeedSource) return source.tags.trim().isNotEmpty;
  if (source is SakugabooruFeedSource) return source.tags.trim().isNotEmpty;
  if (source is CustomBooruFeedSource) return source.tags.trim().isNotEmpty;
  return true;
}

/// 收集「发现页」实际启用或当前可用的细粒度频道/来源列表。
List<DiscoverSourceOption> collectDiscoverSourceOptions({
  SourcesPreferences? prefs,
  bool includeBooruRankings = false,
  List<FeedSource> activeSources = const [],
  List<FeedItem> loadedItems = const [],
}) {
  final map = <String, DiscoverSourceOption>{};
  void put(DiscoverSourceOption option) {
    final existing = map[option.key];
    map[option.key] = existing == null ? option : existing.merge(option);
  }

  if (prefs != null) {
    if (prefs.hasPixivSession) {
      put(DiscoverSourceOption.pixivTagSearch());
      if (prefs.enablePixivFollowLatest) {
        put(DiscoverSourceOption.pixivFollowLatest());
      }
      if (prefs.enablePixivTop) {
        put(DiscoverSourceOption.pixivTop());
      }
      if (prefs.enablePixivRanking) {
        for (final mode in PixivRankingMode.values) {
          put(DiscoverSourceOption.pixivRanking(
            mode: mode,
            includeR18: prefs.enablePixivRankingR18,
          ));
        }
      }
    }

    if (prefs.enableHanime) {
      put(DiscoverSourceOption.builtIn(SourceId.hanime));
      if (prefs.hanimeBookmarks.isNotEmpty) {
        put(DiscoverSourceOption.builtIn(SourceId.hanimeBookmarks));
      }
    }
    if (prefs.enableDanbooru) {
      put(
        DiscoverSourceOption.builtIn(
          SourceId.danbooru,
          subtitle: prefs.danbooruTags.trim().isNotEmpty
              ? prefs.danbooruTags.trim()
              : null,
        ),
      );
    }
    if (prefs.enableSakugabooru) {
      put(
        DiscoverSourceOption.builtIn(
          SourceId.sakugabooru,
          subtitle: prefs.sakugabooruTags.trim().isNotEmpty
              ? prefs.sakugabooruTags.trim()
              : null,
        ),
      );
    }
    final hasBluesky = prefs.blueskyHandles.isNotEmpty ||
        prefs.followedArtists
            .any((a) => a.enabled && a.platform == ArtistPlatform.bluesky);
    if (hasBluesky) {
      put(DiscoverSourceOption.builtIn(SourceId.bluesky));
    }
    for (final tag in prefs.deviantArtTags) {
      if (tag.trim().isNotEmpty) {
        put(DiscoverSourceOption.deviantArtTag(tag));
      }
    }
    for (final custom in prefs.customSources) {
      if (custom.enabled) {
        put(DiscoverSourceOption.fromCustomConfig(custom));
      }
    }
    if (includeBooruRankings) {
      for (final ranking in prefs.booruRankings) {
        put(DiscoverSourceOption.forBooruRanking(ranking));
      }
    }
    for (final artist in prefs.followedArtists) {
      if (!artist.enabled) continue;
      final option = _optionForFollowedArtist(artist);
      if (option != null) put(option);
    }
    for (final entry in prefs.registry.pluginChannels) {
      put(DiscoverSourceOption.fromPluginChannel(entry.runtime, entry.channel));
    }

    for (final source in activeSources) {
      // 不从旧控制器恢复用户已关闭的榜单。
      if (source is BooruRankingFeedSource) continue;
      if (source is PluginFeedSource && !source.runtime.enabled) continue;
      final matched = map.values.any((o) => o.matchesFeedSource(source));
      if (!matched) {
        final option = _optionForFeedSource(source);
        if (option.kind != DiscoverSourceKind.customFallback ||
            activeSources.length > 1) {
          put(option);
        }
      }
    }
    for (final item in loadedItems) {
      if (item.isPluginWork &&
          !_allowsPluginFallback(
            item,
            prefs: prefs,
            activeSources: activeSources,
            requireSearch: false,
          )) {
        continue;
      }
      final alreadyMatched = map.values.any((o) => o.matchesFeedItem(item));
      if (!alreadyMatched) {
        put(_optionForFeedItem(item));
      }
    }
    return map.values.toList();
  }

  // 无 SourcesPreferences 时（如直接注入 FeedController 的测试），
  // 合并活跃 FeedSource 与已加载条目里的实际频道。
  for (final source in activeSources) {
    if (!includeBooruRankings && source is BooruRankingFeedSource) continue;
    final option = _optionForFeedSource(source);
    if (option.kind != DiscoverSourceKind.customFallback ||
        activeSources.length > 1 ||
        loadedItems.isEmpty) {
      put(option);
    }
  }
  for (final item in loadedItems) {
    final alreadyMatched = map.values.any((o) => o.matchesFeedItem(item));
    if (!alreadyMatched) {
      put(_optionForFeedItem(item));
    }
  }
  return map.values.toList();
}

/// 收集「筛选页 → 在线模式」当前可用的细粒度频道/来源列表。
///
/// 在 Pixiv 登录态下独立提供「Pixiv 标签搜索」以及启用的关注动态/热门推荐/排行榜；
/// 其他已启用来源同样按真实配置与关注画师细分，不归并。
List<DiscoverSourceOption> collectOnlineTagSearchSourceOptions({
  SourcesPreferences? prefs,
  List<FeedSource> activeSources = const [],
  List<FeedItem> loadedItems = const [],
}) {
  final map = <String, DiscoverSourceOption>{};
  void put(DiscoverSourceOption option) {
    if (prefs?.enableHanime == false &&
        option.sourceId?.usesHanimePlayer == true) {
      return;
    }
    final existing = map[option.key];
    map[option.key] = existing == null ? option : existing.merge(option);
  }

  if (prefs != null) {
    if (prefs.hasPixivSession) {
      put(DiscoverSourceOption.pixivTagSearch());
      if (prefs.enablePixivFollowLatest) {
        put(DiscoverSourceOption.pixivFollowLatest());
      }
      if (prefs.enablePixivTop) {
        put(DiscoverSourceOption.pixivTop());
      }
      if (prefs.enablePixivRanking) {
        for (final mode in PixivRankingMode.values) {
          put(DiscoverSourceOption.pixivRanking(
            mode: mode,
            includeR18: prefs.enablePixivRankingR18,
          ));
        }
      }
    }
    if (prefs.enableHanime) {
      put(DiscoverSourceOption.builtIn(SourceId.hanime));
      if (prefs.hanimeBookmarks.isNotEmpty) {
        put(DiscoverSourceOption.builtIn(SourceId.hanimeBookmarks));
      }
    }
    if (prefs.enableDanbooru) {
      put(DiscoverSourceOption.builtIn(SourceId.danbooru));
    }
    if (prefs.enableSakugabooru) {
      put(DiscoverSourceOption.builtIn(SourceId.sakugabooru));
    }
    final hasBluesky = prefs.blueskyHandles.isNotEmpty ||
        prefs.followedArtists
            .any((a) => a.enabled && a.platform == ArtistPlatform.bluesky);
    if (hasBluesky) {
      put(DiscoverSourceOption.builtIn(SourceId.bluesky));
    }
    for (final tag in prefs.deviantArtTags) {
      if (tag.trim().isNotEmpty) {
        put(DiscoverSourceOption.deviantArtTag(tag));
      }
    }
    for (final custom in prefs.customSources) {
      if (custom.enabled) {
        put(DiscoverSourceOption.fromCustomConfig(custom));
      }
    }
    for (final artist in prefs.followedArtists) {
      if (!artist.enabled) continue;
      final option = _optionForFollowedArtist(artist);
      if (option != null) put(option);
    }
    for (final entry in prefs.registry.pluginChannels) {
      if (!entry.runtime
          .capabilitiesFor(entry.channel)
          .supportsRemoteTagSearch) {
        continue;
      }
      put(DiscoverSourceOption.fromPluginChannel(entry.runtime, entry.channel));
    }
  }

  for (final source in activeSources) {
    if (source is BooruRankingFeedSource) continue;
    if (source is PluginFeedSource &&
        (!source.runtime.enabled ||
            !source.capabilities.supportsRemoteTagSearch ||
            (prefs != null &&
                !prefs.registry.pluginChannels.any((entry) =>
                    entry.runtime.enabled &&
                    entry.runtime.manifest.id == source.manifest.id &&
                    entry.channel.id == source.channel.id)))) {
      continue;
    }
    final matched = map.values.any((o) => o.matchesFeedSource(source));
    if (!matched) {
      final option = _optionForFeedSource(source);
      if (option.kind != DiscoverSourceKind.customFallback ||
          activeSources.length > 1) {
        put(option);
      }
    }
  }

  for (final item in loadedItems) {
    if (item.isPluginWork &&
        !_allowsPluginFallback(
          item,
          prefs: prefs,
          activeSources: activeSources,
          requireSearch: true,
        )) {
      continue;
    }
    final alreadyMatched = map.values.any((o) => o.matchesFeedItem(item));
    if (!alreadyMatched) {
      put(_optionForFeedItem(item));
    }
  }

  return map.values.toList();
}

/// 收集「筛选页 → 本地已保存」中实际出现过的来源列表（保持原有本地来源归类）。
List<DiscoverSourceOption> collectLocalSourceOptions(
  List<SavedItem> items, {
  SourcesPreferences? prefs,
}) {
  final map = <String, DiscoverSourceOption>{};
  void put(DiscoverSourceOption option) {
    final existing = map[option.key];
    map[option.key] = existing == null ? option : existing.merge(option);
  }

  final customByHost = <String, CustomSourceConfig>{};
  if (prefs != null) {
    for (final custom in prefs.customSources) {
      final host = _bareHost(normalizeCustomSourceHost(custom.host));
      if (host.isNotEmpty) {
        customByHost.putIfAbsent(host, () => custom);
      }
    }
  }

  for (final item in items) {
    put(_optionForSavedItem(item, customByHost: customByHost));
  }

  return map.values.toList();
}

DiscoverSourceOption? _optionForFollowedArtist(FollowedArtist artist) {
  switch (artist.platform) {
    case ArtistPlatform.pixiv:
      return DiscoverSourceOption.pixivArtist(artist);
    case ArtistPlatform.bluesky:
      return DiscoverSourceOption.builtIn(SourceId.bluesky);
    case ArtistPlatform.x:
      return DiscoverSourceOption.xArtist(artist);
    case ArtistPlatform.danbooru:
    case ArtistPlatform.moebooru:
    case ArtistPlatform.gelbooru:
      return DiscoverSourceOption.booruArtist(artist);
  }
}

DiscoverSourceOption _optionForFeedSource(FeedSource source) {
  if (source is BooruRankingFeedSource) {
    return DiscoverSourceOption.forBooruRanking(source.ranking);
  }
  if (source is PixivFollowLatestFeedSource ||
      source.key == 'pixiv:follow_latest') {
    return DiscoverSourceOption.pixivFollowLatest();
  }
  if (source is PixivTopFeedSource || source.key == 'pixiv:top') {
    return DiscoverSourceOption.pixivTop();
  }
  if (source is PixivRankingFeedSource) {
    return DiscoverSourceOption.pixivRanking(
      mode: source.mode,
      includeR18: source.includeR18,
      sourceKey: source.key,
    );
  }
  if (source.key.startsWith('pixiv:ranking:')) {
    final parts = source.key.split(':');
    return DiscoverSourceOption.pixivRanking(
      mode: PixivRankingMode.fromName(parts[2]),
      includeR18: parts.last == 'r18',
      sourceKey: source.key,
    );
  }
  if (source is PixivTagSearchFeedSource ||
      source.key == 'pixiv:tag_search' ||
      source.key.startsWith('pixiv:tag_search:')) {
    return DiscoverSourceOption.pixivTagSearch();
  }
  if (source is PixivArtistFeedSource) {
    return DiscoverSourceOption.pixivArtist(source.artist);
  }
  if (source is XArtistFeedSource) {
    return DiscoverSourceOption.xArtist(source.artist);
  }
  if (source is DeviantArtFeedSource) {
    return DiscoverSourceOption.deviantArtTag(source.tag);
  }
  if (source.key.startsWith('deviantart:')) {
    final tag = source.key.substring('deviantart:'.length);
    if (tag.isNotEmpty) return DiscoverSourceOption.deviantArtTag(tag);
  }
  if (_isPixivFeedSource(source)) {
    return DiscoverSourceOption.pixiv();
  }
  if (_isXFeedSource(source)) {
    return DiscoverSourceOption.x();
  }
  if (source is CustomBooruFeedSource) {
    return DiscoverSourceOption.fromCustomConfig(source.config);
  }
  if (source is PluginFeedSource) {
    return DiscoverSourceOption.fromPluginChannel(
      source.runtime,
      source.channel,
    );
  }
  if (source.id != SourceId.custom) {
    return DiscoverSourceOption.builtIn(source.id);
  }
  return const DiscoverSourceOption(
    key: 'source:custom',
    label: '自定义',
    kind: DiscoverSourceKind.customFallback,
    sourceId: SourceId.custom,
  );
}

DiscoverSourceOption _optionForFeedItem(FeedItem item) {
  if (item.source == SourceId.deviantArt) {
    if (item.tags.isNotEmpty && item.tags.first.trim().isNotEmpty) {
      return DiscoverSourceOption.deviantArtTag(item.tags.first.trim());
    }
    return DiscoverSourceOption.builtIn(SourceId.deviantArt);
  }
  if (item.source != SourceId.custom) {
    return DiscoverSourceOption.builtIn(item.source);
  }
  final label = (item.sourceLabelOverride ?? '').trim();
  final effectiveHost = _bareHost(_hostOfUrl(item.pageUrl));
  if (item.isPluginWork) {
    final pluginId = _extractPluginId(item.id);
    final displayLabel = label.isNotEmpty
        ? label
        : (effectiveHost.isNotEmpty ? effectiveHost : (pluginId ?? '插件来源'));
    return DiscoverSourceOption(
      key: pluginId != null
          ? 'plugin:$pluginId'
          : (effectiveHost.isNotEmpty
              ? 'plugin_host:$effectiveHost'
              : 'source:custom'),
      label: displayLabel,
      kind: DiscoverSourceKind.plugin,
      sourceId: SourceId.custom,
      host: effectiveHost.isEmpty ? null : effectiveHost,
      subtitle: effectiveHost.isEmpty ? null : effectiveHost,
      matchLabels: {displayLabel.toLowerCase()},
      matchConfigIds: {if (pluginId != null) pluginId},
    );
  }
  if (_isPixivFeedItem(item)) {
    final pixivLabel = _pixivLabel(item);
    return switch (pixivLabel) {
      'pixiv 关注' => DiscoverSourceOption.pixivFollowLatest(),
      'pixiv 热门' => DiscoverSourceOption.pixivTop(),
      'pixiv 榜单' => DiscoverSourceOption.pixivRanking(),
      'pixiv 标签' => DiscoverSourceOption.pixivTagSearch(),
      _ => DiscoverSourceOption.pixiv(),
    };
  }
  if (_isXFeedItem(item)) {
    return DiscoverSourceOption.x();
  }
  final configId = _extractCustomConfigId(item.id);

  if (configId != null && configId.isNotEmpty) {
    final displayLabel = label.isNotEmpty
        ? label
        : (_knownCustomSiteLabel(effectiveHost) ??
            (effectiveHost.isNotEmpty ? effectiveHost : configId));
    return DiscoverSourceOption(
      key: 'custom:$configId',
      label: displayLabel,
      kind: DiscoverSourceKind.customSite,
      sourceId: SourceId.custom,
      host: effectiveHost.isEmpty ? null : effectiveHost,
      subtitle: effectiveHost.isEmpty ? null : effectiveHost,
      matchLabels: {displayLabel.toLowerCase()},
      matchConfigIds: {configId},
    );
  }

  if (effectiveHost.isNotEmpty) {
    final displayLabel = label.isNotEmpty
        ? label
        : (_knownCustomSiteLabel(effectiveHost) ?? effectiveHost);
    return DiscoverSourceOption.customHost(
      host: effectiveHost,
      label: displayLabel,
    );
  }

  if (label.isNotEmpty) {
    return DiscoverSourceOption(
      key: 'custom_label:${label.toLowerCase()}',
      label: label,
      kind: DiscoverSourceKind.customSite,
      sourceId: SourceId.custom,
      matchLabels: {label.toLowerCase()},
    );
  }

  return const DiscoverSourceOption(
    key: 'source:custom',
    label: '自定义',
    kind: DiscoverSourceKind.customFallback,
    sourceId: SourceId.custom,
  );
}

DiscoverSourceOption _optionForSavedItem(
  SavedItem item, {
  required Map<String, CustomSourceConfig> customByHost,
}) {
  final sourceId = _tryParseSourceId(item.source);
  if (sourceId != null && sourceId != SourceId.custom) {
    return DiscoverSourceOption.builtIn(sourceId);
  }

  final host = _bareHost(_hostOfUrl(item.pageUrl));
  if (_isPixivHost(host)) {
    return DiscoverSourceOption.pixiv();
  }
  if (_isXHost(host)) {
    return DiscoverSourceOption.x();
  }
  if (host.isNotEmpty) {
    final configured = customByHost[host];
    final label = configured != null && configured.name.trim().isNotEmpty
        ? configured.name.trim()
        : (_knownCustomSiteLabel(host) ?? host);
    return DiscoverSourceOption.customHost(host: host, label: label);
  }

  return const DiscoverSourceOption(
    key: 'source:custom',
    label: '自定义',
    kind: DiscoverSourceKind.customFallback,
    sourceId: SourceId.custom,
  );
}

bool _isPixivFeedSource(FeedSource source) {
  return source is PixivFollowLatestFeedSource ||
      source is PixivTopFeedSource ||
      source is PixivRankingFeedSource ||
      source is PixivTagSearchFeedSource ||
      source is PixivArtistFeedSource ||
      source.key.toLowerCase().startsWith('pixiv:');
}

bool _isXFeedSource(FeedSource source) {
  return source is XArtistFeedSource ||
      source.key.toLowerCase().startsWith('x:');
}

bool _allowsPluginFallback(
  FeedItem item, {
  required SourcesPreferences? prefs,
  required List<FeedSource> activeSources,
  required bool requireSearch,
}) {
  final pluginId = _extractPluginId(item.id);
  if (pluginId == null) return false;
  if (prefs != null) {
    return prefs.registry.pluginChannels.any((entry) {
      if (!entry.runtime.enabled || entry.runtime.manifest.id != pluginId) {
        return false;
      }
      if (requireSearch &&
          !entry.runtime
              .capabilitiesFor(entry.channel)
              .supportsRemoteTagSearch) {
        return false;
      }
      return DiscoverSourceOption.fromPluginChannel(
        entry.runtime,
        entry.channel,
      ).matchesFeedItem(item);
    });
  }
  if (!requireSearch) return true;
  return activeSources.any((source) {
    if (source is! PluginFeedSource ||
        !source.runtime.enabled ||
        source.manifest.id != pluginId ||
        !source.capabilities.supportsRemoteTagSearch) {
      return false;
    }
    return DiscoverSourceOption.fromPluginChannel(
      source.runtime,
      source.channel,
    ).matchesFeedItem(item);
  });
}

bool _isPixivFeedItem(FeedItem item) {
  if (item.isPluginWork) return false;
  if (item.id.toLowerCase().startsWith('pixiv:')) return true;
  if (_isPixivHost(_hostOfUrl(item.pageUrl))) return true;
  final override = _pixivLabel(item);
  return override == 'pixiv' ||
      override.startsWith('pixiv ') ||
      override.startsWith('pixiv·') ||
      override.startsWith('pixiv:');
}

String _pixivLabel(FeedItem item) =>
    (item.sourceLabelOverride ?? '').trim().toLowerCase();

bool _isXFeedItem(FeedItem item) {
  if (item.isPluginWork) return false;
  if (item.id.toLowerCase().startsWith('x:')) return true;
  if (_isXHost(_hostOfUrl(item.pageUrl))) return true;
  final override = (item.sourceLabelOverride ?? '').trim().toLowerCase();
  return override == 'x' ||
      override.startsWith('x ·') ||
      override.startsWith('x·');
}

bool _isPixivHost(String host) {
  final bare = _bareHost(host);
  return bare == 'pixiv.net' ||
      bare.endsWith('.pixiv.net') ||
      bare == 'pximg.net' ||
      bare.endsWith('.pximg.net');
}

bool _isXHost(String host) {
  final bare = _bareHost(host);
  return bare == 'x.com' ||
      bare.endsWith('.x.com') ||
      bare == 'twitter.com' ||
      bare.endsWith('.twitter.com') ||
      bare == 'fxtwitter.com' ||
      bare.endsWith('.fxtwitter.com') ||
      bare == 'vxtwitter.com' ||
      bare == 'fixupx.com';
}

String _hostOfUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty) return '';
  final host = uri.host.toLowerCase();
  return uri.hasPort ? '$host:${uri.port}' : host;
}

String _bareHost(String host) {
  var h = host.trim().toLowerCase();
  for (final prefix in const ['www.', 'mobile.', 'm.']) {
    if (h.startsWith(prefix)) {
      h = h.substring(prefix.length);
      break;
    }
  }
  return h;
}

String? _extractCustomConfigId(String itemId) {
  if (!itemId.startsWith('custom:')) return null;
  final rest = itemId.substring('custom:'.length);
  final sep = rest.indexOf(':');
  if (sep <= 0) return null;
  return rest.substring(0, sep);
}

String? _extractPluginId(String itemId) {
  if (!itemId.startsWith('plugin:')) return null;
  final rest = itemId.substring('plugin:'.length);
  final sep = rest.indexOf(':');
  if (sep <= 0) return null;
  return rest.substring(0, sep);
}

SourceId? _tryParseSourceId(String raw) {
  for (final value in SourceId.values) {
    if (value.name == raw) return value;
  }
  return null;
}

String? _knownCustomSiteLabel(String host) {
  final bare = _bareHost(host);
  return switch (bare) {
    'yande.re' => 'Yande.re',
    'konachan.net' || 'konachan.com' => 'Konachan',
    'safebooru.org' => 'Safebooru',
    'gelbooru.com' => 'Gelbooru',
    'danbooru.donmai.us' => 'Danbooru (自定义)',
    'sakugabooru.com' => 'Sakugabooru (自定义)',
    _ => null,
  };
}
