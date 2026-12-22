import 'package:flutter/foundation.dart' show listEquals;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../browser/browser_page.dart';
import '../browser/source_web_session.dart';
import '../discover/data/custom_booru_source.dart';
import '../discover/data/pixiv_session_check.dart';
import '../discover/data/pixiv_webview_fetcher.dart';
import '../discover/data/plugins/install/source_installations.dart';
import '../discover/data/plugins/network/plugin_transport.dart';
import '../discover/sources_store.dart';
import 'widgets/settings_components.dart';

/// 发现页订阅源配置子页：按「总览 + 画师与创作者 / Pixiv / 内置内容源 / 扩展来源与插件」
/// 四个分区整合全部订阅源、会话与插件设置。
class SourcesSettingsPage extends StatefulWidget {
  const SourcesSettingsPage({
    super.key,
    required this.store,
    this.clearWebSession = clearSourceWebSession,
  });

  final SourcesStore store;
  final Future<bool> Function(SourceSessionSite) clearWebSession;

  @override
  State<SourcesSettingsPage> createState() => _SourcesSettingsPageState();
}

class _SourcesSettingsPageState extends State<SourcesSettingsPage> {
  late bool _hanimeEnabled;
  late bool _sakugaEnabled;
  late bool _danbooruEnabled;
  late final TextEditingController _sakugaTags;
  late final TextEditingController _danbooruTags;
  late final TextEditingController _blueskyHandles;
  late final TextEditingController _artistUrlInput;
  late final TextEditingController _xMirrorHost;
  late List<CustomSourceConfig> _customSources;
  late List<FollowedArtist> _followedArtists;
  late bool _pixivFollowLatest;
  late bool _pixivTop;
  late bool _pixivRanking;
  late bool _pixivRankingR18;
  late PixivRankingMode _pixivRankingMode;
  String? _artistInputError;
  SourceSessionSite? _clearingSession;
  bool _handlingPop = false;
  bool _pluginBusy = false;
  String? _pluginError;
  late final TextEditingController _pluginAddress;
  late bool _xChannelExpanded;
  late bool _pixivChannelsExpanded;
  late bool _blueskyExpanded;

  @override
  void initState() {
    super.initState();
    final p = widget.store.prefs;
    _hanimeEnabled = p.enableHanime;
    _sakugaEnabled = p.enableSakugabooru;
    _danbooruEnabled = p.enableDanbooru;
    _sakugaTags = TextEditingController(text: p.sakugabooruTags);
    _danbooruTags = TextEditingController(text: p.danbooruTags);
    _blueskyHandles = TextEditingController(text: p.blueskyHandles.join(', '));
    _artistUrlInput = TextEditingController();
    _xMirrorHost = TextEditingController(text: p.xMirrorHost);
    _customSources = List<CustomSourceConfig>.of(p.customSources);
    _followedArtists = List<FollowedArtist>.of(p.followedArtists);
    _pixivFollowLatest = p.enablePixivFollowLatest;
    _pixivTop = p.enablePixivTop;
    _pixivRanking = p.enablePixivRanking;
    _pixivRankingR18 = p.enablePixivRankingR18;
    _pixivRankingMode = p.pixivRankingMode;
    _pluginAddress = TextEditingController();
    _xChannelExpanded = p.hasXSession || p.xMirrorHost.trim().isNotEmpty;
    _pixivChannelsExpanded = p.hasPixivSession;
    _blueskyExpanded = p.blueskyHandles.isNotEmpty;
  }

  @override
  void dispose() {
    _sakugaTags.dispose();
    _danbooruTags.dispose();
    _blueskyHandles.dispose();
    _artistUrlInput.dispose();
    _xMirrorHost.dispose();
    _pluginAddress.dispose();
    super.dispose();
  }

  SourcesPreferences _buildPreferences() {
    final handles = _blueskyHandles.text
        .split(RegExp(r'[,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return widget.store.prefs.copyWith(
      enableHanime: _hanimeEnabled,
      enableSakugabooru: _sakugaEnabled,
      sakugabooruTags: _sakugaTags.text.trim(),
      enableDanbooru: _danbooruEnabled,
      danbooruTags: _danbooruTags.text.trim(),
      blueskyHandles: handles,
      customSources: List<CustomSourceConfig>.unmodifiable(_customSources),
      followedArtists: List<FollowedArtist>.unmodifiable(_followedArtists),
      xMirrorHost: _xMirrorHost.text.trim(),
      enablePixivFollowLatest: _pixivFollowLatest,
      enablePixivTop: _pixivTop,
      enablePixivRanking: _pixivRanking,
      enablePixivRankingR18: _pixivRankingR18,
      pixivRankingMode: _pixivRankingMode,
    );
  }

  int _enabledSourceCount(List<InstalledSource> plugins) {
    final draft = _buildPreferences();
    var count = 0;
    if (draft.enableHanime) count++;
    if (draft.enableSakugabooru) count++;
    if (draft.enableDanbooru) count++;
    if (draft.hasPixivSession) {
      if (draft.enablePixivFollowLatest) count++;
      if (draft.enablePixivTop) count++;
      if (draft.enablePixivRanking) count++;
    }
    count += draft.blueskyHandles.length;
    count += draft.followedArtists.where((a) => a.enabled).length;
    count += draft.customSources.where((s) => s.enabled).length;
    count += plugins.where((p) => p.enabled).length;
    return count;
  }

  void _enableAllPixivChannels() {
    setState(() {
      _pixivFollowLatest = true;
      _pixivTop = true;
      _pixivRanking = true;
    });
  }

  Future<void> _addFollowedArtist() async {
    final raw = _artistUrlInput.text.trim();
    final parsed = parseArtistProfileUrl(raw);
    if (parsed == null) {
      setState(() {
        _artistInputError = '不支持该链接，仅识别 X / Pixiv / Bluesky / Booru 主页。';
      });
      return;
    }
    if (_followedArtists.any((a) => a.id == parsed.id)) {
      setState(() => _artistInputError = '已关注：${parsed.displayBadge}');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _artistInputError = null;
      _followedArtists.insert(0, parsed);
      _artistUrlInput.clear();
    });
    await _persistArtists();
    _showSaveFeedback('已关注 ${parsed.displayBadge}');
  }

