import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../features/browser/browser_page.dart';
import '../features/browser/browser_start_preference.dart';
import '../features/discover/data/content_rules.dart';
import '../features/discover/data/pixiv_session_check.dart';
import '../features/discover/discover_page.dart';
import '../features/discover/library_download_executor.dart';
import '../features/discover/sources_store.dart';
import '../features/saved/data/browse_history_store.dart';
import '../features/saved/data/download_manager.dart';
import '../features/saved/data/saved_repository.dart';
import '../features/saved/saved_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/sources_settings_page.dart';
import '../shared/channel_style.dart'
    show HakoColors, channelAccent, channelCardBorder, channelCardColor;
import '../shared/onboarding_preference.dart';

/// 底部导航的四个主页面：发现、搜索、收藏库、设置。
///
/// 内置网页抓图作为「来源」能力的二级页面，从发现页空态或「设置 → 内容来源」进入。
/// 用 [IndexedStack] 保留每个页面的状态，切换标签时不会丢失滚动位置。
///
/// iOS 26 及以上用系统原生的液态玻璃标签栏，页面延伸到它下面；
/// 其他平台和更低的 iOS 版本仍用 Flutter 的底部导航。
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    this.onboardingPreference,
    this.sensitiveBlurStore,
  });

  final OnboardingPreference? onboardingPreference;
  final SensitiveBlurStore? sensitiveBlurStore;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _SelectTabIntent extends Intent {
  const _SelectTabIntent(this.index);
  final int index;
}

class _HomeShellState extends State<HomeShell> {
  static final List<_HomeShellState> _liveShells = <_HomeShellState>[];

  final GlobalKey _pagesKey = GlobalKey();
  int _index = 0;
  bool _openingBrowser = false;
  late final SourcesStore _sourcesStore = createDefaultSourcesStore(
    pluginDetailTagsAllowed: (tags) => _customBlockedTagsStore.loaded &&
        !tags.any(_customBlockedTagsStore.toRules().isBlocked),
  );
  late final CustomBlockedTagsStore _customBlockedTagsStore =
      createDefaultCustomBlockedTagsStore();
  LibraryDownloadExecutor? _downloadExecutor;

  void _attachDefaultExecutor() {
    final downloads = DownloadManager.shared;
    if (downloads.executor != null || _downloadExecutor != null) return;
    final executor = LibraryDownloadExecutor(
      sourcesStore: _sourcesStore,
      repository: defaultSavedRepository,
      customBlockedTagsStore: _customBlockedTagsStore,
    );
    _downloadExecutor = executor;
    downloads.executor = executor;
  }

  @override
  void initState() {
    super.initState();
    _liveShells.add(this);
    _customBlockedTagsStore.load();
    _sourcesStore.load();
    BrowseHistoryStore.shared.load();
    // 下载管理页的继续 / 重试 / 全部恢复都走默认执行器，复用详情页的安全保存链路。
    _attachDefaultExecutor();
    DownloadManager.shared.load();
  }

  @override
  void dispose() {
    _liveShells.remove(this);
    final executor = _downloadExecutor;
    if (executor != null) {
      final wasActive = identical(DownloadManager.shared.executor, executor);
      if (wasActive) {
        DownloadManager.shared.executor = null;
      }
      executor.close();
      _downloadExecutor = null;
      if (wasActive && _liveShells.isNotEmpty) {
        _liveShells.last._attachDefaultExecutor();
      }
    }
    _sourcesStore.dispose();
    _customBlockedTagsStore.dispose();
    super.dispose();
  }

