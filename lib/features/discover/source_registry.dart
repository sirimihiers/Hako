part of 'sources_store.dart';

/// One source of truth for constructing registered adapters and channel keys.
/// Native adapters stay native, including their original query semantics.
final class SourceRegistry {
  const SourceRegistry(this.prefs);

  final SourcesPreferences prefs;

  static SourceDescriptor describe(FeedSource source) =>
      source is PluginFeedSource
          ? source.descriptor
          : SourceDescriptor.builtin(source);

  Iterable<({PluginRuntime runtime, SourceChannel channel})>
      get pluginChannels sync* {
    for (final runtime in prefs.pluginRuntimes) {
      if (!runtime.enabled) continue;
      for (final channel in runtime.manifest.descriptor.channels) {
        yield (runtime: runtime, channel: channel);
      }
    }
  }

  Iterable<FeedSource> _pluginSources(String query,
      {required bool searchOnly}) sync* {
    final parsed = DiscoverTagQuery.parse(query);
    final word = parsed.includeQuery;
    for (final entry in pluginChannels) {
      final capabilities = entry.runtime.capabilitiesFor(entry.channel);
      if (searchOnly &&
          (word.isEmpty || !capabilities.supportsRemoteTagSearch)) {
        continue;
      }
      yield PluginFeedSource(
        entry.runtime,
        entry.channel,
        PluginQuery(
          remote: capabilities.supportsRemoteTagSearch ? word : '',
          local: parsed.normalized,
        ),
        rotatePageOnRefresh: !searchOnly,
      );
    }
  }

  /// 只列出已启用、已验证的频道，不创建网络客户端。
  Iterable<BooruRanking> get booruRankings => BooruRanking.available(
        danbooru: prefs.enableDanbooru,
        sakugabooru: prefs.enableSakugabooru,
        customSources: prefs.customSources,
      );

  /// 榜单必须显式选中，不混入默认最新流、全部来源或标签搜索。
  List<BooruRankingFeedSource> buildBooruRankingSources({
    required Set<String> selectedKeys,
    http.Client? client,
  }) =>
      [
        if (selectedKeys.isNotEmpty)
          for (final ranking in booruRankings)
            if (selectedKeys.contains(ranking.key))
              BooruRankingFeedSource(ranking, client: client),
      ];

  List<FeedSource> buildSources({
    http.Client? client,
    String? tagOverride,
    PixivHttpBridge? pixivBridge,
    Iterable<PixivRankingMode>? rankingModes,
  }) {
    final override = tagOverride?.trim() ?? '';
    final parsedOverride =
        override.isEmpty ? null : DiscoverTagQuery.parse(override);
    final booruOverride = parsedOverride == null
        ? ''
        : rewriteQuery(parsedOverride, TagSynonymTarget.booruEn).query;
    final hanimeOverride = parsedOverride == null
        ? ''
        : rewriteQuery(parsedOverride, TagSynonymTarget.hanimeZh).includeQuery;
    final followedBluesky = <String>[
      for (final artist in prefs.followedArtists)
        if (artist.enabled && artist.platform == ArtistPlatform.bluesky)
          artist.identifier,
    ];
    final mergedBluesky = <String>{...prefs.blueskyHandles, ...followedBluesky};

    return [
      if (prefs.enableHanime)
        HanimeFeedSource(
          query: hanimeOverride,
          client: client,
          cache: HanimeFeedCache.shared,
          rotatePageOnRefresh: true,
        ),
      if (prefs.enableSakugabooru)
        SakugabooruFeedSource(
          tags:
              booruOverride.isNotEmpty ? booruOverride : prefs.sakugabooruTags,
          client: client,
          rotatePageOnRefresh: true,
        ),
      if (prefs.enableDanbooru)
        DanbooruFeedSource(
          tags: booruOverride.isNotEmpty ? booruOverride : prefs.danbooruTags,
          limit: 40,
          client: client,
          rotatePageOnRefresh: true,
        ),
      if (prefs.enablePixivFollowLatest && prefs.hasPixivSession)
        PixivFollowLatestFeedSource(
          pixivCookie: prefs.pixivCookie,
          client: client,
          bridge: pixivBridge,
        ),
      if (prefs.enablePixivTop && prefs.hasPixivSession)
        PixivTopFeedSource(
          pixivCookie: prefs.pixivCookie,
          client: client,
          bridge: pixivBridge,
        ),
      if (prefs.enablePixivRanking && prefs.hasPixivSession)
        for (final mode in rankingModes ?? [prefs.pixivRankingMode])
          PixivRankingFeedSource(
            mode: mode,
            includeR18: prefs.enablePixivRankingR18,
            pixivCookie: prefs.pixivCookie,
            client: client,
            bridge: pixivBridge,
          ),
      if (mergedBluesky.isNotEmpty)
        BlueskyFeedSource(handles: mergedBluesky.toList(), client: client),
      for (final tag in prefs.deviantArtTags)
        DeviantArtFeedSource(tag: tag, client: client),
      for (final custom in prefs.customSources)
        if (custom.enabled)
          CustomBooruFeedSource(
            config: custom,
            tags: booruOverride.isNotEmpty ? booruOverride : custom.tags,
            limit: 40,
            client: client,
            rotatePageOnRefresh: true,
          ),
      for (final artist in prefs.followedArtists)
        if (artist.enabled)
          ..._buildFollowedArtistSources(
            artist,
            override: booruOverride,
            client: client,
            pixivBridge: pixivBridge,
          ),
      ..._pluginSources(override, searchOnly: false),
    ];
  }

