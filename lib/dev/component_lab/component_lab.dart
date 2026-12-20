import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../features/discover/data/feed_source.dart';
import '../../features/discover/discover_tag_query.dart';
import '../../features/discover/feed_controller.dart';
import '../../features/discover/feed_source_failures.dart';
import '../../features/discover/model/feed_item.dart';
import '../../features/discover/model/source_capabilities.dart';
import '../../features/discover/widgets/discover_tag_bar.dart';
import '../../features/settings/widgets/settings_components.dart';
import '../../shared/channel/channel_media_filter_bar.dart';
import '../../shared/channel/channel_scaffold.dart';
import '../../shared/channel_filter_popup.dart';
import '../../shared/channel_style.dart';
import '../../shared/filters/source_picker.dart';
import '../../shared/filters/tag_chip.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/media/channel_media_detail.dart';
import '../../shared/media/translation_scope.dart';

enum LabPreviewState {
  ready('就绪'),
  loading('加载中'),
  empty('空列表'),
  error('加载失败'),
  concealed('敏感遮盖'),
  sourceFailures('来源失败');

  const LabPreviewState(this.label);
  final String label;
}

/// 离线失败来源：只用于 Component Lab 展示登录恢复与重试状态。
class _LabFailingSource extends FeedSource {
  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'lab-pixiv';

  @override
  String get displayName => '示例 Pixiv 频道';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsRemoteTagSearch: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    throw const FeedSourceException('lab fixture failure', httpStatus: 401);
  }
}

class _LabTranslation extends DetailTranslationController {
  @override
  bool get enabled => true;

  @override
  int get revision => 0;

  @override
  Future<List<String>> translate(List<String> texts, String target) async =>
      [for (final text in texts) '[$target] $text'];
}

/// A standalone preview. Nothing here instantiates the production shell,
/// feed controllers, database or account adapters.
class HakoComponentLab extends StatefulWidget {
  const HakoComponentLab({super.key});

  @override
  State<HakoComponentLab> createState() => _HakoComponentLabState();
}

class _HakoComponentLabState extends State<HakoComponentLab> {
  final _translation = _LabTranslation();
  bool _dark = false;
  double _width = 390;
  double _textScale = 1;
  MediaKind? _media;
  LabPreviewState _state = LabPreviewState.ready;
  Set<String> _selectedSources = const {};
  bool _tagSelected = false;
  bool _tagExcluded = false;
  final TextEditingController _labTagController = TextEditingController();
  DiscoverTagQuery _labQuery = const DiscoverTagQuery();
  bool _labSwitch = true;
  bool _labCleared = false;
  late final FeedController _failureController =
      FeedController(sources: [_LabFailingSource()]);

  @override
  void initState() {
    super.initState();
    unawaited(_failureController.refresh().then((_) {
      if (mounted) setState(() {});
    }));
  }

