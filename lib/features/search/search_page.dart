import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../../shared/channel_filter_popup.dart';
import '../../shared/channel/channel_scaffold.dart';
import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/incognito_preference.dart';
import '../../shared/media/sensitive_reveal.dart';
import '../discover/data/content_rules.dart';
import '../discover/data/feed_source.dart';
import '../discover/discover_page.dart';
import '../discover/feed_controller.dart';
import '../discover/hanime_verification_page.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../discover/source_filter.dart';
import '../discover/saved_source_names.dart';
import '../discover/sources_store.dart';
import '../saved/data/saved_database.dart';
import '../saved/data/saved_rating_filter.dart';
import '../saved/data/saved_repository.dart';
import '../saved/saved_page.dart';
import 'filter/search_filter_sheet.dart';
import 'local/local_search_engine.dart';
import 'local/local_search_query.dart';
import 'local/recent_search_store.dart';
import 'local/local_search_view.dart';
import 'online/facets/danbooru_sort_facet.dart';
import 'online/facets/hanime_facet.dart';
import 'online/facets/online_source_facet.dart';
import 'online/online_item_actions.dart';
import 'online/online_search_session.dart';
import 'online/online_search_view.dart';
import 'search_models.dart';
import 'widgets/search_header.dart';

/// 搜索页：在线搜索与本地收藏库。
///
/// - 在线搜索：直接调用 Pixiv 在线标签搜索（已登录时），同时支持已启用的
///   Danbooru / Sakugabooru / 自定义 Booru 按标签检索，瀑布流分页加载，
///   点开可看大图并一键保存到本地收藏库；
/// - 收藏库：按标签 / 关键词、收藏夹与来源芯片实时筛选本地收藏库。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.repository,
    this.initialNsfwFilter,
    this.sourcesStore,
    this.customBlockedTagsStore,
    this.onPlayVideo,
    this.onSaveImage,
    this.onOpenBrowser,
    this.onOpenPixivLogin,
    this.onOpenSources,
    this.onlineSourcesBuilder,
    this.incognitoPreference,
    this.recentSearchStore,
    this.onVerifyHanime,
  });

  /// 测试时传入；不传则打开 app 数据目录下的收藏库。
  final SavedRepository? repository;

  /// Cold-start filter chosen during first-run setup; omitted keeps the safe default.
  final NsfwFilter? initialNsfwFilter;

  /// 共享的订阅源配置；用于 Pixiv 登录态与已启用 Booru 标签源。
  final SourcesStore? sourcesStore;

  final CustomBlockedTagsStore? customBlockedTagsStore;

  /// 点在线视频条目的「播放」时调用；测试里传入可避免启动原生播放器。
  final void Function(SavedItem item, String path)? onPlayVideo;

  /// 在线图片保存到收藏库；测试可注入以避免真实下载。
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;

  /// 在线模式未登录或没有来源时，引导用户去内置网页登录。
  final VoidCallback? onOpenBrowser;

  /// Pixiv 返回 401/403 时，失败横幅里的「去登录」按钮会调用它。
  final VoidCallback? onOpenPixivLogin;

  /// 在线模式没有可用来源时，引导用户去配置订阅源。
  final VoidCallback? onOpenSources;

  /// 测试注入：根据标签查询构造在线来源；不传则使用 Pixiv 标签搜索 + 已启用 Booru。
  final List<FeedSource> Function(String tagQuery)? onlineSourcesBuilder;

  /// 无痕和偏好尚未加载时均不访问历史。
  final IncognitoPreference? incognitoPreference;
  final RecentSearchStore? recentSearchStore;

  /// Hanime1 遇到验证页时打开手动验证页的回调；不传则默认使用 [openHanimeVerification]。
  final HanimeVerificationRunner? onVerifyHanime;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage>
    with WidgetsBindingObserver
    implements OnlineFacetHost {
  late final Future<SavedRepository> _repository;
  final ScrollController _scroll = NotifyingScrollController();
  final TextEditingController _queryController = TextEditingController();
  final MediaRevealController<int> _revealedSaved =
      MediaRevealController<int>();
  late final _defaultHistory = RecentSearchStore.forApp();
  RecentSearchStore get _history => widget.recentSearchStore ?? _defaultHistory;
  IncognitoPreference get _privacy =>
      widget.incognitoPreference ?? IncognitoPreference.shared;
  int _privacyEpoch = 0;
  int _suggestionBatch = 0;
  bool get _historyAllowed => _privacy.loaded && !_privacy.enabled;
  bool get _canClearHistory =>
      _historyAllowed &&
      widget.customBlockedTagsStore?.loaded != false &&
      _history.queries(_mode).isNotEmpty;
  List<String> get _recent => !_canClearHistory
      ? const []
      : _history
          .queries(_mode)
          .where((term) => canSuggestQuery(term,
              local: _mode == SearchMode.local,
              blockedTagsStore: widget.customBlockedTagsStore))
          .toList();

  final Set<String> _selectedOnlineSources = <String>{};
  final Set<String> _selectedLocalSources = <String>{};
  final GlobalKey _sourceAnchorKey = GlobalKey();

  late final OnlineSearchSession _session;
  late final DanbooruSortFacet _danbooruFacet;
  late final HanimeFacet _hanimeFacet;
  late final List<OnlineSourceFacet> _facets;
  late final OnlineItemActions _itemActions;

  List<SavedItem>? _latestLocalItems;
  String _onlineQuery = '';
  TextEditingValue _onlineInput = TextEditingValue.empty;
  TextEditingValue _localInput = TextEditingValue.empty;
  bool _keyboardVisible = false;
  bool _onlineSourcesDirty = false;
  SearchMode _mode = SearchMode.online;
  late NsfwFilter _nsfwFilter;
  MediaKind? _mediaFilter;
  AspectRatioFilter _aspectFilter = AspectRatioFilter.all;
  FeedSortOrder _sortOrder = FeedSortOrder.newest;
  MediaKind? _localMedia;
  AspectRatioFilter _localAspect = AspectRatioFilter.all;
  FeedSortOrder _localSort = FeedSortOrder.newest;
  List<CollectionSummary> _latestCollections = const [];
  int? _collectionFilter;
  DiscoverTagQuery _activeQuery = const DiscoverTagQuery();

  Set<String> get _activeSelectedSources => _mode == SearchMode.online
      ? _selectedOnlineSources
      : _selectedLocalSources;

  DiscoverTagQuery get _displayQuery => _mode == SearchMode.local
      ? LocalSearchQuery.parse(_queryController.text).tags
      : _activeQuery;

  // ---------------------------------------------------------------------------
  // OnlineFacetHost
  // ---------------------------------------------------------------------------

  @override
  FeedController get controller => _session.controller;

  @override
  Set<String> get selectedSourceKeys => _selectedOnlineSources;

  @override
  DiscoverTagQuery get activeQuery => _activeQuery;

  @override
  List<DiscoverSourceOption> get sourceOptions => _onlineSourceOptions();

  @override
  SourcesStore? get sourcesStore => widget.sourcesStore;

  @override
  NsfwFilter get nsfwFilter => _nsfwFilter;

  @override
  FeedSortOrder get sortOrder => _sortOrder;

  @override
  MediaKind? get mediaFilter => _mediaFilter;

  @override
  AspectRatioFilter get aspectFilter => _aspectFilter;

  @override
  String get onlineQuery => _onlineQuery;

  @override
  bool get hasSelectedBrowseChannel => _hasSelectedBrowseChannel;

  @override
  bool get hideGenericSortControl => _hanimeFacet.selectedOnly(
        _selectedOnlineSources,
      );

  @override
  void updateOnlineState(VoidCallback mutate) => setState(mutate);

  @override
  void clearOnlineQueryInput() {
    _queryController.clear();
    _onlineInput = TextEditingValue.empty;
    setState(() => _activeQuery = const DiscoverTagQuery());
  }

  @override
  void setMediaFilter(MediaKind? kind) => setState(() => _mediaFilter = kind);

  @override
  void setAspectFilter(AspectRatioFilter filter) =>
      setState(() => _aspectFilter = filter);

  @override
  void setSortOrder(FeedSortOrder order) => setState(() => _sortOrder = order);

  @override
  void startOnlineSearch([DiscoverTagQuery? query]) =>
      _startOnlineSearch(query ?? _activeQuery);

  @override
  void resetOnlinePresentation() => _session.resetPresentation();

  @override
  Future<void> refreshOnline() => _session.refresh();

  @override
  void jumpOnlineToTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void showNsfwResults() {
    _session.resetPresentation();
    setState(() => _nsfwFilter = NsfwFilter.includeNsfw);
  }

  @override
  void resetAllFilters() => _resetFilters();

  @override
  void clearSelectedOnlineSources() => _clearActiveSources();

  @override
  void openOnlineFilterSheet() => _openFilterSheet();

  @override
  void initState() {
    super.initState();
    _nsfwFilter = widget.initialNsfwFilter ?? NsfwFilter.sfwOnly;
    WidgetsBinding.instance.addObserver(this);
    _session = OnlineSearchSession(
      requestQueue: widget.sourcesStore?.requestQueue,
      customBlockedTagsStore: widget.customBlockedTagsStore,
      diagnosticFilter: () => _nsfwFilter,
    );
    _danbooruFacet = DanbooruSortFacet(this);
    _hanimeFacet = HanimeFacet(this);
    _facets = [_danbooruFacet, _hanimeFacet];
    _repository = widget.repository != null
        ? Future.value(widget.repository)
        : defaultSavedRepository();
    _itemActions = OnlineItemActions(
      session: _session,
      repository: _repository,
      sourcesStore: widget.sourcesStore,
      customBlockedTagsStore: widget.customBlockedTagsStore,
      nsfwFilter: () => _nsfwFilter,
      onSaveImage: widget.onSaveImage,
      onTagSelected: _toggleTagChip,
      onReveal: (id) => _session.reveal(id),
      onVerifyHanime: widget.onVerifyHanime,
    );
    _repository.then((repo) async {
      if (!mounted) return;
      try {
        final items = await repo.database.watchActive().first;
        if (mounted) {
          _latestLocalItems = _filterAllowedLocalItems(items);
        }
      } catch (_) {
        // 本地库不可用时沿用空缓存，交由主界面 FutureBuilder 展示错误。
      }
    });
    widget.sourcesStore?.addListener(_onSourcesChanged);
    widget.customBlockedTagsStore?.addListener(_onBlockedTagsChanged);
    _privacy.addListener(_onPrivacyChanged);
    _loadHistory();
  }

  // HomeShell 和 ChannelScaffold 可能已经消耗了 MediaQuery 的底部 inset。
  // 只在软键盘出现 / 消失的边界切布局，不跟随高度逐帧重建搜索结果。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardVisible = View.of(context).viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardVisible != visible) setState(() => _keyboardVisible = visible);
  }

  @override
  void didUpdateWidget(SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldPrivacy =
        oldWidget.incognitoPreference ?? IncognitoPreference.shared;
    if (oldPrivacy != _privacy ||
        oldWidget.recentSearchStore != widget.recentSearchStore) {
      oldPrivacy.removeListener(_onPrivacyChanged);
      _privacy.addListener(_onPrivacyChanged);
      _onPrivacyChanged();
    }
    if (oldWidget.customBlockedTagsStore != widget.customBlockedTagsStore) {
      oldWidget.customBlockedTagsStore?.removeListener(_onBlockedTagsChanged);
      widget.customBlockedTagsStore?.addListener(_onBlockedTagsChanged);
      _revealedSaved.value.clear();
      _latestLocalItems = _latestLocalItems == null
          ? null
          : _filterAllowedLocalItems(_latestLocalItems!);
    }
  }

  List<SavedItem> _filterAllowedLocalItems(List<SavedItem> items) => items
      .where((item) => matchesSavedRating(
            item,
            _nsfwFilter,
            blockedTagsStore: widget.customBlockedTagsStore,
          ))
      .toList(growable: false);

  void _onBlockedTagsChanged() {
    _revealedSaved.value.clear();
    if (_latestLocalItems != null) {
      _latestLocalItems = _filterAllowedLocalItems(_latestLocalItems!);
    }
    if (mounted) setState(() => _suggestionBatch = 0);
  }

  void _onPrivacyChanged() {
    // IndexedStack 保留各页状态。跨越无痕边界时不能把上次草稿、选中词
    // 或已加载的搜索结果带回另一模式，也不允许旧异步任务再提交。
    _privacyEpoch++;
    _revealedSaved.value = <int>{};
    _session.project(const []);
    _resetFilters(privacyBoundary: true);
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final preference = _privacy;
    if (!preference.loaded) await preference.load();
    if (!mounted || preference != _privacy || !_historyAllowed) return;
    await _updateHistory((allowed) => _history.load(allowed: allowed));
  }

  Future<void> _updateHistory(
    Future<void> Function(bool Function()) operation, {
    String failure = '最近搜索读取失败',
  }) async {
    if (!_historyAllowed) return;
    final epoch = _privacyEpoch;
    final preference = _privacy;
    bool allowed() =>
        epoch == _privacyEpoch && preference.loaded && !preference.enabled;
    try {
      await operation(allowed);
      if (mounted && allowed() && _queryController.text.isEmpty) {
        setState(() {});
      }
    } on Exception {
      if (!mounted || !allowed()) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  void _rememberRecent(String input) {
    if (input.trim().isEmpty) return;
    _updateHistory(
        (allowed) => _history.remember(_mode, input, allowed: allowed),
        failure: '最近搜索保存失败');
  }

  void _clearRecent() {
    _updateHistory((allowed) => _history.clear(_mode, allowed: allowed),
        failure: '最近搜索清空失败');
  }

  List<String> _recentIncludes() {
    final seen = <String>{};
    return [
      for (final text in _recent)
        for (final tag in (_mode == SearchMode.local
                ? LocalSearchQuery.parse(text).tags
                : DiscoverTagQuery.parse(text))
            .includeTags)
          if (seen.add(tag.toLowerCase()) &&
              !ContentRules.isBlockedByAny(
                  tag, widget.customBlockedTagsStore?.tags ?? const []))
            tag,
    ];
  }

  List<String> _onlineSuggestions(Set<String> selected) => onlineSuggestions(
      collectOnlineTagSearchSourceOptions(prefs: widget.sourcesStore?.prefs),
      selected,
      nsfwFilter: _nsfwFilter,
      blockedTagsStore: widget.customBlockedTagsStore);

  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions ||
        position.pixels <= position.minScrollExtent) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(position.minScrollExtent);
    } else {
      position.animateTo(position.minScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.sourcesStore?.removeListener(_onSourcesChanged);
    widget.customBlockedTagsStore?.removeListener(_onBlockedTagsChanged);
    _privacy.removeListener(_onPrivacyChanged);
    _session.dispose();
    _revealedSaved.dispose();
    _scroll.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _onSourcesChanged() {
    if (!mounted) return;
    final prefs = widget.sourcesStore?.prefs;
    if (prefs != null && _selectedOnlineSources.isNotEmpty) {
      final validKeys = _onlineSourceOptions().map((o) => o.key).toSet();
      _selectedOnlineSources.removeWhere((k) => !validKeys.contains(k));
    }
    _hanimeFacet.sanitizeSelection(_selectedOnlineSources);
    _suggestionBatch = 0;
    setState(() {});
    final hasDisabledHanime = _hanimeFacet.disabledWhileActive(controller);
    if (hasDisabledHanime ||
        (_mode == SearchMode.online &&
            (_activeQuery.includeQuery.isNotEmpty ||
                _hasSelectedBrowseChannel))) {
      _startOnlineSearch(_activeQuery);
    } else {
      _onlineSourcesDirty = true;
    }
  }

  // ---------------------------------------------------------------------------
  // 查询与模式
  // ---------------------------------------------------------------------------

  void _applyQueryText(String raw, {bool submitOnline = true}) {
    if (_mode == SearchMode.local) {
      FocusManager.instance.primaryFocus?.unfocus();
      _queryController.value = TextEditingValue(
        text: raw,
        selection: TextSelection.collapsed(offset: raw.length),
      );
      _rememberRecent(raw);
      setState(() {});
      return;
    }
    final parsed = DiscoverTagQuery.parse(raw);
    final normalized = parsed.normalized;
    FocusManager.instance.primaryFocus?.unfocus();
    _queryController.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
    setState(() => _activeQuery = parsed);
    _rememberRecent(normalized);
    if (submitOnline && _mode == SearchMode.online) {
      _startOnlineSearch(parsed);
    }
  }

  void _submitQuery() {
    _applyQueryText(_queryController.text);
  }

  void _applyTagSelection(DiscoverTagQuery query) {
    final text = _mode == SearchMode.local
        ? LocalSearchQuery.parse(_queryController.text).withTags(query)
        : query.normalized;
    _applyQueryText(text);
  }

  void _toggleTagChip(String tag) {
    final query = _displayQuery;
    final lower = tag.toLowerCase();
    final includes = List<String>.of(query.includeTags);
    final excludes = List<String>.of(query.excludeTags);
    if (includes.any((t) => t.toLowerCase() == lower)) {
      includes.removeWhere((t) => t.toLowerCase() == lower);
    } else {
      excludes.removeWhere((t) => t.toLowerCase() == lower);
      includes.add(tag);
    }
    _applyTagSelection(
      DiscoverTagQuery(
        includeTags: includes,
        excludeTags: excludes,
        orGroups: query.orGroups,
      ),
    );
  }

  void _toggleExcludeChip(String tag) {
    final query = _displayQuery;
    final lower = tag.toLowerCase();
    final includes = List<String>.of(query.includeTags)
      ..removeWhere((t) => t.toLowerCase() == lower);
    final excludes = List<String>.of(query.excludeTags);
    if (excludes.any((t) => t.toLowerCase() == lower)) {
      excludes.removeWhere((t) => t.toLowerCase() == lower);
    } else {
      excludes.add(tag);
    }
    _applyTagSelection(
      DiscoverTagQuery(
        includeTags: includes,
        excludeTags: excludes,
        orGroups: query.orGroups,
      ),
    );
  }

  void _removeIncludeTag(String tag) {
    final query = _displayQuery;
    final lower = tag.toLowerCase();
    _applyTagSelection(
      DiscoverTagQuery(
        includeTags:
            query.includeTags.where((t) => t.toLowerCase() != lower).toList(),
        excludeTags: query.excludeTags,
        orGroups: query.orGroups,
      ),
    );
  }

  void _removeExcludeTag(String tag) {
    final query = _displayQuery;
    final lower = tag.toLowerCase();
    _applyTagSelection(
      DiscoverTagQuery(
        includeTags: query.includeTags,
        excludeTags:
            query.excludeTags.where((t) => t.toLowerCase() != lower).toList(),
        orGroups: query.orGroups,
      ),
    );
  }

  void _clearQuery() {
    _queryController.clear();
    if (_mode == SearchMode.local) {
      setState(() {});
      return;
    }
    if (_mode == SearchMode.online && _hasSelectedBrowseChannel) {
      setState(() {
        _activeQuery = const DiscoverTagQuery();
      });
      _startOnlineSearch(const DiscoverTagQuery());
      return;
    }
    _danbooruFacet.applyFilterSort(null, showRank: false);
    _session.clear(update: () {
      setState(() {
        _activeQuery = const DiscoverTagQuery();
        _onlineQuery = '';
      });
    });
  }

  void _resetFilters({bool privacyBoundary = false}) {
    _queryController.clear();
    // 清空一个模式不能顺带取消另一边的榜单、分页、输入或本地筛选。
    if (_mode == SearchMode.local || privacyBoundary) {
      _revealedSaved.value.clear();
      _localInput = TextEditingValue.empty;
      _selectedLocalSources.clear();
      _localMedia = null;
      _localAspect = AspectRatioFilter.all;
      _localSort = FeedSortOrder.newest;
      _collectionFilter = null;
    }
    if (!privacyBoundary) _nsfwFilter = NsfwFilter.sfwOnly;
    if (_mode == SearchMode.local && !privacyBoundary) {
      setState(() {});
      return;
    }
    _onlineInput = TextEditingValue.empty;
    _danbooruFacet.applyFilterSort(null, showRank: false);
    _hanimeFacet.resetOptions();
    _session.clear(update: () {
      setState(() {
        _activeQuery = const DiscoverTagQuery();
        _onlineQuery = '';
        _mediaFilter = null;
        _aspectFilter = AspectRatioFilter.all;
        _sortOrder = FeedSortOrder.newest;
        _selectedOnlineSources.clear();
      });
    });
  }

  void _switchMode(SearchMode mode) {
    if (_mode == mode) return;
    // 仅在本次会话中恢复各自的选区，不把输入法组词状态带到另一个框。
    final draft = _queryController.value.copyWith(composing: TextRange.empty);
    FocusManager.instance.primaryFocus?.unfocus();
    _suggestionBatch = 0;
    if (_mode == SearchMode.online) {
      _onlineInput = draft;
    } else {
      _localInput = draft;
    }
    final input = mode == SearchMode.online ? _onlineInput : _localInput;
    _queryController.value = input.selection.isValid
        ? input
        : input.copyWith(
            selection: TextSelection.collapsed(offset: input.text.length));
    setState(() => _mode = mode);
    if (mode == SearchMode.online &&
        (_activeQuery.includeQuery.isNotEmpty || _hasSelectedBrowseChannel) &&
        (_onlineSourcesDirty ||
            _onlineQuery != _activeQuery.includeQuery ||
            controller.sources.isEmpty)) {
      _startOnlineSearch(_activeQuery);
    }
  }

  List<FeedSource> _defaultOnlineSources(String tagQuery) {
    final store = widget.sourcesStore;
    if (store == null) return const [];
    return store.prefs.buildTagSearchSources(tagQuery);
  }

  List<DiscoverSourceOption> _onlineSourceOptions({
    List<FeedSource>? activeSources,
    List<FeedItem>? loadedItems,
  }) {
    return collectOnlineTagSearchSourceOptions(
      prefs: widget.sourcesStore?.prefs,
      activeSources: activeSources ?? controller.sources,
      loadedItems: loadedItems ?? controller.allAllowedItems,
    );
  }

  bool get _hasSelectedBrowseChannel {
    if (_hanimeFacet.explicitlySelected(_selectedOnlineSources)) return true;
    if (_selectedOnlineSources.isEmpty) return false;
    final options = _onlineSourceOptions();
    return options.any(
      (o) =>
          _selectedOnlineSources.contains(o.key) && !o.isRemoteTagSearchChannel,
    );
  }

  void _startOnlineSearch(DiscoverTagQuery query) {
    _onlineSourcesDirty = false;
    final word = query.includeQuery;
    final hasBrowse = _hasSelectedBrowseChannel;
    if (word.isEmpty && !hasBrowse) {
      _danbooruFacet.applyFilterSort(null, showRank: false);
      _session.clear(update: () {
        setState(() => _onlineQuery = '');
      });
      return;
    }
    _session.start(
      sources: _buildOnlineSources(word),
      query: query,
      facets: _facets,
      update: () => setState(() => _onlineQuery = word),
    );
  }

  List<FeedSource> _buildOnlineSources(String word) {
    if (widget.onlineSourcesBuilder != null) {
      final hanimeEnabled = widget.sourcesStore?.prefs.enableHanime != false;
      final builtSources = widget.onlineSourcesBuilder!(word)
          .where((source) => hanimeEnabled || !source.id.usesHanimePlayer)
          .toList();
      final options = _onlineSourceOptions(activeSources: builtSources);
      final selectedOptions =
          options.where((o) => _selectedOnlineSources.contains(o.key)).toList();
      return _selectedOnlineSources.isEmpty
          ? builtSources
          : builtSources
              .where((s) => selectedOptions.any((o) => o.matchesFeedSource(s)))
              .toList();
    }
    if (_selectedOnlineSources.isEmpty) {
      return _defaultOnlineSources(word);
    }
    final store = widget.sourcesStore;
    if (store == null) return const [];
    final options = _onlineSourceOptions();
    final selectedOptions =
        options.where((o) => _selectedOnlineSources.contains(o.key)).toList();
    return store.prefs.buildSelectedOnlineSearchSources(
      word,
      selectedMatches: (s) =>
          selectedOptions.any((o) => o.matchesFeedSource(s)),
    );
  }

  void _setCollection(int? collectionId) {
    if (_collectionFilter == collectionId) return;
    setState(() => _collectionFilter = collectionId);
  }

  void _toggleSourceOption(DiscoverSourceOption option) {
    final target = _activeSelectedSources;
    setState(() {
      if (!target.remove(option.key)) {
        target.add(option.key);
      }
    });
    if (_mode == SearchMode.online &&
        (_activeQuery.includeQuery.isNotEmpty ||
            _hasSelectedBrowseChannel ||
            controller.sources.isNotEmpty)) {
      _startOnlineSearch(_activeQuery);
    }
  }

  void _clearActiveSources() {
    final target = _activeSelectedSources;
    if (target.isEmpty) return;
    setState(target.clear);
    if (_mode == SearchMode.online &&
        (_activeQuery.includeQuery.isNotEmpty ||
            controller.sources.isNotEmpty)) {
      _startOnlineSearch(_activeQuery);
    }
  }

  Future<void> _openFilterSheet([BuildContext? anchorContext]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final epoch = _privacyEpoch;
    final initialMode = _mode;
    final isOnline = _mode == SearchMode.online;
    final localItems = _filterAllowedLocalItems(
      _latestLocalItems ?? const <SavedItem>[],
    );
    final availableSources = isOnline
        ? _onlineSourceOptions()
        : collectLocalSourceOptions(
            localItems,
            prefs: widget.sourcesStore?.prefs,
          );

    final resolvedAnchor =
        anchorContext ?? _sourceAnchorKey.currentContext ?? context;

    final result = await showChannelFilterPopup<SearchFilterResult>(
      context: context,
      anchorContext: resolvedAnchor,
      builder: (popupContext) => ListenableBuilder(
          listenable: Listenable.merge(
              [_privacy, widget.customBlockedTagsStore, widget.sourcesStore]),
          builder: (context, _) => SearchFilterSheet(
                key: ValueKey(_privacyEpoch),
                isOnline: isOnline,
                initialQuery: isOnline
                    ? DiscoverTagQuery.parse(_queryController.text)
                    : _displayQuery,
                recommendedTags:
                    isOnline ? _onlineSuggestions : (_) => const [],
                recentTags: _recentIncludes(),
                localTags: visibleLocalTags(localItems,
                    nsfwFilter: _nsfwFilter,
                    blockedTagsStore: widget.customBlockedTagsStore),
                availableSources: availableSources,
                initialSelectedSources: Set.of(_activeSelectedSources),
                initialMedia: isOnline ? _mediaFilter : _localMedia,
                initialAspect: isOnline ? _aspectFilter : _localAspect,
                initialSort: isOnline ? _sortOrder : _localSort,
                initialDanbooruSort: isOnline ? _danbooruFacet.sort : null,
                initialShowDanbooruRank:
                    _danbooruFacet.initialShowRank(controller),
                initialHanime: _hanimeFacet.options,
                collections: _latestCollections,
                initialCollectionId: _collectionFilter,
              )),
    );

    if (result == null ||
        !mounted ||
        epoch != _privacyEpoch ||
        initialMode != _mode) {
      return;
    }
    final parsed = result.query;
    final normalized = isOnline
        ? parsed.normalized
        : LocalSearchQuery.parse(_queryController.text).withTags(parsed);
    _queryController.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );

    final target = _activeSelectedSources;
    final selectedSources =
        isOnline && widget.sourcesStore?.prefs.enableHanime == false
            ? result.selectedSources.difference({
                SourceId.hanime.name,
                SourceId.hanimeBookmarks.name,
              })
            : result.selectedSources;
    final sourcesChanged = !setEquals(target, selectedSources);
    final queryChanged = normalized != _activeQuery.normalized;
    if (!isOnline || queryChanged) _rememberRecent(normalized);
    final danbooruSort = _danbooruFacet.resolveFilterSort(
      isOnline: isOnline,
      selectedSources: selectedSources,
      query: parsed,
      requested: result.danbooruSort,
    );
    final danbooruChanged = isOnline &&
        _danbooruFacet.applyFilterSort(
          danbooruSort,
          showRank: result.showDanbooruRank,
        );
    final hanimeChanged = _hanimeFacet.applyFilterResult(
      isOnline: isOnline,
      selectedSources: selectedSources,
      next: result.hanime,
    );

    final sortChanged = isOnline &&
        (result.sort != _sortOrder ||
            result.media != _mediaFilter ||
            result.aspect != _aspectFilter);
    if (sortChanged) _session.resetPresentation();

    setState(() {
      if (isOnline) {
        _activeQuery = parsed;
        _mediaFilter = result.media;
        _aspectFilter = result.aspect;
        _sortOrder = result.sort;
      } else {
        _localMedia = result.media;
        _localAspect = result.aspect;
        _localSort = result.sort;
        _collectionFilter = result.collectionId;
      }
      if (sourcesChanged) _suggestionBatch = 0;
      target
        ..clear()
        ..addAll(selectedSources);
    });

    if (_mode == SearchMode.online) {
      if (parsed.includeQuery.isEmpty && !_hasSelectedBrowseChannel) {
        if (_onlineQuery.isNotEmpty || controller.sources.isNotEmpty) {
          _session.clear(update: () {
            setState(() => _onlineQuery = '');
          });
        }
      } else if (queryChanged ||
          sourcesChanged ||
          hanimeChanged ||
          danbooruChanged ||
          (_onlineQuery.isEmpty && controller.sources.isEmpty)) {
        _startOnlineSearch(parsed);
        if ((hanimeChanged || danbooruChanged) && _scroll.hasClients) {
          _scroll.jumpTo(0);
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return ChannelScaffold(
      title: topBarTitle('搜索', _scroll),
      onTopBarDoubleTap: _scrollToTop,
      actions: [
        nsfwTopBarAction(
          filter: _nsfwFilter,
          onChanged: (next) {
            if (!(_nsfwFilter == NsfwFilter.sfwOnly &&
                next == NsfwFilter.includeNsfw)) {
              _revealedSaved.value.clear();
            }
            _session.resetPresentation();
            setState(() => _nsfwFilter = next);
          },
        ),
      ],
      backdrop: const ChannelBackdrop(
        word: 'TAGS',
        subtitle: 'HAKO // TAG EXPLORER\nPIXIV · BOORU · LOCAL',
      ),
      body: FutureBuilder<SavedRepository>(
        future: _repository,
        builder: (bodyContext, snapshot) {
          if (snapshot.hasError) {
            return Padding(
              padding: EdgeInsets.only(top: channelTopInset(bodyContext)),
              child: const ChannelEmptyCard(
                code: 'Tags // ERROR',
                message: '收藏库打开失败，请稍后重试。',
              ),
            );
          }
          final repository = snapshot.data;
          if (repository == null) {
            return Padding(
              padding: EdgeInsets.only(top: channelTopInset(bodyContext)),
              child: const Center(
                child: CircularProgressIndicator.adaptive(),
              ),
            );
          }
          return _mode == SearchMode.local
              ? _buildLocalBody(bodyContext, repository)
              : OnlineSearchView(
                  host: this,
                  session: _session,
                  facets: _facets,
                  itemActions: _itemActions,
                  scroll: _scroll,
                  bottomInset: MediaQuery.paddingOf(bodyContext).bottom,
                  headerBuilder: () => _buildOnlineHeaderSlivers(bodyContext),
                  onOpenPixivLogin: widget.onOpenPixivLogin,
                  onOpenBrowser: widget.onOpenBrowser,
                  onOpenSources: widget.onOpenSources,
                  onVerifyHanime: widget.onVerifyHanime,
                );
        },
      ),
    );
  }

  List<Widget> _buildOnlineHeaderSlivers(BuildContext bodyContext) =>
      _buildHeaderSlivers(
        bodyContext,
        tagChips: _onlineSuggestions(_selectedOnlineSources),
        sourceOptions: _onlineSourceOptions(),
      );

  List<Widget> _onlineToolbars() {
    final slivers = <Widget>[];
    for (final facet in _facets) {
      final toolbar = facet.buildToolbar(this);
      if (toolbar != null) slivers.add(SliverToBoxAdapter(child: toolbar));
    }
    return slivers;
  }

  List<Widget> _buildHeaderSlivers(
    BuildContext bodyContext, {
    List<CollectionSummary> collections = const [],
    required List<String> tagChips,
    required List<DiscoverSourceOption> sourceOptions,
  }) {
    return SearchHeaderSlivers(
      mode: _mode,
      keyboardVisible: _keyboardVisible,
      query: _displayQuery,
      activeSourceKeys: _activeSelectedSources,
      searchController: _queryController,
      sourceAnchorKey: _sourceAnchorKey,
      scrollController: _scroll,
      collections: collections,
      tagChips: tagChips,
      sourceOptions: sourceOptions,
      recentQueries: _recent,
      canClearHistory: _canClearHistory,
      suggestionBatch: _suggestionBatch,
      showSuggestions: _queryController.text.trim().isEmpty &&
          (_mode == SearchMode.local ||
              (_onlineQuery.isEmpty && !_hasSelectedBrowseChannel)),
      onNextSuggestions: () => setState(() => _suggestionBatch++),
      onRecentSelected: (term) {
        if (_recent.contains(term)) _applyQueryText(term);
      },
      onClearRecent: _clearRecent,
      collectionFilter: _collectionFilter,
      nsfwFilter: _nsfwFilter,
      excludeColor: channelDanger,
      extraSlivers: _mode == SearchMode.online ? _onlineToolbars() : const [],
      onModeChanged: _switchMode,
      onOpenFilterSheet: (anchor) => _openFilterSheet(anchor),
      onSearchTextChanged: () => setState(() {}),
      onSubmit: _submitQuery,
      onClearQuery: _clearQuery,
      onCollectionChanged: _setCollection,
      onSourceToggled: _toggleSourceOption,
      onClearSources: _clearActiveSources,
      onTagTapped: _toggleTagChip,
      onTagLongPressed: _toggleExcludeChip,
      onRemoveIncludeTag: _removeIncludeTag,
      onRemoveExcludeTag: _removeExcludeTag,
      onResetFilters: _resetFilters,
      onNsfwReset: () {
        _revealedSaved.value.clear();
        setState(() => _nsfwFilter = NsfwFilter.sfwOnly);
      },
    ).build(bodyContext);
  }

  Widget _buildLocalBody(BuildContext bodyContext, SavedRepository repository) {
    final names = savedSourceNames(widget.sourcesStore?.prefs);
    return LocalSearchView(
      customSourceNames: names,
      repository: repository,
      scroll: _scroll,
      searchText: _queryController.text,
      nsfwFilter: _nsfwFilter,
      mediaFilter: _localMedia,
      aspectFilter: _localAspect,
      sortOrder: _localSort,
      selectedSourceKeys: _selectedLocalSources,
      collectionId: _collectionFilter,
      sourcesStore: widget.sourcesStore,
      blockedTagsStore: widget.customBlockedTagsStore,
      headerBuilder: (snapshot) => _buildHeaderSlivers(
        bodyContext,
        collections: snapshot.collections,
        tagChips: snapshot.tagChips,
        sourceOptions: snapshot.sourceOptions,
      ),
      itemBuilder: (context, item) =>
          _buildSavedCard(context, repository, item, names),
      onReset: _resetFilters,
      onMediaFilterChanged: (kind) => setState(() => _localMedia = kind),
      onCollectionsChanged: (collections) => _latestCollections = collections,
      onItemsLoaded: (items) =>
          _latestLocalItems = _filterAllowedLocalItems(items),
      onVisibleItemsChanged: (visible) {
        if (_revealedSaved.value.isNotEmpty) {
          _revealedSaved.value.retainAll(visible.map((item) => item.id));
        }
      },
    );
  }

  Widget _buildSavedCard(
    BuildContext context,
    SavedRepository repository,
    SavedItem item,
    Map<String, String> names,
  ) {
    final rating = ContentRating.values.byName(item.rating);
    final requiresBlur = ratingRequiresBlur(rating);
    ImageProvider<Object>? renderedFrame;
    return SensitiveRevealBuilder<int>(
      key: ValueKey('saved-${item.id}'),
      reveal: _revealedSaved,
      itemId: item.id,
      builder: (context, revealed) => SavedChannelCard(
        item: item,
        customSourceNames: names,
        aspectRatio: savedMediaCardAspectRatio(item),
        path: item.kind == MediaKind.video.name
            ? repository.thumbnailPathOf(item)
            : repository.filePathOf(item),
        blurred: requiresBlur && !revealed,
        revealed: revealed,
        rating: rating,
        motionTag: savedMotionTag(context, item, revealed),
        onRenderedFrame: (frame) => renderedFrame = frame,
        onTapWithBlurredMedia: (blurred) {
          if (!matchesSavedRating(item, _nsfwFilter,
              blockedTagsStore: widget.customBlockedTagsStore)) {
            _revealedSaved.revokeSilently(item.id);
          } else if (requiresBlur && blurred) {
            _revealedSaved.reveal(item.id);
          } else {
            showSavedItemDetail(
              context,
              repository: repository,
              item: item,
              sourcesStore: widget.sourcesStore,
              customBlockedTagsStore: widget.customBlockedTagsStore,
              onPlayVideo: widget.onPlayVideo,
              motionTag: savedMotionTag(context, item, revealed),
              motionFrame: renderedFrame,
            );
          }
        },
      ),
    );
  }
}