  Future<void> _openBrowser({String? initialUrl}) async {
    if (_openingBrowser) return;
    _openingBrowser = true;
    try {
      var startBlank = false;
      if (initialUrl == null) {
        final preference = BrowserStartPreference.shared;
        await preference.load();
        startBlank = preference.openBlank;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => BrowserPage(
            initialUrl: initialUrl,
            startBlank: startBlank,
            sourcesStore: _sourcesStore,
            customBlockedTagsStore: _customBlockedTagsStore,
          ),
        ),
      );
    } finally {
      _openingBrowser = false;
    }
  }

  void _openPixivLogin() {
    _openBrowser(initialUrl: pixivLoginUrl);
  }

  void _openSources() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SourcesSettingsPage(store: _sourcesStore),
      ),
    );
  }

  void _select(int value) {
    if (_index == value) return;
    setState(() => _index = value);
  }

  Widget _buildChannelNavigationBar(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final cardColor = channelCardColor(brightness);
    final borderColor = channelCardBorder(brightness);
    final indicatorColor =
        channelAccent.withValues(alpha: isDark ? 0.22 : 0.16);
    final unselectedColor = theme.colorScheme.onSurfaceVariant.withValues(
      alpha: isDark ? 0.72 : 0.80,
    );

    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: borderColor, width: 0.75),
        ),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 68,
          backgroundColor: cardColor,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          indicatorColor: indicatorColor,
          indicatorShape: const StadiumBorder(),
          overlayColor: WidgetStatePropertyAll(
            channelAccent.withValues(alpha: 0.10),
          ),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              size: 22,
              color: selected
                  ? HakoColors.accentText(brightness)
                  : unselectedColor,
            );
          }),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? HakoColors.accentText(brightness)
                  : unselectedColor,
            );
          }),
        ),
        child: NavigationBar(
          // 只过渡选中指示器；正文沿用同一 IndexedStack，不重建或横移页面。
          animationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          selectedIndex: _index,
          onDestinationSelected: _select,
          backgroundColor: cardColor,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          elevation: 0,
          indicatorColor: indicatorColor,
          indicatorShape: const StadiumBorder(),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore),
              label: '发现',
            ),
            NavigationDestination(
              icon: Icon(Icons.search),
              selectedIcon: Icon(Icons.search),
              label: '搜索',
            ),
            NavigationDestination(
              icon: Icon(Icons.bookmark_outline),
              selectedIcon: Icon(Icons.bookmark),
              label: '收藏库',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRail(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: BoxDecoration(
          border: Border(
              right: BorderSide(
                  color: channelCardBorder(brightness), width: 0.75))),
      child: NavigationRail(
        backgroundColor: channelCardColor(brightness),
        selectedIndex: _index,
        onDestinationSelected: _select,
        labelType: NavigationRailLabelType.all,
        useIndicator: true,
        indicatorColor: channelAccent.withValues(
            alpha: brightness == Brightness.dark ? 0.22 : 0.16),
        selectedIconTheme:
            IconThemeData(color: HakoColors.accentText(brightness)),
        selectedLabelTextStyle: TextStyle(
          color: HakoColors.accentText(brightness),
          fontWeight: FontWeight.w700,
        ),
        destinations: const [
          NavigationRailDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore),
              label: Text('发现')),
          NavigationRailDestination(
              icon: Icon(Icons.search),
              selectedIcon: Icon(Icons.search),
              label: Text('搜索')),
          NavigationRailDestination(
              icon: Icon(Icons.bookmark_outline),
              selectedIcon: Icon(Icons.bookmark),
              label: Text('收藏库')),
          NavigationRailDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: Text('设置')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final initialNsfwFilter = widget.onboardingPreference?.hideAdult == false
        ? NsfwFilter.includeNsfw
        : NsfwFilter.sfwOnly;
    final pages = <Widget>[
      DiscoverPage(
        initialNsfwFilter: initialNsfwFilter,
        sourcesStore: _sourcesStore,
        customBlockedTagsStore: _customBlockedTagsStore,
        onOpenBrowser: _openBrowser,
        onOpenPixivLogin: _openPixivLogin,
        onOpenSources: _openSources,
      ),
      SearchPage(
        initialNsfwFilter: initialNsfwFilter,
        sourcesStore: _sourcesStore,
        customBlockedTagsStore: _customBlockedTagsStore,
        onOpenBrowser: _openBrowser,
        onOpenPixivLogin: _openPixivLogin,
        onOpenSources: _openSources,
      ),
      SavedPage(
        initialNsfwFilter: initialNsfwFilter,
        sourcesStore: _sourcesStore,
        customBlockedTagsStore: _customBlockedTagsStore,
      ),
      SettingsPage(
        sourcesStore: _sourcesStore,
        customBlockedTagsStore: _customBlockedTagsStore,
        sensitiveBlurStore: widget.sensitiveBlurStore,
        onOpenBrowser: _openBrowser,
      ),
    ];
    // 只认 iOS：包的 shouldUseNativeGlass 在 macOS 26 以上也是 true，
    // 在 Mac 上跑 flutter test 时会误走原生栏。
    final nativeGlass = PlatformVersion.isIOS26OrLater;
    final wide = !nativeGlass && MediaQuery.sizeOf(context).width >= 768;
    final stack = IndexedStack(key: _pagesKey, index: _index, children: pages);
    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        for (var i = 0; i < 4; i++) ...{
          SingleActivator(
              [
                LogicalKeyboardKey.digit1,
                LogicalKeyboardKey.digit2,
                LogicalKeyboardKey.digit3,
                LogicalKeyboardKey.digit4
              ][i],
              control: true): _SelectTabIntent(i),
          SingleActivator(
              [
                LogicalKeyboardKey.digit1,
                LogicalKeyboardKey.digit2,
                LogicalKeyboardKey.digit3,
                LogicalKeyboardKey.digit4
              ][i],
              meta: true): _SelectTabIntent(i),
        },
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _SelectTabIntent:
              CallbackAction<_SelectTabIntent>(onInvoke: (intent) {
            if (FocusManager.instance.primaryFocus?.context?.widget
                is EditableText) {
              return null;
            }
            _select(intent.index);
            return null;
          }),
        },
        child: Focus(
            autofocus: true,
            child: Scaffold(
              extendBody: nativeGlass,
              body: Row(
                children: [
                  if (wide) _buildRail(context),
                  Expanded(
                    key: const ValueKey('home-pages'),
                    child: stack,
                  ),
                ],
              ),
              bottomNavigationBar: wide
                  ? null
                  : nativeGlass
                      ? CNTabBar(
                          currentIndex: _index,
                          onTap: _select,
                          tint: channelAccent,
                          // 包默认的图标是 24pt，比系统标签栏的图标大一圈，压到文字上；
                          // 按系统标签栏的图标量下来是 18pt 左右。
                          iconSize: 18,
                          items: const [
                            CNTabBarItem(
                              label: '发现',
                              icon: CNSymbol('safari'),
                              activeIcon: CNSymbol('safari.fill'),
                            ),
                            CNTabBarItem(
                              label: '搜索',
                              icon: CNSymbol('magnifyingglass'),
                              activeIcon: CNSymbol('magnifyingglass'),
                            ),
                            CNTabBarItem(
                              label: '收藏库',
                              icon: CNSymbol('bookmark'),
                              activeIcon: CNSymbol('bookmark.fill'),
                            ),
                            CNTabBarItem(
                              label: '设置',
                              icon: CNSymbol('gearshape'),
                              activeIcon: CNSymbol('gearshape.fill'),
                            ),
                          ],
                        )
                      : _buildChannelNavigationBar(context),
            )),
      ),
    );
  }
}