  @override
  void dispose() {
    _translation.dispose();
    _labTagController.dispose();
    _failureController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hako Component Lab',
      debugShowCheckedModeBanner: false,
      theme: HakoTheme.build(Brightness.light),
      darkTheme: HakoTheme.build(Brightness.dark),
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      builder: (_, child) => DetailTranslationHost(
        controller: _translation,
        child: child!,
      ),
      home: Builder(builder: _buildLab),
    );
  }

  Widget _buildLab(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: useGlassTopBar,
      appBar: glassAwareAppBar(
        context,
        title: const Text('Hako Component Lab'),
        actions: [
          TopBarAction(
            tooltip: '切换主题',
            icon: _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            symbol: _dark ? 'sun.max' : 'moon',
            onPressed: () => setState(() => _dark = !_dark),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ChannelBackdrop(
            word: 'LAB',
            subtitle: 'HAKO // COMPONENT LAB\nOFFLINE FIXTURES',
          ),
          SafeArea(
            child: SingleChildScrollView(
              primary: false,
              padding:
                  EdgeInsets.fromLTRB(12, useGlassTopBar ? 56 : 12, 12, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 824),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _controls(context),
                      const SizedBox(height: 12),
                      Center(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: _width,
                            child: MediaQuery(
                              data: MediaQuery.of(context).copyWith(
                                textScaler: TextScaler.linear(_textScale),
                              ),
                              child: Builder(builder: _preview),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls(BuildContext context) {
    return _Panel(
      child: Wrap(
        spacing: 20,
        runSpacing: 4,
        children: [
          _choice<double>(
            label: '预览宽度',
            value: _width,
            values: {320: '320 dp', 390: '390 dp', 768: '768 dp'},
            onChanged: (value) => setState(() => _width = value),
          ),
          _choice<double>(
            label: '文字缩放',
            value: _textScale,
            values: {1: '100%', 1.3: '130%', 1.6: '160%'},
            onChanged: (value) => setState(() => _textScale = value),
          ),
          _choice<LabPreviewState>(
            label: '预览状态',
            value: _state,
            values: {
              for (final state in LabPreviewState.values) state: state.label
            },
            onChanged: (value) => setState(() => _state = value),
          ),
        ],
      ),
    );
  }

  Widget _choice<T extends Object>({
    required String label,
    required T value,
    required Map<T, String> values,
    required ValueChanged<T> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: 8),
        DropdownButton<T>(
          value: value,
          items: [
            for (final option in values.entries)
              DropdownMenuItem(value: option.key, child: Text(option.value)),
          ],
          onChanged: (selected) {
            if (selected != null) onChanged(selected);
          },
        ),
      ],
    );
  }

  Widget _preview(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final kind = _media;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('01 / TOKENS', style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Swatch(color: channelAccent, label: 'Accent'),
                  _Swatch(color: channelDanger, label: 'Danger'),
                  _Swatch(
                      color: channelBackground(brightness), label: 'Backdrop'),
                  _Swatch(color: channelCardColor(brightness), label: 'Card'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('02 / CONTROLS', style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  const ChannelAvatar(name: 'Hako'),
                  const ChannelPillBadge(label: 'Sample'),
                  TagChip(
                    tag: '样例',
                    included: _tagSelected,
                    excluded: _tagExcluded,
                    onTap: () => setState(() {
                      _tagExcluded = false;
                      _tagSelected = !_tagSelected;
                    }),
                    onLongPress: () => setState(() {
                      _tagSelected = false;
                      _tagExcluded = !_tagExcluded;
                    }),
                  ),
                  Builder(
                    builder: (anchor) => OutlinedButton(
                      style: channelSecondaryButtonStyle(context),
                      onPressed: () => _showSources(anchor),
                      child: Text('来源选择 (${_selectedSources.length})'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ChannelFilterBubble(
                selected: kind,
                onChanged: (value) => setState(() => _media = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('03 / MEDIA', style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              switch (_state) {
                LabPreviewState.loading => const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(semanticsLabel: '加载中'),
                    ),
                  ),
                LabPreviewState.empty => const ChannelEmptyCard(
                    code: 'EMPTY',
                    message: '没有媒体可显示',
                  ),
                LabPreviewState.error => ChannelEmptyCard(
                    code: 'ERROR',
                    message: '示例媒体加载失败',
                    action: OutlinedButton(
                      onPressed: () =>
                          setState(() => _state = LabPreviewState.ready),
                      child: const Text('重试'),
                    ),
                  ),
                LabPreviewState.ready ||
                LabPreviewState.concealed =>
                  _mediaPreview(context, kind),
                LabPreviewState.sourceFailures => ListenableBuilder(
                    listenable: _failureController,
                    builder: (context, _) => FeedSourceFailures(
                      controller: _failureController,
                      onOpenPixivLogin: () {},
                    ),
                  ),
              },
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('04 / SETTINGS', style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              SettingsCard(
                code: 'Lab.',
                title: '设置组件样例',
                children: [
                  SettingsRow(
                    icon: Icons.tune,
                    title: '可交互行',
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => const SettingsSubpage(
                          title: '设置二级页样例',
                          word: 'LAB',
                          subtitle: 'SETTINGS',
                          slivers: [
                            SliverToBoxAdapter(
                              child: SettingsNote('此处仅预览二级标题与返回。'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SettingsRowDivider(),
                  const SettingsReadout(
                    icon: Icons.data_usage,
                    title: '只读读数',
                    reading: '12.3 MB',
                  ),
                  const SettingsRowDivider(),
                  SettingsSwitchRow(
                    icon: Icons.blur_on_outlined,
                    title: '开关行',
                    subtitle: _labSwitch ? '已开启' : '已关闭',
                    value: _labSwitch,
                    onChanged: (value) => setState(() => _labSwitch = value),
                  ),
                  const SettingsRowDivider(),
                  SettingsRow(
                    icon: Icons.cached,
                    title: '样例缓存',
                    reading: _labCleared ? '0 B' : '2.5 MB',
                    trailing: SettingsAction(
                      label: _labCleared ? '重置' : '清除',
                      tooltip: _labCleared ? '重置样例缓存' : '清除样例缓存',
                      danger: !_labCleared,
                      onPressed: () =>
                          setState(() => _labCleared = !_labCleared),
                    ),
                  ),
                ],
              ),
              const SettingsNote('仅用于预览，不会改动实际数据。'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('05 / TAG BAR', style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              DiscoverTagBar(
                controller: _labTagController,
                activeQuery: _labQuery,
                selectedSources: const {},
                onRemoveSource: (_) {},
                popularTags: const ['original', 'landscape', 'sketch'],
                onFilter: (_) => _labNotice('画幅和排序仅在发现页打开。'),
                onClearSource: () {},
                onSubmit: (raw) =>
                    setState(() => _labQuery = DiscoverTagQuery.parse(raw)),
                onTapChip: (tag) => setState(() {
                  final includes = List<String>.of(_labQuery.includeTags);
                  final excludes = List<String>.of(_labQuery.excludeTags);
                  if (!includes.remove(tag)) {
                    excludes.remove(tag);
                    includes.add(tag);
                  }
                  _labQuery = DiscoverTagQuery(
                    includeTags: includes,
                    excludeTags: excludes,
                    orGroups: _labQuery.orGroups,
                  );
                }),
                onLongPressChip: (tag) => setState(() {
                  final includes = List<String>.of(_labQuery.includeTags)
                    ..remove(tag);
                  final excludes = List<String>.of(_labQuery.excludeTags);
                  if (!excludes.remove(tag)) excludes.add(tag);
                  _labQuery = DiscoverTagQuery(
                    includeTags: includes,
                    excludeTags: excludes,
                    orGroups: _labQuery.orGroups,
                  );
                }),
                onRemoveInclude: (tag) => setState(() {
                  _labQuery = DiscoverTagQuery(
                    includeTags:
                        _labQuery.includeTags.where((t) => t != tag).toList(),
                    excludeTags: _labQuery.excludeTags,
                    orGroups: _labQuery.orGroups,
                  );
                }),
                onRemoveExclude: (tag) => setState(() {
                  _labQuery = DiscoverTagQuery(
                    includeTags: _labQuery.includeTags,
                    excludeTags:
                        _labQuery.excludeTags.where((t) => t != tag).toList(),
                    orGroups: _labQuery.orGroups,
                  );
                }),
                onClear: () {
                  _labTagController.clear();
                  setState(() => _labQuery = const DiscoverTagQuery());
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('06 / DETAIL ACTIONS',
                  style: channelMono(context, size: 12)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    style: channelSecondaryButtonStyle(context),
                    onPressed: () => _showDetailSample(context),
                    child: const Text('打开详情动作样例'),
                  ),
                  OutlinedButton(
                    style: channelSecondaryButtonStyle(context),
                    onPressed: () =>
                        _showDetailSample(context, disableActions: true),
                    child: const Text('禁用动作样例'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('07 / DISCOVER', style: channelMono(context, size: 12)),
        const SizedBox(height: 8),
        ClipRect(
          child: SizedBox(
            height: 420,
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              removeBottom: true,
              child: _DiscoveryHeaderSample(
                sourceLabel: switch (_selectedSources.length) {
                  0 => '全部来源',
                  1 => switch (_selectedSources.single) {
                      'image' => '示例图源',
                      'video' => '示例视频源',
                      _ => '示例订阅 · 关注的频道',
                    },
                  final count => '$count 个来源',
                },
                onSources: _showSources,
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _labNotice(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  void _showDetailSample(
    BuildContext context, {
    bool disableActions = false,
  }) {
    showChannelMediaDetail(
      context,
      ChannelMediaDetail(
        isVideo: false,
        authorName: 'Hako Lab',
        sourceLabel: 'Fixture',
        pageUrl: 'https://fixture.invalid/lab/detail',
        title: '详情动作布局样例',
        publishedAtText: '2026-03-14',
        tags: const ['sample', 'offline'],
        preview: const ColoredBox(
          color: Color(0xFF49626C),
          child: SizedBox(height: 120),
        ),
        actions: [
          MediaDetailAction(
            id: 'primary',
            label: '主要动作',
            icon: Icons.bookmark_add_outlined,
            role: MediaDetailActionRole.primary,
            onPressed: disableActions ? null : () {},
          ),
          MediaDetailAction(
            id: 'secondary',
            label: '次要动作',
            icon: Icons.open_in_new,
            role: MediaDetailActionRole.secondary,
            onPressed: disableActions ? null : () {},
          ),
          MediaDetailAction(
            id: 'destructive',
            label: '破坏性动作',
            icon: Icons.delete_outline,
            role: MediaDetailActionRole.destructive,
            onPressed: disableActions ? null : () {},
          ),
          MediaDetailAction(
            id: 'disabled',
            label: '禁用动作',
            onPressed: null,
          ),
        ],
      ),
    );
  }

  Widget _mediaPreview(BuildContext context, MediaKind? kind) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 460 && kind == null;
        final mediaWidth =
            twoColumns ? (constraints.maxWidth - 10) / 2 : constraints.maxWidth;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (kind != MediaKind.video)
              SizedBox(width: mediaWidth, child: _mediaCard(context, false)),
            if (kind != MediaKind.image)
              SizedBox(width: mediaWidth, child: _mediaCard(context, true)),
          ],
        );
      },
    );
  }

  Widget _mediaCard(BuildContext context, bool video) {
    final concealed = _state == LabPreviewState.concealed;
    return ChannelMediaCard(
      isVideo: video,
      aspectRatio: video ? 1.55 : 1,
      // Fixtures are pure widgets, so no preview state accesses the network.
      media: ColoredBox(
        color: video ? const Color(0xFF28474A) : const Color(0xFF49626C),
        child: Center(
          child: Icon(
            video ? Icons.play_circle_outline : Icons.landscape_outlined,
            size: 48,
            color: Colors.white,
            semanticLabel: video ? '视频示例' : '图片示例',
          ),
        ),
      ),
      authorName: 'Hako Lab',
      sourceLabel: 'Fixture',
      title: video ? '离线视频封面' : '离线图片样例',
      metaRight: video ? '00:24' : null,
      sensitive: concealed,
      badgeLabel: concealed ? '敏感' : null,
      blurred: concealed,
      onTap: () => ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('仅预览，不打开外部媒体')),
      ),
    );
  }

  Future<void> _showSources(BuildContext anchor) async {
    final draft = Set<String>.of(_selectedSources);
    final result = await showChannelFilterPopup<Set<String>>(
      context: anchor,
      anchorContext: anchor,
      builder: (popup) => StatefulBuilder(
        builder: (context, update) => ChannelFilterPanel(
          title: '来源预览',
          body: SourcePicker<String>(
            root: 'all',
            levelBuilder: (level) {
              SourcePickerEntry<String> option(String key, String label) =>
                  SourcePickerEntry.option(
                    label: label,
                    selected: draft.contains(key),
                    onTap: () => update(() {
                      if (!draft.add(key)) draft.remove(key);
                    }),
                  );
              return switch (level) {
                'branches' => SourcePickerLevel(
                    parent: 'all',
                    title: '示例订阅',
                    entries: [option('following', '示例关注')],
                  ),
                _ => SourcePickerLevel(
                    entries: [
                      option('image', '示例图源'),
                      option('video', '示例视频源'),
                      SourcePickerEntry.branch(
                        label: '示例订阅',
                        next: 'branches',
                        count: draft.contains('following') ? 1 : 0,
                      ),
                    ],
                  ),
              };
            },
          ),
          footer: Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => Navigator.of(popup).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(popup).pop(Set<String>.of(draft)),
                child: const Text('应用'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      setState(() => _selectedSources = result);
    }
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: channelCardColor(brightness),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: channelCardBorder(brightness)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: child,
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
        avatar: DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        label: Text(label),
      );
}

/// 有独立滚动区域的离线样稿。动作只作用于样稿数据和 Lab 的来源选择。
class _DiscoveryHeaderSample extends StatefulWidget {
  const _DiscoveryHeaderSample({
    required this.sourceLabel,
    required this.onSources,
  });

  final String sourceLabel;
  final ValueChanged<BuildContext> onSources;

  @override
  State<_DiscoveryHeaderSample> createState() => _DiscoveryHeaderSampleState();
}

class _DiscoveryHeaderSampleState extends State<_DiscoveryHeaderSample> {
  final _scroll = NotifyingScrollController();
  final _text = TextEditingController();
  final _filterBarKey = GlobalKey();
  MediaKind? _selected;
  bool _wideOnly = false;
  bool _conceal = false;
  int _batch = 0;
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (var i = 1; i <= 24; i++)
        if ((_selected == null || (_selected == MediaKind.image) == i.isOdd) &&
            (!_wideOnly || i % 3 == 0))
          '${i.isOdd ? "图片" : "视频"} · ${i % 3 == 0 ? "横屏" : "竖屏"} ${24 * _batch + i}',
    ].where((row) => row.contains(_query)).toList();

    return ChannelScaffold(
      title: topBarTitle('发现', _scroll),
      onTopBarDoubleTap: () => _scroll.jumpTo(0),
      actions: [
        TopBarActionGroup(
          actions: [
            TopBarAction(
              tooltip: _conceal ? '显示示例内容' : '隐藏示例内容',
              icon: _conceal
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              symbol: _conceal ? 'eye.slash' : 'eye',
              onPressed: () => setState(() => _conceal = !_conceal),
            ),
            TopBarAction(
              tooltip: '更换示例内容',
              icon: Icons.refresh,
              symbol: 'arrow.clockwise',
              onPressed: () => setState(() => _batch++),
            ),
          ],
        ),
      ],
      body: Builder(
        builder: (bodyContext) => TopScrollEdge(
          controller: _scroll,
          showAfter: largeTitleHeight,
          child: ChannelMediaViewport(
            child: ChannelFilterBubbleOverlay(
              controller: _scroll,
              filterBarKey: _filterBarKey,
              selected: _selected,
              onChanged: (kind) => setState(() => _selected = kind),
              child: CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (useGlassTopBar)
                    LargeTitleSliver(title: '发现', controller: _scroll)
                  else
                    SliverToBoxAdapter(
                      child: SizedBox(height: channelTopInset(bodyContext)),
                    ),
                  ChannelMediaFilterSliver(
                    child: ChannelMediaFilterBar(
                      key: _filterBarKey,
                      selected: _selected,
                      onChanged: (kind) => setState(() => _selected = kind),
                      leading: ChannelSourceSummary(
                        label: widget.sourceLabel,
                        onPressed: widget.onSources,
                      ),
                    ),
                  ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: ChannelFilterField(
                    controller: _text,
                    hintText: '在当前频道筛选标签',
                    filterIcon: Icons.filter_list_rounded,
                    filterTooltip: _wideOnly ? '取消横屏筛选' : '仅看横屏示例',
                    filterActive: _wideOnly,
                    onFilter: (_) => setState(() => _wideOnly = !_wideOnly),
                    onSubmitted: (value) =>
                        setState(() => _query = value.trim()),
                    onClear: () {
                      _text.clear();
                      setState(() => _query = '');
                    },
                  ),
                ),
              ),
              if (rows.isEmpty)
                const SliverToBoxAdapter(
                  child: ChannelEmptyCard(code: 'EMPTY', message: '没有匹配的示例'),
                )
              else
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                    child: _Panel(child: Text(_conceal ? '已隐藏' : rows[i])),
                  ),
                ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}