  /// 只构建「按标签检索」的在线来源：Pixiv 标签搜索 + 已开启的 Booru 和 Hanime1。
  ///
  /// 筛选页的「在线搜标签」默认使用它，避免把关注画师的最新动态混进默认全站检索。
  List<FeedSource> buildTagSearchSources(
    String tagQuery, {
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) {
    final tags = tagQuery.trim();
    if (tags.isEmpty) return const [];
    final parsed = DiscoverTagQuery.parse(tags);
    final pixivWord =
        rewriteQuery(parsed, TagSynonymTarget.pixivJa).includeQuery;
    final hanimeWord =
        rewriteQuery(parsed, TagSynonymTarget.hanimeZh).includeQuery;
    final booruTags = rewriteQuery(parsed, TagSynonymTarget.booruEn).query;
    return [
      if (prefs.hasPixivSession && pixivWord.isNotEmpty)
        PixivTagSearchFeedSource(
          word: pixivWord,
          pixivCookie: prefs.pixivCookie,
          client: client,
          bridge: pixivBridge,
        ),
      if (prefs.enableHanime)
        HanimeFeedSource(
          query: hanimeWord,
          client: client,
          cache: HanimeFeedCache.shared,
        ),
      if (prefs.enableDanbooru && booruTags.isNotEmpty)
        DanbooruFeedSource(tags: booruTags, client: client),
      if (prefs.enableSakugabooru && booruTags.isNotEmpty)
        SakugabooruFeedSource(tags: booruTags, client: client),
      for (final custom in prefs.customSources)
        if (custom.enabled && booruTags.isNotEmpty)
          CustomBooruFeedSource(
            config: custom,
            tags: booruTags,
            client: client,
          ),
      ..._pluginSources(tags, searchOnly: true),
    ];
  }

  /// 发现页「全部来源」按标签筛查时构建的来源组合。
  ///
  /// [tagQuery] 是完整标签串（可含 `-tag` 与 OR），会作为 Booru 的实际远端检索条件；
  /// [pixivWord] 是其中的正向检索词，登录 Pixiv 时用于全站标签搜索。
  /// 已启用的关注/热门/榜单/画师等浏览频道也保留，由页面按作品标签继续本地筛。
  /// 按 [FeedSource.key] 去重，避免同一来源被重复请求。
  List<FeedSource> buildDiscoverTagSources({
    required String tagQuery,
    required String pixivWord,
    Iterable<PixivRankingMode>? rankingModes,
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) {
    final full = tagQuery.trim();
    if (full.isEmpty) {
      return buildSources(
        client: client,
        pixivBridge: pixivBridge,
        rankingModes: rankingModes,
      );
    }
    final byKey = <String, FeedSource>{};
    for (final source in buildSources(
      tagOverride: full,
      client: client,
      pixivBridge: pixivBridge,
      rankingModes: rankingModes,
    )) {
      byKey.putIfAbsent(source.key, () => source);
    }
    final word = pixivWord.trim();
    final rewrittenPixivWord = word.isEmpty
        ? ''
        : rewriteQuery(DiscoverTagQuery.parse(word), TagSynonymTarget.pixivJa)
            .includeQuery;
    if (rewrittenPixivWord.isNotEmpty && prefs.hasPixivSession) {
      final pixivSearch = PixivTagSearchFeedSource(
        word: rewrittenPixivWord,
        pixivCookie: prefs.pixivCookie,
        client: client,
        bridge: pixivBridge,
      );
      byKey.putIfAbsent(pixivSearch.key, () => pixivSearch);
    }
    return byKey.values.toList();
  }

  /// 按筛选页实际勾选的频道构建在线请求源。
  ///
  /// 未限定来源（[selectedMatches] 为 null）时保持原默认行为，仅构建 [buildTagSearchSources]；
  /// 限定来源时合并全站检索源与已启用订阅频道，按 [FeedSource.key] 去重并只保留匹配项。
  List<FeedSource> buildSelectedOnlineSearchSources(
    String tagQuery, {
    bool Function(FeedSource source)? selectedMatches,
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) {
    if (selectedMatches == null) {
      return buildTagSearchSources(
        tagQuery,
        client: client,
        pixivBridge: pixivBridge,
      );
    }
    final candidates = <String, FeedSource>{};
    for (final source in buildTagSearchSources(
      tagQuery,
      client: client,
      pixivBridge: pixivBridge,
    )) {
      candidates.putIfAbsent(source.key, () => source);
    }
    for (final source in buildSources(
      tagOverride: tagQuery,
      client: client,
      pixivBridge: pixivBridge,
      rankingModes: PixivRankingMode.values,
    )) {
      candidates.putIfAbsent(source.key, () => source);
    }
    if (prefs.enableHanime && prefs.hanimeBookmarks.isNotEmpty) {
      final saved = HanimeFeedSource(
        client: client,
        bookmarks: prefs.hanimeBookmarks,
        cache: HanimeFeedCache.shared,
      );
      candidates[saved.key] = saved;
    }
    return candidates.values.where(selectedMatches).toList();
  }

  List<FeedSource> _buildFollowedArtistSources(
    FollowedArtist artist, {
    required String override,
    http.Client? client,
    PixivHttpBridge? pixivBridge,
  }) {
    final booruTags = override.isNotEmpty
        ? '${artist.identifier} $override'.trim()
        : artist.identifier;
    switch (artist.platform) {
      case ArtistPlatform.x:
        return [
          XArtistFeedSource(
            artist: artist,
            xCookie: prefs.xCookie,
            mirrorHost: prefs.xMirrorHost,
            client: client,
          ),
        ];
      case ArtistPlatform.pixiv:
        return [
          PixivArtistFeedSource(
            artist: artist,
            pixivCookie: prefs.pixivCookie,
            client: client,
            bridge: pixivBridge,
          ),
        ];
      case ArtistPlatform.bluesky:
        // 已合并进统一 BlueskyFeedSource，避免重复请求。
        return const [];
      case ArtistPlatform.danbooru:
        return [
          CustomBooruFeedSource(
            config: CustomSourceConfig(
              id: artist.id,
              name: artist.name,
              type: CustomSourceType.danbooru,
              host: artist.host,
              tags: artist.identifier,
            ),
            tags: booruTags,
            client: client,
          ),
        ];
      case ArtistPlatform.moebooru:
        return [
          CustomBooruFeedSource(
            config: CustomSourceConfig(
              id: artist.id,
              name: artist.name,
              type: CustomSourceType.moebooru,
              host: artist.host,
              tags: artist.identifier,
            ),
            tags: booruTags,
            client: client,
          ),
        ];
      case ArtistPlatform.gelbooru:
        return [
          CustomBooruFeedSource(
            config: CustomSourceConfig(
              id: artist.id,
              name: artist.name,
              type: CustomSourceType.gelbooru,
              host: artist.host,
              tags: artist.identifier,
            ),
            tags: booruTags,
            client: client,
          ),
        ];
    }
  }
}
