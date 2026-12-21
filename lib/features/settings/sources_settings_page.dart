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

/// 发现页订阅源配置子页：可视化开关内置来源，并支持手动添加/管理自定义 Booru 订阅源。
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
        _artistInputError =
            '无法识别主页链接，支持 X / Pixiv / Bluesky / Danbooru / Yande.re / Safebooru 作者主页。';
      });
      return;
    }
    if (_followedArtists.any((a) => a.id == parsed.id)) {
      setState(() => _artistInputError = '已在关注列表中：${parsed.displayBadge}');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _artistInputError = null;
      _followedArtists.insert(0, parsed);
      _artistUrlInput.clear();
    });
    await _persistArtists();
    _showSaveFeedback('已关注 ${parsed.displayBadge}，将自动拉取动态。');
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
    setState(() => _clearingSession = null);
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
    _showSaveFeedback('订阅源已保存，发现页将自动刷新。');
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
          '${manifest.name} v${manifest.version}\n协议：${manifest.descriptor.protocol.name}\n频道：${manifest.descriptor.channels.map((channel) => channel.id).join('、')}\n仅允许公开 HTTPS 请求，不会读取应用内登录态。',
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

  Widget _buildPluginSection(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final entries = widget.store.installedPlugins.toList(growable: false);
        return SettingsCard(
          code: 'Plugin.',
          title: '来源插件',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '导入 .hakosource 文件，或探测公开 Booru 站点。图片可离线收藏或导出原图。站点提供下载链接的视频可加入下载管理。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ChannelCapsuleChip(
                        label: _pluginBusy ? '处理中…' : '从文件导入',
                        onTap: () {
                          if (!_pluginBusy) _importPluginFile();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _pluginAddress,
                    enabled: !_pluginBusy,
                    onTapOutside: (_) =>
                        FocusManager.instance.primaryFocus?.unfocus(),
                    decoration: _fieldDecoration(
                      context,
                      isDark: theme.brightness == Brightness.dark,
                      labelText: '探测 Booru 站点地址',
                      hintText: '例如 https://danbooru.example',
                    ),
                    onSubmitted: (_) => _probePluginAddress(),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: _pluginBusy ? null : _probePluginAddress,
                    icon: const Icon(Icons.search),
                    label: const Text('探测并安装'),
                  ),
                  if (_pluginError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _pluginError!,
                      style: const TextStyle(color: channelDanger),
                    ),
                  ],
                  if (entries.isEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      '尚未安装来源插件。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    for (final entry in entries)
                      _PluginInstallRow(
                        entry: entry,
                        onToggle: (value) => _togglePlugin(entry, value),
                        onRollback: entry.previous == null
                            ? null
                            : () => _rollbackPlugin(entry),
                        onUninstall: () => _uninstallPlugin(entry),
                      ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handlePop();
      },
      child: SettingsSubpage(
        title: '发现页订阅源',
        word: 'SOURCES',
        subtitle: 'HAKO // FEED SOURCES\nVIDEO · ILLUSTRATION · TAGS',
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
                  final message = widget.store.sessionStorageError;
                  if (message == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(message,
                        style: const TextStyle(color: channelDanger)),
                  );
                },
              ),
              _FollowedArtistsSection(
                artists: _followedArtists,
                inputController: _artistUrlInput,
                xMirrorController: _xMirrorHost,
                errorText: _artistInputError,
                hasXSession: widget.store.prefs.hasXSession,
                hasPixivSession: widget.store.prefs.hasPixivSession,
                onInputChanged: () => setState(() => _artistInputError = null),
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
              _SourceCard(
                code: 'Video.',
                title: 'Hanime1（仅限成年人）',
                description: '启用后会联网读取动画目录和详情。保存配置后，在发现页切换到「含 NSFW」查看。',
                enabled: _hanimeEnabled,
                onToggle: (v) => setState(() => _hanimeEnabled = v),
                child: const Text('支持搜索和在线书签，书签仅在本机保存作品编号。'),
              ),
              const SizedBox(height: 12),
              _SourceCard(
                code: 'Video.',
                title: 'Sakugabooru（原画作画视频站）',
                description: '免登录读取高清 MP4 / WebM 动画作画片段，支持直接在线播放与保存到收藏库。',
                enabled: _sakugaEnabled,
                onToggle: (v) => setState(() => _sakugaEnabled = v),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _sakugaTags,
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: _fieldDecoration(
                        context,
                        isDark: isDark,
                        labelText: '标签筛选（留空拉最新视频）',
                        hintText: '如：effects / fighting / animated',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in const [
                          ('最新全部', ''),
                          ('特效作画', 'effects'),
                          ('战斗作画', 'fighting'),
                        ])
                          _ChannelCapsuleChip(
                            label: preset.$1,
                            selected: _sakugaEnabled &&
                                _sakugaTags.text.trim() == preset.$2,
                            onTap: () => setState(() {
                              _sakugaEnabled = true;
                              _sakugaTags.text = preset.$2;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SourceCard(
                code: 'Media.',
                title: 'Danbooru（二次元插画 & 动图视频）',
                description: '免登录读取高质量插画、MP4 / WebM 动图与完整分级标签（匿名查询最多填 2 个标签）。',
                enabled: _danbooruEnabled,
                onToggle: (v) => setState(() => _danbooruEnabled = v),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _danbooruTags,
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      decoration: _fieldDecoration(
                        context,
                        isDark: isDark,
                        labelText: '标签筛选（空格分隔，最多 2 个）',
                        hintText: '如：video / animated / original',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in const [
                          ('最新全部', ''),
                          ('仅视频', 'video'),
                          ('动图/动画', 'animated'),
                          ('原创插画', 'original'),
                        ])
                          _ChannelCapsuleChip(
                            label: preset.$1,
                            selected: _danbooruEnabled &&
                                _danbooruTags.text.trim() == preset.$2,
                            onTap: () => setState(() {
                              _danbooruEnabled = true;
                              _danbooruTags.text = preset.$2;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SourceCard(
                code: 'Feed.',
                title: 'Bluesky 画师订阅',
                description: '填入画师 handle（逗号或空格分隔），同时支持图片与 HLS 视频帖。',
                enabled: _blueskyHandles.text.trim().isNotEmpty,
                onToggle: null,
                child: TextField(
                  controller: _blueskyHandles,
                  onChanged: (_) => setState(() {}),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: '画师 handle 列表',
                    hintText: '例如：artist.bsky.social',
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _CustomSourcesSection(
                sources: _customSources,
                onAdd: () => _openCustomSourceSheet(),
                onAddPreset: (preset) => _openCustomSourceSheet(preset: preset),
                onToggle: _toggleCustomSource,
                onEdit: (source) => _openCustomSourceSheet(editing: source),
                onDelete: _deleteCustomSource,
              ),
              const SizedBox(height: 16),
              _buildPluginSection(context),
              const SizedBox(height: 16),
              Tooltip(
                message: '保存并刷新发现页',
                child: FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    backgroundColor: channelAccent,
                    foregroundColor: Colors.white,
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
                    '保存并刷新发现页',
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
      padding: const EdgeInsets.only(top: 10),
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

class _CustomSourcesSection extends StatelessWidget {
  const _CustomSourcesSection({
    required this.sources,
    required this.onAdd,
    required this.onAddPreset,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final List<CustomSourceConfig> sources;
  final VoidCallback onAdd;
  final ValueChanged<CustomSourcePreset> onAddPreset;
  final void Function(String id, bool enabled) onToggle;
  final ValueChanged<CustomSourceConfig> onEdit;
  final ValueChanged<String> onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsCard(
      code: 'Custom.',
      title: '自定义订阅源',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChannelCapsuleChip(
                label: '+ 添加订阅源',
                onTap: onAdd,
              ),
              const SizedBox(height: 8),
              Text(
                '支持手动接入 Moebooru / Danbooru / Gelbooru 协议站点，按默认标签或发现页筛查实时拉取。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              if (sources.isEmpty) ...[
                Text(
                  '快捷添加常用站点：',
                  style: channelMono(context, size: 11),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in customSourcePresets)
                      _ChannelCapsuleChip(
                        label: '+ ${preset.name}',
                        onTap: () => onAddPreset(preset),
                      ),
                  ],
                ),
              ] else ...[
                for (var i = 0; i < sources.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _CustomSourceTile(
                    source: sources[i],
                    onToggle: (v) => onToggle(sources[i].id, v),
                    onEdit: () => onEdit(sources[i]),
                    onDelete: () => onDelete(sources[i].id),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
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
    final isDark = theme.brightness == Brightness.dark;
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
              : channelCardBorder(theme.brightness),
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
                        color: channelAccent,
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
    final isDark = theme.brightness == Brightness.dark;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: channelCardColor(theme.brightness),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          border: Border.all(
            color: channelCardBorder(theme.brightness),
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
                    color: channelAccent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _isEditing ? '编辑自定义订阅源' : '添加自定义订阅源',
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
                    labelText: '默认标签（可选，支持空格分隔与 -tag 排除）',
                    hintText: '如：original -sketch',
                  ),
                ),
                if (_errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _errorText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: channelDanger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.06)
                                : const Color(0xFFEEF1F3),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '取消',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        onTap: _submit,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: channelAccent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _isEditing ? '保存修改' : '确认添加',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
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

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.code,
    required this.title,
    required this.description,
    required this.enabled,
    required this.onToggle,
    required this.child,
  });

  final String code;
  final String title;
  final String description;
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCard(
            code: code,
            title: onToggle == null ? title : '订阅源',
            children: [
              if (onToggle != null)
                SettingsSwitchRow(
                  icon: Icons.rss_feed,
                  title: title,
                  value: enabled,
                  onChanged: onToggle,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: child,
              ),
            ],
          ),
          SettingsNote(description),
        ],
      );
}

class _PixivChannelsSection extends StatelessWidget {
  const _PixivChannelsSection({
    required this.hasSession,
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
    return SettingsCard(
      code: 'Pixiv.',
      title: 'Pixiv 发现频道',
      children: [
        SettingsRow(
          icon: Icons.account_circle_outlined,
          title: hasSession ? '已保存会话' : '未登录',
          trailing: SettingsActionPair(
            first: SettingsAction(
              label: hasSession ? '重新登录 Pixiv' : '去网页登录 Pixiv',
              tooltip: '登录 Pixiv',
              onPressed: clearingSession == null ? onLogin : null,
            ),
            // 即便本地凭据已清除，也要允许重试清理失败的网页会话。
            second: SettingsAction(
              danger: true,
              tooltip: '清除 Pixiv 会话',
              label: clearingSession == SourceSessionSite.pixiv
                  ? '正在清除 Pixiv 会话…'
                  : '清除 Pixiv 会话',
              onPressed: clearingSession == null ? onClearSession : null,
            ),
          ),
        ),
        if (hasSession) ...[
          const SettingsRowDivider(),
          if (followLatest && top && ranking)
            const SettingsReadout(
              icon: Icons.done_all_rounded,
              title: '普通频道已全选',
              reading: '3/3',
            )
          else
            SettingsRow(
              icon: Icons.done_all_rounded,
              title: '普通频道',
              subtitle: '关注动态、热门推荐与排行榜',
              trailing: SettingsAction(
                label: '一键开启',
                tooltip: '一键开启全部 Pixiv 普通频道',
                onPressed: onEnableAll,
              ),
            ),
        ] else
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: SettingsNote('登录并同步后，以下频道才会加载。'),
          ),
        const SettingsRowDivider(),
        SettingsSwitchRow(
          icon: Icons.person_outline,
          title: '已关注画师动态',
          value: followLatest,
          onChanged: onToggleFollowLatest,
        ),
        const SettingsRowDivider(),
        SettingsSwitchRow(
          icon: Icons.dashboard_outlined,
          title: '首页热门 / 推荐',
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
    );
  }
}

class _FollowedArtistsSection extends StatelessWidget {
  const _FollowedArtistsSection({
    required this.artists,
    required this.inputController,
    required this.xMirrorController,
    required this.errorText,
    required this.hasXSession,
    required this.hasPixivSession,
    required this.onInputChanged,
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
  final bool hasPixivSession;
  final VoidCallback onInputChanged;
  final VoidCallback onAdd;
  final void Function(String id, bool enabled) onToggle;
  final void Function(String id) onDelete;
  final VoidCallback onLoginX;
  final SourceSessionSite? clearingSession;
  final VoidCallback onClearXSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final detected = parseArtistProfileUrl(inputController.text);

    return _SourceCard(
      code: 'Artists.',
      title: '关注画师主页（粘贴链接自动订阅）',
      description: '支持 X、Pixiv、Bluesky、Danbooru、Yande.re 和 Safebooru。',
      enabled: artists.any((a) => a.enabled),
      onToggle: null,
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
                    labelText: '粘贴作者主页链接或 @handle',
                    hintText: '如：https://x.com/artist 或 pixiv.net/users/12345',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: channelAccent,
                  foregroundColor: Colors.white,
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
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: channelAccent.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '已识别：${detected.displayBadge}',
                style: channelMono(
                  context,
                  size: 11,
                  fontWeight: FontWeight.w600,
                  color: channelAccent,
                ),
              ),
            ),
          ],
          if (errorText != null) ...[
            const SizedBox(height: 6),
            Text(
              errorText!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (artists.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final artist in artists) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.04)
                      : const Color(0xFFF3F5F6),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: channelCardBorder(theme.brightness),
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
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.03)
                  : const Color(0xFFF6F7F8),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: channelCardBorder(theme.brightness),
                width: 0.75,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'X / Pixiv 自动拉取通道',
                  style: channelMono(
                    context,
                    size: 11,
                    fontWeight: FontWeight.w700,
                    color: channelAccent,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: xMirrorController,
                  keyboardType: TextInputType.url,
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: _fieldDecoration(
                    context,
                    isDark: isDark,
                    labelText: 'X 镜像实例（RSSHub / Nitter，可选）',
                    hintText: '如：nitter.net 或 rsshub.app',
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _ChannelCapsuleChip(
                      label: hasXSession ? 'X 登录态：已同步' : '去网页登录 X 同步会话',
                      selected: hasXSession,
                      onTap: onLoginX,
                    ),
                    SettingsAction(
                      danger: true,
                      tooltip: '清除 X 会话',
                      label: clearingSession == SourceSessionSite.x
                          ? '正在清除 X 会话…'
                          : '清除 X 会话',
                      onPressed:
                          clearingSession != null ? null : onClearXSession,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  hasPixivSession ? 'Pixiv：已保存会话' : 'Pixiv：未登录',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