  Future<void> _toggleFollowedArtist(String id, bool enabled) async {
    final index = _followedArtists.indexWhere((a) => a.id == id);
    if (index < 0) return;
    setState(() {
      _followedArtists[index] =
          _followedArtists[index].copyWith(enabled: enabled);
    });
    await _persistArtists();
  }

  Future<void> _deleteFollowedArtist(String id) async {
    setState(() {
      _followedArtists.removeWhere((a) => a.id == id);
    });
    await _persistArtists();
  }

  Future<void> _openLoginBrowser(String url) async {
    if (_clearingSession != null) return;
    final before = widget.store.prefs;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserPage(
          sourcesStore: widget.store,
          initialUrl: url,
        ),
      ),
    );
    if (!mounted) return;
    final p = widget.store.prefs;
    setState(() {
      if (p.hasPixivSession) {
        _pixivChannelsExpanded = true;
      }
      if (p.hasXSession) {
        _xChannelExpanded = true;
      }
      // 首次登录会自动开启普通频道，但从网页返回不能覆盖尚未保存的编辑。
      if (_pixivFollowLatest == before.enablePixivFollowLatest) {
        _pixivFollowLatest = p.enablePixivFollowLatest;
      }
      if (_pixivTop == before.enablePixivTop) _pixivTop = p.enablePixivTop;
      if (_pixivRanking == before.enablePixivRanking) {
        _pixivRanking = p.enablePixivRanking;
      }
    });
  }

  Future<void> _clearSession(SourceSessionSite site) async {
    if (_clearingSession != null) return;
    final name = site == SourceSessionSite.pixiv ? 'Pixiv' : 'X';
    final confirmed = await showChannelConfirmDialog(
      context,
      title: '清除 $name 会话？',
      message: '退出 Hako 内 $name 的登录状态，其他网站和收藏不受影响。',
      confirmLabel: '确认清除',
      destructive: true,
    );
    if (!mounted || !confirmed || _clearingSession != null) return;
    setState(() => _clearingSession = site);
    final store = widget.store;
    final clearWebSession = widget.clearWebSession;
    var storageError = false;
    var webCleared = false;
    // 常驻的 headless WebView 还停在 pixiv.net：先销毁它，否则清理 Cookie 后
    // 它仍会用旧会话继续发请求。
    if (site == SourceSessionSite.pixiv) {
      try {
        await PixivWebViewSession.instance.dispose();
      } catch (_) {
        // 原生销毁失败不影响下面的本地凭据与 Cookie 清理。
      }
    }
    try {
      await store.clearSession(site);
      storageError = store.sessionStorageError != null;
    } catch (_) {
      storageError = true;
    }
    try {
      webCleared = await clearWebSession(site);
    } catch (_) {
      // 原生平台错误可能包含内部细节，仅显示固定状态。
    }
    if (!mounted) return;
    setState(() {
      _clearingSession = null;
      if (site == SourceSessionSite.pixiv && !store.prefs.hasPixivSession) {
        _pixivChannelsExpanded = false;
      }
    });
    final messages = [
      if (storageError) '无法清除 $name 的本地会话。',
      if (!webCleared) '无法清除 $name 的内置浏览器会话。',
      if (storageError || !webCleared) '请重试。',
      if (!storageError && webCleared) '已清除 $name 会话。',
    ];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(messages.join())),
    );
  }

  Future<void> _persistQuietly() async {
    await widget.store.update(_buildPreferences());
  }

  // 即时操作只提交对应列表，不夹带其他尚未按勾号保存的表单草稿。
  Future<void> _persistArtists() => widget.store.update(
        widget.store.prefs.copyWith(
          followedArtists: List<FollowedArtist>.unmodifiable(_followedArtists),
        ),
      );

  Future<void> _persistCustomSources() => widget.store.update(
        widget.store.prefs.copyWith(
          customSources: List<CustomSourceConfig>.unmodifiable(_customSources),
        ),
      );

  void _showSaveFeedback(String success) {
    if (!mounted) return;
    final message = widget.store.preferencesStorageError ?? success;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _save() async {
    await _persistQuietly();
    if (mounted) setState(() {});
    _showSaveFeedback('已保存，发现页将自动刷新。');
  }

  bool _hasUnsavedChanges() {
    final draft = _buildPreferences();
    final saved = widget.store.prefs;
    return draft.enableHanime != saved.enableHanime ||
        draft.enableSakugabooru != saved.enableSakugabooru ||
        draft.sakugabooruTags != saved.sakugabooruTags ||
        draft.enableDanbooru != saved.enableDanbooru ||
        draft.danbooruTags != saved.danbooruTags ||
        !listEquals(draft.blueskyHandles, saved.blueskyHandles) ||
        !listEquals(draft.customSources, saved.customSources) ||
        !listEquals(draft.followedArtists, saved.followedArtists) ||
        draft.xMirrorHost != saved.xMirrorHost ||
        draft.enablePixivFollowLatest != saved.enablePixivFollowLatest ||
        draft.enablePixivTop != saved.enablePixivTop ||
        draft.enablePixivRanking != saved.enablePixivRanking ||
        draft.enablePixivRankingR18 != saved.enablePixivRankingR18 ||
        draft.pixivRankingMode != saved.pixivRankingMode;
  }

  Future<void> _handlePop() async {
    if (_handlingPop) return;
    if (!_hasUnsavedChanges()) {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      return;
    }
    _handlingPop = true;
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      final isCupertino = isCupertinoPlatform(context);
      final shouldSave = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog.adaptive(
          surfaceTintColor: Colors.transparent,
          title: const Text('保存订阅源改动？'),
          content: Padding(
            padding: EdgeInsets.only(top: isCupertino ? 6 : 0),
            child: const Text('返回前是否保存当前订阅源更改？'),
          ),
          actions: [
            buildAdaptiveDialogAction(
              dialogContext,
              label: '放弃更改',
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            buildAdaptiveDialogAction(
              dialogContext,
              label: '保存并返回',
              isDefault: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      );
      if (!mounted || shouldSave == null) return;
      if (!shouldSave) {
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        return;
      }
      await _persistQuietly();
      if (!mounted) return;
      final error = widget.store.preferencesStorageError;
      if (error == null) {
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
    } finally {
      _handlingPop = false;
    }
  }

  Future<void> _openCustomSourceSheet({
    CustomSourceConfig? editing,
    CustomSourcePreset? preset,
  }) async {
    final result = await showModalBottomSheet<CustomSourceConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _CustomSourceEditorSheet(
        editing: editing,
        initialPreset: preset,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (editing != null) {
        final index = _customSources.indexWhere((s) => s.id == editing.id);
        if (index >= 0) {
          _customSources[index] = result;
        }
      } else {
        _customSources.add(result);
      }
    });
    await _persistCustomSources();
  }

  Future<void> _toggleCustomSource(String id, bool enabled) async {
    final index = _customSources.indexWhere((s) => s.id == id);
    if (index < 0) return;
    setState(() {
      _customSources[index] = _customSources[index].copyWith(enabled: enabled);
    });
    await _persistCustomSources();
  }

  Future<void> _deleteCustomSource(String id) async {
    setState(() {
      _customSources.removeWhere((s) => s.id == id);
    });
    await _persistCustomSources();
  }

  String _pluginChangeLabel(SourceInstallChange change) => switch (change) {
        SourceInstallChange.added => '新增',
        SourceInstallChange.updated => '更新',
        SourceInstallChange.unchanged => '没有变化',
      };

  Future<void> _installPluginPreview(SourceInstallPreview preview) async {
    if (!mounted) return;
    final manifest = preview.manifest;
    final confirmed = await showChannelConfirmDialog(
      context,
      title: '${_pluginChangeLabel(preview.change)}来源插件？',
      message:
          '${manifest.name} v${manifest.version}\n协议：${manifest.descriptor.protocol.name}\n频道：${manifest.descriptor.channels.map((channel) => channel.id).join('、')}',
      confirmLabel: preview.change == SourceInstallChange.updated ? '更新' : '安装',
    );
    if (!mounted || !confirmed) return;
    setState(() {
      _pluginBusy = true;
      _pluginError = null;
    });
    try {
      await widget.store.installPlugin(preview, enableNew: true);
      if (mounted) {
        _showSaveFeedback(
            '已${_pluginChangeLabel(preview.change)} ${manifest.name}。');
      }
    } on Exception catch (_) {
      if (mounted) setState(() => _pluginError = '插件写入失败，请重试。');
    } finally {
      if (mounted) setState(() => _pluginBusy = false);
    }
  }

  Future<void> _importPluginFile() async {
    if (_pluginBusy) return;
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Hako 来源插件',
          extensions: ['hakosource', 'json'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    setState(() {
      _pluginBusy = true;
      _pluginError = null;
    });
    try {
      final preview =
          await widget.store.previewPlugin(await file.readAsBytes());
      if (mounted) setState(() => _pluginBusy = false);
      await _installPluginPreview(preview);
    } on Exception catch (_) {
      if (mounted) {
        setState(() {
          _pluginBusy = false;
          _pluginError = '来源文件无效或不受支持。';
        });
      }
    }
  }

  Future<void> _probePluginAddress() async {
    if (_pluginBusy) return;
    final address = _pluginAddress.text.trim();
    if (address.isEmpty) {
      setState(() => _pluginError = '请输入公开 HTTPS 站点地址。');
      return;
    }
    setState(() {
      _pluginBusy = true;
      _pluginError = null;
    });
    final token = PluginCancellation();
    try {
      final preview = await widget.store.detectPlugin(address, token);
      if (mounted) setState(() => _pluginBusy = false);
      await _installPluginPreview(preview);
    } on Exception catch (_) {
      token.cancel();
      if (mounted) {
        setState(() {
          _pluginBusy = false;
          _pluginError = '未识别到可用的 Booru 接口，请改用来源文件。';
        });
      }
    }
  }

  Future<void> _togglePlugin(InstalledSource entry, bool enabled) async {
    try {
      await widget.store.enablePlugin(entry.current.id, enabled);
    } on Exception catch (_) {
      if (mounted) setState(() => _pluginError = '插件状态未能更新。');
    }
  }

  Future<void> _rollbackPlugin(InstalledSource entry) async {
    if (entry.previous == null) return;
    await widget.store.rollbackPlugin(entry.current.id);
  }

  Future<void> _uninstallPlugin(InstalledSource entry) async {
    final confirmed = await showChannelConfirmDialog(
      context,
      title: '卸载来源插件？',
      message: '将移除 ${entry.current.name} 的注册和本地版本记录，不影响收藏库已有记录。',
      confirmLabel: '卸载',
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    await widget.store.uninstallPlugin(entry.current.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasUnsaved = _hasUnsavedChanges();

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handlePop();
      },
      child: SettingsSubpage(
        title: '发现页订阅源',
        word: 'SOURCES',
        subtitle: 'HAKO // FEED SOURCES\nARTISTS · PIXIV · BUILT-IN · PLUGINS',
        actions: [
          TopBarAction(
            tooltip: '保存配置',
            icon: Icons.check,
            symbol: 'checkmark',
            onPressed: _save,
          ),
        ],
        slivers: [
          SliverList.list(
            children: [
              ListenableBuilder(
                listenable: widget.store,
                builder: (context, _) {
                  final plugins =
                      widget.store.installedPlugins.toList(growable: false);
                  final error = widget.store.sessionStorageError;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (error != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            error,
                            style: TextStyle(
                              color: HakoColors.dangerText(theme.brightness),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      _SourcesOverviewCard(
                        enabledCount: _enabledSourceCount(plugins),
                        hasPixivSession: widget.store.prefs.hasPixivSession,
                        hasXSession: widget.store.prefs.hasXSession,
                        hasUnsavedChanges: hasUnsaved,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              _CreatorsSection(
                artists: _followedArtists,
                inputController: _artistUrlInput,
                xMirrorController: _xMirrorHost,
                errorText: _artistInputError,
                hasXSession: widget.store.prefs.hasXSession,
                xChannelExpanded: _xChannelExpanded,
                onToggleXChannelExpanded: () =>
                    setState(() => _xChannelExpanded = !_xChannelExpanded),
                onInputChanged: () => setState(() => _artistInputError = null),
                onXMirrorChanged: () => setState(() {}),
                onAdd: _addFollowedArtist,
                onToggle: _toggleFollowedArtist,
                onDelete: _deleteFollowedArtist,
                onLoginX: () => _openLoginBrowser(xLoginUrl),
                clearingSession: _clearingSession,
                onClearXSession: () => _clearSession(SourceSessionSite.x),
              ),
              const SizedBox(height: 12),
              _PixivChannelsSection(
                hasSession: widget.store.prefs.hasPixivSession,
                expanded:
                    widget.store.prefs.hasPixivSession || _pixivChannelsExpanded,
                onToggleExpanded: () => setState(
                  () => _pixivChannelsExpanded = !_pixivChannelsExpanded,
                ),
                followLatest: _pixivFollowLatest,
                top: _pixivTop,
                ranking: _pixivRanking,
                rankingR18: _pixivRankingR18,
                rankingMode: _pixivRankingMode,
                onToggleFollowLatest: (v) =>
                    setState(() => _pixivFollowLatest = v),
                onToggleTop: (v) => setState(() => _pixivTop = v),
                onToggleRanking: (v) => setState(() => _pixivRanking = v),
                onToggleRankingR18: (v) => setState(() => _pixivRankingR18 = v),
                onRankingModeChanged: (mode) =>
                    setState(() => _pixivRankingMode = mode),
                onEnableAll: _enableAllPixivChannels,
                onLogin: () => _openLoginBrowser(pixivLoginUrl),
                clearingSession: _clearingSession,
                onClearSession: () => _clearSession(SourceSessionSite.pixiv),
              ),
              const SizedBox(height: 12),
              _BuiltInSourcesSection(
                isDark: isDark,
                hanimeEnabled: _hanimeEnabled,
                sakugaEnabled: _sakugaEnabled,
                danbooruEnabled: _danbooruEnabled,
                sakugaTags: _sakugaTags,
                danbooruTags: _danbooruTags,
                blueskyHandles: _blueskyHandles,
                blueskyExpanded: _blueskyExpanded,
                onToggleBlueskyExpanded: () =>
                    setState(() => _blueskyExpanded = !_blueskyExpanded),
                onToggleHanime: (v) => setState(() => _hanimeEnabled = v),
                onToggleSakuga: (v) => setState(() => _sakugaEnabled = v),
                onToggleDanbooru: (v) => setState(() => _danbooruEnabled = v),
                onSakugaTagsChanged: () => setState(() {}),
                onDanbooruTagsChanged: () => setState(() {}),
                onBlueskyChanged: () => setState(() {}),
                onSelectSakugaPreset: (tag) => setState(() {
                  _sakugaEnabled = true;
                  _sakugaTags.text = tag;
                }),
                onSelectDanbooruPreset: (tag) => setState(() {
                  _danbooruEnabled = true;
                  _danbooruTags.text = tag;
                }),
              ),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: widget.store,
                builder: (context, _) {
                  final entries =
                      widget.store.installedPlugins.toList(growable: false);
                  return _ExtensionsSection(
                    isDark: isDark,
                    customSources: _customSources,
                    plugins: entries,
                    pluginAddressController: _pluginAddress,
                    pluginBusy: _pluginBusy,
                    pluginError: _pluginError,
                    onAddCustomSource: () => _openCustomSourceSheet(),
                    onAddCustomPreset: (preset) =>
                        _openCustomSourceSheet(preset: preset),
                    onToggleCustomSource: _toggleCustomSource,
                    onEditCustomSource: (source) =>
                        _openCustomSourceSheet(editing: source),
                    onDeleteCustomSource: _deleteCustomSource,
                    onImportPluginFile: _importPluginFile,
                    onProbePluginAddress: _probePluginAddress,
                    onTogglePlugin: _togglePlugin,
                    onRollbackPlugin: _rollbackPlugin,
                    onUninstallPlugin: _uninstallPlugin,
                  );
                },
              ),
              const SizedBox(height: 16),
              Tooltip(
                message: '保存并刷新',
                child: FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    splashFactory: isCupertinoPlatform(context)
                        ? NoSplash.splashFactory
                        : null,
                    minimumSize: const Size(
                      double.infinity,
                      HakoInteraction.comfortableTapTarget,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    textStyle: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: const Text(
                    '保存并刷新',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourcesOverviewCard extends StatelessWidget {
  const _SourcesOverviewCard({
    required this.enabledCount,
    required this.hasPixivSession,
    required this.hasXSession,
    required this.hasUnsavedChanges,
  });

  final int enabledCount;
  final bool hasPixivSession;
  final bool hasXSession;
  final bool hasUnsavedChanges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: channelCardColor(brightness),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasUnsavedChanges
              ? channelAccent.withValues(alpha: isDark ? 0.45 : 0.55)
              : channelCardBorder(brightness),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'STATUS',
              style: channelMono(
                context,
                size: 10.5,
                fontWeight: FontWeight.w700,
                color: HakoColors.accentText(brightness),
              ),
            ),
            _StatusBadge(
              label: '已启用 $enabledCount',
              active: enabledCount > 0,
            ),
            _StatusBadge(
              label: hasPixivSession ? 'Pixiv 已登录' : 'Pixiv 未登录',
              active: hasPixivSession,
            ),
            _StatusBadge(
              label: hasXSession ? 'X 已登录' : 'X 未登录',
              active: hasXSession,
            ),
            if (hasUnsavedChanges)
              const _StatusBadge(
                label: '未保存',
                active: true,
                emphasized: true,
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.active,
    this.emphasized = false,
  });

  final String label;
  final bool active;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final bg = emphasized
        ? channelAccent
        : active
            ? channelAccent.withValues(alpha: isDark ? 0.18 : 0.12)
            : theme.colorScheme.onSurface.withValues(
                alpha: isDark ? 0.08 : 0.05,
              );
    final fg = emphasized
        ? HakoColors.onAccent
        : active
            ? HakoColors.accentText(brightness)
            : theme.colorScheme.onSurfaceVariant;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: fg,
          ),
        ),
      ),
    );
  }
}

class _SubgroupTitle extends StatelessWidget {
  const _SubgroupTitle({
    required this.label,
    this.subtitle,
    this.trailing,
  });

  final String label;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
    final action = trailing;
    if (action == null) return header;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
        if (box.maxWidth < 260 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 8),
              action,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: header),
            const SizedBox(width: 8),
            action,
          ],
        );
      },
    );
  }
}

InputDecoration _fieldDecoration(
  BuildContext context, {
  required bool isDark,
  required String labelText,
  required String hintText,
}) {
  return InputDecoration(
    labelText: labelText,
    hintText: hintText,
    hintStyle: channelMono(context, size: 12),
    filled: true,
    fillColor:
        isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF3F5F6),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
    isDense: true,
  );
}

class _ExpandableRowHeader extends StatelessWidget {
  const _ExpandableRowHeader({
    required this.icon,
    required this.title,
    this.subtitle,
    this.statusLabel,
    this.statusActive = false,
    required this.expanded,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? statusLabel;
  final bool statusActive;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final dark = brightness == Brightness.dark;
    final accent = dark ? HakoColors.accentLight : HakoColors.accentTextOnLight;
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      splashFactory:
          isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: HakoInteraction.minTapTarget,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: statusActive
                      ? channelAccent.withValues(alpha: dark ? 0.16 : 0.11)
                      : theme.colorScheme.onSurface
                          .withValues(alpha: dark ? 0.075 : 0.04),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: HakoInteraction.actionIcon,
                  color: statusActive ? accent : muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (statusLabel != null) ...[
                const SizedBox(width: 8),
                Text(
                  statusLabel!,
                  style: channelMono(
                    context,
                    size: 11,
                    fontWeight: FontWeight.w600,
                    color: statusActive
                        ? HakoColors.accentText(brightness)
                        : muted,
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreatorsSection extends StatelessWidget {
  const _CreatorsSection({
    required this.artists,
    required this.inputController,
    required this.xMirrorController,
    required this.errorText,
    required this.hasXSession,
    required this.xChannelExpanded,
    required this.onToggleXChannelExpanded,
    required this.onInputChanged,
    required this.onXMirrorChanged,
    required this.onAdd,
    required this.onToggle,
    required this.onDelete,
    required this.onLoginX,
    required this.clearingSession,
    required this.onClearXSession,
  });

  final List<FollowedArtist> artists;
  final TextEditingController inputController;
  final TextEditingController xMirrorController;
  final String? errorText;
  final bool hasXSession;
  final bool xChannelExpanded;
  final VoidCallback onToggleXChannelExpanded;
  final VoidCallback onInputChanged;
  final VoidCallback onXMirrorChanged;
  final VoidCallback onAdd;
  final void Function(String id, bool enabled) onToggle;
  final void Function(String id) onDelete;
  final VoidCallback onLoginX;
  final SourceSessionSite? clearingSession;
  final VoidCallback onClearXSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final detected = parseArtistProfileUrl(inputController.text);
    final hasMirror = xMirrorController.text.trim().isNotEmpty;
    final xStatus = hasXSession
        ? '已登录'
        : hasMirror
            ? '镜像'
            : '未配置';

    return SettingsCard(
      code: 'Artists.',
      title: '画师订阅',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: inputController,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => onInputChanged(),
                      onSubmitted: (_) => onAdd(),
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: _fieldDecoration(
                        context,
                        isDark: isDark,
                        labelText: '主页链接或 @handle',
                        hintText: 'X / Pixiv / Bluesky / Booru',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: onAdd,
                    child: const Text('关注'),
                  ),
                ],
              ),
              if (detected != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: channelAccent.withValues(
                      alpha: isDark ? 0.18 : 0.12,
                    ),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '已识别：${detected.displayBadge}',
                    style: channelMono(
                      context,
                      size: 11,
                      fontWeight: FontWeight.w600,
                      color: HakoColors.accentText(brightness),
                    ),
                  ),
                ),
              ],
              if (errorText != null) ...[
                const SizedBox(height: 6),
                Text(
                  errorText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: HakoColors.dangerText(brightness),
                  ),
                ),
              ],
              if (artists.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final artist in artists)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : const Color(0xFFF3F5F6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: channelCardBorder(brightness),
                        width: 0.75,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                artist.displayBadge,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                artist.profileUrl,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: channelMono(context, size: 10.5),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: artist.enabled,
                          activeTrackColor: channelAccent,
                          onChanged: (v) => onToggle(artist.id, v),
                        ),
                        IconButton(
                          tooltip: '取消关注',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () => onDelete(artist.id),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SettingsRowDivider(),
        _ExpandableRowHeader(
          icon: Icons.hub_outlined,
          title: 'X 访问通道',
          subtitle: '网页登录或镜像实例',
          statusLabel: xStatus,
          statusActive: hasXSession || hasMirror,
          expanded: xChannelExpanded,
          onTap: onToggleXChannelExpanded,
        ),
        if (xChannelExpanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: xMirrorController,
                  keyboardType: TextInputType.url,
                  onChanged: (_) => onXMirrorChanged(),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '镜像域名（可选）',
                    hintText: 'nitter.net 或 rsshub.app',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _ChannelCapsuleChip(
                      label: hasXSession ? 'X 已登录' : '登录 X',
                      selected: hasXSession,
                      onTap: onLoginX,
                    ),
                    SettingsAction(
                      danger: true,
                      tooltip: '清除 X 会话',
                      label: clearingSession == SourceSessionSite.x
                          ? '清除中…'
                          : '清除 X 会话',
                      onPressed:
                          clearingSession != null ? null : onClearXSession,
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PixivChannelsSection extends StatelessWidget {
  const _PixivChannelsSection({
    required this.hasSession,
    required this.expanded,
    required this.onToggleExpanded,
    required this.followLatest,
    required this.top,
    required this.ranking,
    required this.rankingR18,
    required this.rankingMode,
    required this.onToggleFollowLatest,
    required this.onToggleTop,
    required this.onToggleRanking,
    required this.onToggleRankingR18,
    required this.onRankingModeChanged,
    required this.onEnableAll,
    required this.onLogin,
    required this.clearingSession,
    required this.onClearSession,
  });

  final bool hasSession;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final bool followLatest;
  final bool top;
  final bool ranking;
  final bool rankingR18;
  final PixivRankingMode rankingMode;
  final ValueChanged<bool> onToggleFollowLatest;
  final ValueChanged<bool> onToggleTop;
  final ValueChanged<bool> onToggleRanking;
  final ValueChanged<bool> onToggleRankingR18;
  final ValueChanged<PixivRankingMode> onRankingModeChanged;
  final VoidCallback onEnableAll;
  final VoidCallback onLogin;
  final SourceSessionSite? clearingSession;
  final VoidCallback onClearSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final dark = brightness == Brightness.dark;
    final accent = dark ? HakoColors.accentLight : HakoColors.accentTextOnLight;
    final muted = theme.colorScheme.onSurfaceVariant;
    final enabledChannels = [followLatest, top, ranking].where((v) => v).length;

    return SettingsCard(
      code: 'Pixiv.',
      title: '官方频道',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: (hasSession
                              ? channelAccent
                              : theme.colorScheme.onSurface)
                          .withValues(
                        alpha: hasSession
                            ? (dark ? 0.16 : 0.11)
                            : (dark ? 0.075 : 0.04),
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.account_circle_outlined,
                      size: HakoInteraction.actionIcon,
                      color: hasSession ? accent : muted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          hasSession ? '已登录' : '未登录',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasSession ? '可直接切换下方频道' : '登录后同步关注、推荐与榜单',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  SettingsAction(
                    label: hasSession ? '重新登录' : '登录 Pixiv',
                    tooltip: '登录 Pixiv',
                    selected: !hasSession,
                    onPressed: clearingSession == null ? onLogin : null,
                  ),
                  // 即便本地凭据已清除，也要允许重试清理失败的网页会话。
                  SettingsAction(
                    danger: true,
                    tooltip: '清除 Pixiv 会话',
                    label: clearingSession == SourceSessionSite.pixiv
                        ? '清除中…'
                        : '清除会话',
                    onPressed: clearingSession == null ? onClearSession : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (!hasSession) ...[
          const SettingsRowDivider(),
          _ExpandableRowHeader(
            icon: Icons.tune_rounded,
            title: '频道列表',
            statusLabel: enabledChannels > 0 ? '已选 $enabledChannels/3' : '3 个频道',
            statusActive: enabledChannels > 0,
            expanded: expanded,
            onTap: onToggleExpanded,
          ),
        ],
        if (expanded) ...[
          if (hasSession) ...[
            const SettingsRowDivider(),
            if (followLatest && top && ranking)
              const SettingsReadout(
                icon: Icons.done_all_rounded,
                title: '常规频道已全开',
                reading: '3/3',
              )
            else
              SettingsRow(
                icon: Icons.done_all_rounded,
                title: '常规频道',
                subtitle: '关注、推荐与榜单',
                trailing: SettingsAction(
                  label: '一键开启',
                  tooltip: '一键开启全部 Pixiv 常规频道',
                  onPressed: onEnableAll,
                ),
              ),
          ],
          const SettingsRowDivider(),
          SettingsSwitchRow(
            icon: Icons.person_outline,
            title: '关注动态',
            value: followLatest,
            onChanged: onToggleFollowLatest,
          ),
          const SettingsRowDivider(),
          SettingsSwitchRow(
            icon: Icons.dashboard_outlined,
            title: '首页推荐',
            value: top,
            onChanged: onToggleTop,
          ),
          const SettingsRowDivider(),
          SettingsSwitchRow(
            icon: Icons.leaderboard_outlined,
            title: '排行榜',
            value: ranking,
            onChanged: onToggleRanking,
          ),
          if (ranking)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final mode in PixivRankingMode.values)
                    _ChannelCapsuleChip(
                      label: mode.label,
                      selected: rankingMode == mode,
                      onTap: () => onRankingModeChanged(mode),
                    ),
                  _ChannelCapsuleChip(
                    label: rankingR18 ? '含 R-18 榜' : '仅全年龄榜',
                    selected: rankingR18,
                    onTap: () => onToggleRankingR18(!rankingR18),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _BuiltInSourcesSection extends StatelessWidget {
  const _BuiltInSourcesSection({
    required this.isDark,
    required this.hanimeEnabled,
    required this.sakugaEnabled,
    required this.danbooruEnabled,
    required this.sakugaTags,
    required this.danbooruTags,
    required this.blueskyHandles,
    required this.blueskyExpanded,
    required this.onToggleBlueskyExpanded,
    required this.onToggleHanime,
    required this.onToggleSakuga,
    required this.onToggleDanbooru,
    required this.onSakugaTagsChanged,
    required this.onDanbooruTagsChanged,
    required this.onBlueskyChanged,
    required this.onSelectSakugaPreset,
    required this.onSelectDanbooruPreset,
  });

  final bool isDark;
  final bool hanimeEnabled;
  final bool sakugaEnabled;
  final bool danbooruEnabled;
  final TextEditingController sakugaTags;
  final TextEditingController danbooruTags;
  final TextEditingController blueskyHandles;
  final bool blueskyExpanded;
  final VoidCallback onToggleBlueskyExpanded;
  final ValueChanged<bool> onToggleHanime;
  final ValueChanged<bool> onToggleSakuga;
  final ValueChanged<bool> onToggleDanbooru;
  final VoidCallback onSakugaTagsChanged;
  final VoidCallback onDanbooruTagsChanged;
  final VoidCallback onBlueskyChanged;
  final ValueChanged<String> onSelectSakugaPreset;
  final ValueChanged<String> onSelectDanbooruPreset;

  @override
  Widget build(BuildContext context) {
    final showSakugaFilters =
        sakugaEnabled || sakugaTags.text.trim().isNotEmpty;
    final showDanbooruFilters =
        danbooruEnabled || danbooruTags.text.trim().isNotEmpty;
    final blueskyCount = blueskyHandles.text
        .split(RegExp(r'[,，\s]+'))
        .where((e) => e.trim().isNotEmpty)
        .length;
    final showBluesky = blueskyExpanded || blueskyCount > 0;

    return SettingsCard(
      code: 'Built-in.',
      title: '免登录来源',
      children: [
        SettingsSwitchRow(
          icon: Icons.play_circle_outline,
          title: 'Hanime1 · 18+',
          subtitle: '动画站，需切至「含 NSFW」',
          value: hanimeEnabled,
          onChanged: onToggleHanime,
        ),
        const SettingsRowDivider(),
        SettingsSwitchRow(
          icon: Icons.movie_filter_outlined,
          title: 'Sakugabooru',
          subtitle: '原画作画片段，仅在线播放',
          value: sakugaEnabled,
          onChanged: onToggleSakuga,
        ),
        if (showSakugaFilters)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: sakugaTags,
                  onChanged: (_) => onSakugaTagsChanged(),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '标签筛选（留空为最新）',
                    hintText: 'effects / fighting / animated',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in const [
                      ('全部', ''),
                      ('特效', 'effects'),
                      ('战斗', 'fighting'),
                    ])
                      _ChannelCapsuleChip(
                        label: preset.$1,
                        selected: sakugaEnabled &&
                            sakugaTags.text.trim() == preset.$2,
                        onTap: () => onSelectSakugaPreset(preset.$2),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SettingsRowDivider(),
        SettingsSwitchRow(
          icon: Icons.collections_outlined,
          title: 'Danbooru',
          subtitle: '插画与动图，匿名最多 2 个标签',
          value: danbooruEnabled,
          onChanged: onToggleDanbooru,
        ),
        if (showDanbooruFilters)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: danbooruTags,
                  onChanged: (_) => onDanbooruTagsChanged(),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '标签筛选（空格分隔，最多 2 个）',
                    hintText: 'video / animated / original',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in const [
                      ('全部', ''),
                      ('视频', 'video'),
                      ('动图', 'animated'),
                      ('原创', 'original'),
                    ])
                      _ChannelCapsuleChip(
                        label: preset.$1,
                        selected: danbooruEnabled &&
                            danbooruTags.text.trim() == preset.$2,
                        onTap: () => onSelectDanbooruPreset(preset.$2),
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SettingsRowDivider(),
        _ExpandableRowHeader(
          icon: Icons.alternate_email_rounded,
          title: 'Bluesky',
          subtitle: '按 handle 批量订阅图文与视频',
          statusLabel: blueskyCount > 0 ? '$blueskyCount 位' : '未配置',
          statusActive: blueskyCount > 0,
          expanded: showBluesky,
          onTap: onToggleBlueskyExpanded,
        ),
        if (showBluesky)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
            child: TextField(
              controller: blueskyHandles,
              onChanged: (_) => onBlueskyChanged(),
              onTapOutside: (_) =>
                  FocusManager.instance.primaryFocus?.unfocus(),
              decoration: _fieldDecoration(
                context,
                isDark: isDark,
                labelText: '画师 handle（逗号或空格分隔）',
                hintText: 'artist.bsky.social',
              ),
            ),
          ),
      ],
    );
  }
}

class _ExtensionsSection extends StatelessWidget {
  const _ExtensionsSection({
    required this.isDark,
    required this.customSources,
    required this.plugins,
    required this.pluginAddressController,
    required this.pluginBusy,
    required this.pluginError,
    required this.onAddCustomSource,
    required this.onAddCustomPreset,
    required this.onToggleCustomSource,
    required this.onEditCustomSource,
    required this.onDeleteCustomSource,
    required this.onImportPluginFile,
    required this.onProbePluginAddress,
    required this.onTogglePlugin,
    required this.onRollbackPlugin,
    required this.onUninstallPlugin,
  });

  final bool isDark;
  final List<CustomSourceConfig> customSources;
  final List<InstalledSource> plugins;
  final TextEditingController pluginAddressController;
  final bool pluginBusy;
  final String? pluginError;
  final VoidCallback onAddCustomSource;
  final ValueChanged<CustomSourcePreset> onAddCustomPreset;
  final void Function(String id, bool enabled) onToggleCustomSource;
  final ValueChanged<CustomSourceConfig> onEditCustomSource;
  final ValueChanged<String> onDeleteCustomSource;
  final VoidCallback onImportPluginFile;
  final VoidCallback onProbePluginAddress;
  final void Function(InstalledSource entry, bool enabled) onTogglePlugin;
  final ValueChanged<InstalledSource> onRollbackPlugin;
  final ValueChanged<InstalledSource> onUninstallPlugin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsCard(
      code: 'Extensions.',
      title: '自定义与插件',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SubgroupTitle(
                label: '自定义 Booru',
                subtitle: 'Moebooru · Danbooru · Gelbooru',
                trailing: _ChannelCapsuleChip(
                  label: '+ 添加',
                  onTap: onAddCustomSource,
                ),
              ),
              const SizedBox(height: 10),
              if (customSources.isEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in customSourcePresets)
                      _ChannelCapsuleChip(
                        label: '+ ${preset.name}',
                        onTap: () => onAddCustomPreset(preset),
                      ),
                  ],
                ),
              ] else ...[
                for (var i = 0; i < customSources.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _CustomSourceTile(
                    source: customSources[i],
                    onToggle: (v) =>
                        onToggleCustomSource(customSources[i].id, v),
                    onEdit: () => onEditCustomSource(customSources[i]),
                    onDelete: () => onDeleteCustomSource(customSources[i].id),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SettingsRowDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SubgroupTitle(
                label: '来源插件',
                subtitle: '导入 .hakosource 或输入网址探测',
                trailing: _ChannelCapsuleChip(
                  label: pluginBusy ? '处理中…' : '导入文件',
                  onTap: () {
                    if (!pluginBusy) onImportPluginFile();
                  },
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, box) {
                  final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
                  final field = TextField(
                    controller: pluginAddressController,
                    enabled: !pluginBusy,
                    keyboardType: TextInputType.url,
                    onTapOutside: (_) =>
                        FocusManager.instance.primaryFocus?.unfocus(),
                    decoration: _fieldDecoration(
                      context,
                      isDark: isDark,
                      labelText: '站点网址',
                      hintText: 'https://danbooru.example',
                    ),
                    onSubmitted: (_) => onProbePluginAddress(),
                  );
                  final button = FilledButton.tonal(
                    style: channelTonalButtonStyle(context).copyWith(
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    onPressed: pluginBusy ? null : onProbePluginAddress,
                    child: const Text('探测'),
                  );
                  if (box.maxWidth < 290 * scale) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        field,
                        const SizedBox(height: 8),
                        button,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: field),
                      const SizedBox(width: 8),
                      button,
                    ],
                  );
                },
              ),
              if (pluginError != null) ...[
                const SizedBox(height: 8),
                Text(
                  pluginError!,
                  style: TextStyle(
                    color: HakoColors.dangerText(theme.brightness),
                  ),
                ),
              ],
              if (plugins.isNotEmpty) ...[
                const SizedBox(height: 4),
                for (final entry in plugins)
                  _PluginInstallRow(
                    entry: entry,
                    onToggle: (value) => onTogglePlugin(entry, value),
                    onRollback: entry.previous == null
                        ? null
                        : () => onRollbackPlugin(entry),
                    onUninstall: () => onUninstallPlugin(entry),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PluginInstallRow extends StatelessWidget {
  const _PluginInstallRow({
    required this.entry,
    required this.onToggle,
    required this.onRollback,
    required this.onUninstall,
  });

  final InstalledSource entry;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onRollback;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final descriptor = entry.current.descriptor;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color:
              theme.colorScheme.surfaceContainerHighest.withValues(alpha: .32),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.current.name,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      '${descriptor.protocol.name} · v${entry.current.version} · ${descriptor.channels.map((channel) => channel.id).join('、')}',
                      style: channelMono(context, size: 10),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(value: entry.enabled, onChanged: onToggle),
              PopupMenuButton<String>(
                tooltip: '插件操作',
                onSelected: (value) {
                  if (value == 'rollback') onRollback?.call();
                  if (value == 'uninstall') onUninstall();
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'rollback',
                    enabled: onRollback != null,
                    child: const Text('回退上一版本'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'uninstall',
                    child: Text('卸载'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomSourceTile extends StatelessWidget {
  const _CustomSourceTile({
    required this.source,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final CustomSourceConfig source;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : const Color(0xFFF4F6F7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: source.enabled
              ? channelAccent.withValues(alpha: 0.35)
              : channelCardBorder(brightness),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${source.type.label.toUpperCase()} // ${source.host}',
                      style: channelMono(
                        context,
                        size: 10,
                        fontWeight: FontWeight.w700,
                        color: HakoColors.accentText(brightness),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      source.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: source.enabled,
                activeTrackColor: channelAccent,
                onChanged: onToggle,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  source.tags.isEmpty ? '默认标签：全部最新' : '默认标签：${source.tags}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: channelMono(context, size: 11),
                ),
              ),
              const SizedBox(width: 8),
              _ChannelCapsuleChip(
                label: '编辑',
                onTap: onEdit,
              ),
              const SizedBox(width: 6),
              _ChannelCapsuleChip(
                label: '删除',
                destructive: true,
                onTap: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomSourceEditorSheet extends StatefulWidget {
  const _CustomSourceEditorSheet({
    this.editing,
    this.initialPreset,
  });

  final CustomSourceConfig? editing;
  final CustomSourcePreset? initialPreset;

  @override
  State<_CustomSourceEditorSheet> createState() =>
      _CustomSourceEditorSheetState();
}

class _CustomSourceEditorSheetState extends State<_CustomSourceEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _hostController;
  late final TextEditingController _tagsController;
  late CustomSourceType _type;
  String? _errorText;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    final preset = widget.initialPreset;
    _nameController = TextEditingController(
      text: editing?.name ?? preset?.name ?? '',
    );
    _hostController = TextEditingController(
      text: editing?.host ?? preset?.host ?? '',
    );
    _tagsController = TextEditingController(
      text: editing?.tags ?? preset?.defaultTags ?? '',
    );
    _type = editing?.type ?? preset?.type ?? CustomSourceType.moebooru;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _hostController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  void _applyPreset(CustomSourcePreset preset) {
    setState(() {
      _nameController.text = preset.name;
      _hostController.text = preset.host;
      _type = preset.type;
      if (_tagsController.text.trim().isEmpty) {
        _tagsController.text = preset.defaultTags;
      }
      _errorText = null;
    });
  }

  void _submit() {
    final name = _nameController.text.trim();
    final normalizedHost = normalizeCustomSourceHost(_hostController.text);
    if (name.isEmpty) {
      setState(() => _errorText = '请输入站点名称。');
      return;
    }
    if (normalizedHost.isEmpty) {
      setState(() => _errorText = '请输入有效的站点域名或 URL（如 yande.re）。');
      return;
    }
    final existing = widget.editing;
    final slug = normalizedHost.replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final config = CustomSourceConfig(
      id: existing?.id ??
          '${_type.name}_${slug}_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      type: _type,
      host: normalizedHost,
      tags: _tagsController.text.trim(),
      enabled: existing?.enabled ?? true,
    );
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: channelCardColor(brightness),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border.all(
            color: channelCardBorder(brightness),
            width: 0.75,
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottomPadding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _isEditing ? 'EDIT // CUSTOM SOURCE' : 'ADD // CUSTOM SOURCE',
                  style: channelMono(
                    context,
                    size: 11,
                    fontWeight: FontWeight.w700,
                    color: HakoColors.accentText(brightness),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _isEditing ? '编辑自定义源' : '添加自定义源',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (!_isEditing) ...[
                  const SizedBox(height: 12),
                  Text('一键预设', style: channelMono(context, size: 11)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in customSourcePresets)
                        _ChannelCapsuleChip(
                          label: preset.name,
                          selected: normalizeCustomSourceHost(
                                _hostController.text,
                              ) ==
                              preset.host,
                          onTap: () => _applyPreset(preset),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text('协议类型', style: channelMono(context, size: 11)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final type in CustomSourceType.values)
                      _ChannelCapsuleChip(
                        label: type.label,
                        selected: _type == type,
                        onTap: () => setState(() => _type = type),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${_type.endpointHint} · ${_type.description}',
                  style: channelMono(context, size: 10),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  onChanged: (_) {
                    if (_errorText != null) setState(() => _errorText = null);
                  },
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '站点名称',
                    hintText: '如：Yande.re / Safebooru',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _hostController,
                  keyboardType: TextInputType.url,
                  onChanged: (_) {
                    if (_errorText != null) setState(() => _errorText = null);
                  },
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '站点域名 / URL',
                    hintText: '如：yande.re 或 https://safebooru.org',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tagsController,
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '默认标签（可选，支持 -tag 排除）',
                    hintText: 'original -sketch',
                  ),
                ),
                if (_errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _errorText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: HakoColors.dangerText(brightness),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: channelSecondaryButtonStyle(context).copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(vertical: 12),
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _submit,
                        child: Text(_isEditing ? '保存' : '添加'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChannelCapsuleChip extends StatelessWidget {
  const _ChannelCapsuleChip({
    required this.label,
    required this.onTap,
    this.selected = false,
    this.destructive = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool selected;
  final bool destructive;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected ? true : null,
        child: SettingsAction(
          label: label,
          tooltip: label,
          selected: selected,
          danger: destructive,
          onPressed: onTap,
        ),
      );
}
