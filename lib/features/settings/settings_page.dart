import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../shared/channel/channel_scaffold.dart';
import '../../shared/app_lock_preference.dart';
import '../../shared/app_privacy_preference.dart';
import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../../shared/incognito_preference.dart';
import '../../shared/network_proxy.dart';
import '../../shared/theme_mode_preference.dart';
import '../../shared/title_display_preference.dart';
import '../browser/browser_page.dart';
import '../browser/browser_privacy_actions.dart';
import '../browser/browser_start_preference.dart';
import '../discover/data/content_rules.dart';
import '../discover/data/feed_diagnostic_log.dart';
import '../discover/model/feed_item.dart';
import '../discover/sources_store.dart';
import '../saved/data/browse_history_store.dart';
import '../saved/data/saved_database.dart';
import '../saved/data/saved_repository.dart';
import '../translation/translation_service.dart';
import '../translation/translation_settings_page.dart';
import '../video/hanime_video_stream.dart';
import 'about_page.dart';
import 'app_lock_settings_page.dart';
import 'backup_document_picker.dart';
import 'data/cache_storage_service.dart';
import 'data_maintenance_page.dart';
import 'feed_diagnostic_log_page.dart';
import 'sources_settings_page.dart';
import 'widgets/settings_components.dart';

/// 内容、存储、隐私和系统。收藏夹、历史、下载与回收站均由收藏库提供入口。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.repository,
    this.sourcesStore,
    this.customBlockedTagsStore,
    this.sensitiveBlurStore,
    this.networkProxyStore,
    this.onNetworkProxyChanged,
    this.onOpenBrowser,
    this.backupPicker = const BackupDocumentPicker(),
    this.hanimeQualityPreference,
    this.privacyPreference,
    this.browseHistoryStore,
    this.themeModePreference,
    this.titleDisplayPreference,
    this.translationSettings,
    this.browserStartPreference,
    this.appLockPreference,
    this.incognitoPreference,
  });

  /// 测试时传入；不传则打开 app 数据目录下的收藏库。
  final SavedRepository? repository;

  /// 发现页订阅源持久化配置；不传则使用默认内存实例。
  final SourcesStore? sourcesStore;

  /// 自定义屏蔽标签持久化配置；不传则使用 app 数据目录下的默认存储。
  final CustomBlockedTagsStore? customBlockedTagsStore;

  /// 敏感 / NSFW 缩略图模糊持久化配置；不传则使用 app 数据目录下的默认存储。
  final SensitiveBlurStore? sensitiveBlurStore;

  /// 手动 HTTP 代理配置；不传则使用全局运行时存储。
  final NetworkProxyStore? networkProxyStore;

  /// 手动代理变更后的回调（默认直接应用到全局 HttpOverrides）。
  final ValueChanged<NetworkProxy?>? onNetworkProxyChanged;

  /// 点击「内置网页抓图」时调用；不传则以二级页面推入 [BrowserPage]。
  final VoidCallback? onOpenBrowser;
  final BackupDocumentPicker backupPicker;
  final HanimeQualityPreference? hanimeQualityPreference;
  final AppPrivacyPreference? privacyPreference;

  /// 测试可注入独立历史；不传则使用全局共享实例。
  final BrowseHistoryStore? browseHistoryStore;

  /// 默认与 HakoApp 共用一份设备偏好。
  final ThemeModePreference? themeModePreference;

  /// 作品标题显示模板偏好；默认与全局共享实例共用。
  final TitleDisplayPreference? titleDisplayPreference;
  final TranslationSettings? translationSettings;
  final BrowserStartPreference? browserStartPreference;

  /// 测试可注入独立应用锁偏好；不传则使用全局共享实例。
  final AppLockPreference? appLockPreference;

  /// 测试可注入独立无痕偏好；不传则使用全局共享实例。
  final IncognitoPreference? incognitoPreference;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Future<SavedRepository> _repository;
  late final SourcesStore _sourcesStore;
  late final bool _ownsSourcesStore;
  late final CustomBlockedTagsStore _customTagsStore;
  late final bool _ownsCustomTagsStore;
  late final SensitiveBlurStore _sensitiveBlurStore;
  late final bool _ownsSensitiveBlurStore;
  late final NetworkProxyStore _networkProxyStore;
  final ScrollController _scroll = NotifyingScrollController();
  bool _backupBusy = false;
  late final BrowseHistoryStore _browseHistory;
  ThemeModePreference get _themeMode =>
      widget.themeModePreference ?? ThemeModePreference.shared;
  TitleDisplayPreference get _titleDisplay =>
      widget.titleDisplayPreference ?? TitleDisplayPreference.shared;
  late final AppLockPreference _appLock =
      widget.appLockPreference ?? AppLockPreference.shared;
  late final IncognitoPreference _incognito =
      widget.incognitoPreference ?? IncognitoPreference.shared;
  HanimeQualityPreference get _quality =>
      widget.hanimeQualityPreference ?? HanimeQualityPreference.instance;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository != null
        ? Future.value(widget.repository)
        : defaultSavedRepository();
    _ownsSourcesStore = widget.sourcesStore == null;
    _sourcesStore = widget.sourcesStore ?? SourcesStore.memory();
    _ownsCustomTagsStore = widget.customBlockedTagsStore == null;
    _customTagsStore =
        widget.customBlockedTagsStore ?? createDefaultCustomBlockedTagsStore();
    if (_ownsCustomTagsStore) {
      _customTagsStore.load();
    }
    _ownsSensitiveBlurStore = widget.sensitiveBlurStore == null;
    _sensitiveBlurStore =
        widget.sensitiveBlurStore ?? createDefaultSensitiveBlurStore();
    if (!_sensitiveBlurStore.loaded) {
      _sensitiveBlurStore.load();
    }
    _networkProxyStore = widget.networkProxyStore ?? NetworkProxyRuntime.store;
    if (!_networkProxyStore.loaded) {
      _networkProxyStore.load();
    }
    _browseHistory = widget.browseHistoryStore ?? BrowseHistoryStore.shared;

    if (!_appLock.loaded) _appLock.load();
    if (!_incognito.loaded) _incognito.load();
  }

  @override
  void dispose() {
    if (_ownsSourcesStore) _sourcesStore.dispose();
    if (_ownsCustomTagsStore) _customTagsStore.dispose();
    if (_ownsSensitiveBlurStore) _sensitiveBlurStore.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _setTaskPreviewCover(
      AppPrivacyPreference preference, bool value) async {
    try {
      await preference.setEnabled(value);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('多任务预览遮罩设置保存失败，请重试。')),
      );
    }
  }

  void _openSources() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SourcesSettingsPage(store: _sourcesStore),
      ),
    );
  }

  void _openSafetySettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SafetySettingsPage(
          store: _customTagsStore,
          blurStore: _sensitiveBlurStore,
          incognitoPreference: _incognito,
        ),
      ),
    );
  }

  void _openAppLockSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => AppLockSettingsPage(preference: _appLock),
      ),
    );
  }

  Future<void> _openProxySettings() async {
    final choice = await showDialog<_ProxyChoice>(
      context: context,
      builder: (context) => _ProxyDialog(
        initial: _networkProxyStore.manualProxy,
      ),
    );
    if (choice == null) return;
    final callback = widget.onNetworkProxyChanged;
    if (callback != null) {
      await _networkProxyStore.setManualProxy(choice.proxy);
      callback(choice.proxy);
    } else {
      await NetworkProxyRuntime.setManualProxy(choice.proxy);
    }
    if (!mounted) return;
    final message =
        choice.proxy == null ? '已切换为跟随系统代理。' : '已使用手动代理 ${choice.proxy}。';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openBrowser() async {
    final callback = widget.onOpenBrowser;
    if (callback != null) {
      callback();
      return;
    }
    final preference =
        widget.browserStartPreference ?? BrowserStartPreference.shared;
    await preference.load();
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => BrowserPage(
          sourcesStore: _sourcesStore,
          startBlank: preference.openBlank,
        ),
      ),
    );
  }

  void _openFeedDiagnostics() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FeedDiagnosticLogPage(log: FeedDiagnosticLog.shared),
      ),
    );
  }

  Future<void> _openDataMaintenance() async {
    final preference =
        widget.browserStartPreference ?? BrowserStartPreference.shared;
    await preference.load();
    if (!mounted) return;
    final browser = BrowserPrivacyActions();
    final caches = CacheStorageService.shared;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => DataMaintenancePage(
          inspect: () async {
            final snapshot = await caches.inspect();
            return CacheUsageDetails(
              encodedImageBytes: snapshot.imageMemory.encodedBytes,
              decodedImageBytes: snapshot.imageMemory.decodedBytes,
              metadataDiskBytes: snapshot.hanimeMetadataBytes,
            );
          },
          inspectArchive: () async {
            final report = await (await _repository).checkStorage();
            return report.totalBytes;
          },
          clearImageCache: () async {
            await caches.clear(CacheStorageCategory.imageMemory);
          },
          clearMetadataCache: () async {
            await caches.clear(CacheStorageCategory.hanimeMetadata);
          },
          browseHistoryStore: _browseHistory,
          browserOptions: [
            if (browser.supportsCookies ||
                browser.supportsCache ||
                browser.supportsWebsiteStorage)
              ListenableBuilder(
                listenable: preference,
                builder: (context, _) => SettingsSwitchRow(
                  icon: Icons.web_asset_outlined,
                  title: '打开内置网页时显示空白页',
                  value: preference.openBlank,
                  onChanged: (value) async {
                    try {
                      await preference.setOpenBlank(value);
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('设置未保存，请重试。')),
                      );
                    }
                  },
                ),
              ),
          ],
          browserActions: [
            if (browser.supportsCache)
              DataMaintenanceAction(
                title: '清除内置网页缓存',
                description: '保留 Cookie 和登录状态。',
                destructive: false,
                confirmation: '清除内置浏览器缓存？网页资源会重新加载，不清除网页存储或 Cookie。',
                icon: Icons.cleaning_services_outlined,
                run: () async => (await browser.clearCache()).message,
              ),
            if (browser.supportsWebsiteStorage)
              DataMaintenanceAction(
                title: '清除网页存储',
                description: '网站设置和未提交的表单可能丢失，保留 Cookie。',
                icon: Icons.storage_outlined,
                confirmation:
                    '这会清除 Hako 内置浏览器支持清理的网站本地数据。网站设置和未提交的表单可能丢失，不影响外部浏览器或 Hako 收藏。继续吗？',
                run: () async => (await browser.clearWebsiteStorage()).message,
              ),
            if (browser.supportsCookies)
              DataMaintenanceAction(
                title: '清除 Cookie',
                description: '退出内置网页账号，并清除已同步的 Pixiv 和 X 登录状态。',
                icon: Icons.cookie_outlined,
                confirmation:
                    '这会清除 Hako 内置浏览器里所有网站的 Cookie，以及 Hako 已同步的 Pixiv 和 X 登录状态。之后可能需要重新登录。不会影响系统浏览器或收藏。',
                run: () async =>
                    (await browser.clearCookies(_sourcesStore)).message,
              ),
          ],
        ),
      ),
    );
  }

  void _openSavedStorage(SavedRepository repository) {
    Future<SavedStorageReport>? report;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog.adaptive(
        title: const Text('本地收藏库检查'),
        surfaceTintColor: Colors.transparent,
        scrollable: true,
        content: FutureBuilder<SavedStorageReport>(
          future: report ??= repository.checkStorage(),
          builder: (context, snapshot) {
            if (snapshot.hasError) return const Text('无法读取收藏库文件。请稍后重试。');
            final storage = snapshot.data;
            if (storage == null) return const Text('正在核对收藏记录和文件…');
            return Text(
              '收藏 ${storage.activeItemCount} 项 · 回收站 ${storage.trashedItemCount} 项\n'
              '媒体文件 ${storage.mediaFileCount} 个 · ${_formatBytes(storage.mediaBytes)}\n'
              '缩略图 ${storage.thumbnailFileCount} 个 · ${_formatBytes(storage.thumbnailBytes)}\n'
              '缺失媒体 ${storage.missingMediaCount} 个\n'
              '孤立文件 ${storage.orphanFileCount} 个 · ${_formatBytes(storage.orphanBytes)}\n'
              '共 ${storage.totalFileCount} 个文件 · ${_formatBytes(storage.totalBytes)}',
            );
          },
        ),
        actions: [
          buildAdaptiveDialogAction(
            dialogContext,
            label: '关闭',
            isDefault: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    var size = bytes / 1024;
    for (final unit in ['KiB', 'MiB', 'GiB']) {
      if (size < 1024) return '${size.toStringAsFixed(1)} $unit';
      size /= 1024;
    }
    return '${size.toStringAsFixed(1)} TiB';
  }

  Future<void> _withBackupPicker(
    SavedRepository repository,
    Future<void> Function(File) run,
  ) async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    Directory? stage;
    try {
      await repository.tempDirectory.create(recursive: true);
      stage = await repository.tempDirectory.createTemp('backup-picker-');
      await run(File(p.join(stage.path, 'Hako.hakobak')));
    } on FormatException catch (error) {
      _backupNotice(error.message);
    } on SavedBackupException catch (error) {
      _backupNotice(error.message);
    } on PlatformException {
      _backupNotice('无法通过系统文件选择器读写备份，请检查文件、权限或可用空间。');
    } catch (_) {
      _backupNotice('无法完成备份操作，请检查可用空间后重试。');
    } finally {
      try {
        await stage?.delete(recursive: true);
      } on FileSystemException {
        // The private temporary folder may already have been cleared.
      }
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  void _backupNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportBackup(SavedRepository repo) =>
      _withBackupPicker(repo, (file) async {
        await _sourcesStore.load();
        await _customTagsStore.load();
        await _sensitiveBlurStore.load();
        final result = await repo.exportPortableBackup(
          file,
          SavedBackupPreferences(
            hanimeBookmarks: _sourcesStore.prefs.hanimeBookmarks,
            blockedTags: _customTagsStore.tags,
            blur: _sensitiveBlurStore.enabled,
            blockHeavy: _sensitiveBlurStore.blockHeavy,
            blockGuro: _sensitiveBlurStore.blockGuro,
            blockedGroups: [
              for (final group in ContentBlockGroup.values)
                if (_sensitiveBlurStore.isGroupBlocked(group)) group.key,
            ],
            videoHeight: await _quality.load(),
          ),
        );
        if (!mounted || !await widget.backupPicker.export(file)) return;
        _backupNotice(
          '已导出 ${result.items} 项本地原文件。'
          '${result.omittedItems == 0 ? '' : '跳过 ${result.omittedItems} 项缺失或不符合规则的作品。'}',
        );
      });

  Future<void> _importBackup(SavedRepository repo) =>
      _withBackupPicker(repo, (file) async {
        if (!await widget.backupPicker.import(file) || !mounted) return;
        final prepared = await repo.preparePortableBackup(file);
        try {
          await file.delete();
          if (!mounted) return;
          final prefs = prepared.preferences;
          final preview = prepared.preview;
          final theme = Theme.of(context);
          var strategy = BackupConflictStrategy.skipExisting;
          final confirmed = await showDialog<BackupConflictStrategy>(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog.adaptive(
                surfaceTintColor: Colors.transparent,
                scrollable: true,
                title: const Text('确认合并本地备份'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '已校验：本地原文件 ${preview.localOriginals} 项'
                      '（${_formatBytes(preview.totalBytes)}），'
                      '在线引用 ${preview.onlineReferences} 项，'
                      '收藏夹 ${preview.collections} 个。\n\n'
                      '与现有收藏冲突 ${preview.conflicts} 项，'
                      '预计新增 ${preview.newItems} 项。\n\n'
                      '备份另含 ${prefs.hanimeBookmarks.length} 个在线书签、'
                      '${prefs.blockedTags.length} 个自定义屏蔽标签。',
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '冲突处理',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in const [
                          (
                            BackupConflictStrategy.skipExisting,
                            '跳过已有',
                          ),
                          (
                            BackupConflictStrategy.overwriteMetadata,
                            '更新已有元数据',
                          ),
                        ])
                          ChoiceChip(
                            label: Text(option.$2),
                            selected: strategy == option.$1,
                            onSelected: (_) =>
                                setDialogState(() => strategy = option.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      strategy == BackupConflictStrategy.skipExisting
                          ? '保留本地记录与文件，只补缺失文件；回收站作品不会被恢复。'
                          : '用备份里的标签、作者与分级覆盖本地记录，文件与收藏夹关系保留；回收站作品不会被恢复。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '同名收藏夹将合并；不会登录、开启来源或降低内容保护。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
                actions: [
                  buildAdaptiveDialogAction(
                    dialogContext,
                    label: '取消',
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                  buildAdaptiveDialogAction(
                    dialogContext,
                    label: '合并备份',
                    isDefault: true,
                    onPressed: () => Navigator.of(dialogContext).pop(strategy),
                  ),
                ],
              ),
            ),
          );
          if (confirmed == null || !mounted) return;
          await _customTagsStore.load();
          final result = await repo.mergePortableBackup(
            prepared,
            currentBlockedTags: _customTagsStore.tags,
            strategy: confirmed,
          );
          final failed = <String>[];
          Future<void> restore(
              String name, Future<void> Function() apply) async {
            try {
              await apply();
            } catch (_) {
              failed.add(name);
            }
          }

          await restore(
              '在线书签',
              () =>
                  _sourcesStore.mergeHanimeBookmarkIds(prefs.hanimeBookmarks));
          await restore('屏蔽标签',
              () => _customTagsStore.mergeBackupTags(prefs.blockedTags));
          await restore(
              '内容保护',
              () => _sensitiveBlurStore.mergeBackupProtection(
                    blur: prefs.blur,
                    heavy: prefs.blockHeavy,
                    guro: prefs.blockGuro,
                    blockedGroups: prefs.contentBlockGroups,
                  ));
          final height = prefs.videoHeight;
          if (height != null) {
            await restore('视频画质', () => _quality.fillFromBackup(height));
          }
          final summary =
              '新增 ${result.addedItems} 项、更新 ${result.updatedItems} 项、'
              '跳过 ${result.skippedItems} 项、'
              '修复 ${result.repairedFiles} 个缺失文件、'
              '新建 ${result.addedCollections} 个收藏夹。';
          _backupNotice(failed.isEmpty
              ? '备份已合并。$summary'
              : '收藏已合并。$summary${failed.join('、')}未能保存，可重试导入。');
        } finally {
          await prepared.discard();
        }
      });

  Future<void> _chooseTheme(BuildContext anchor) async {
    final button = anchor.findRenderObject() as RenderBox;
    final overlay =
        Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
    final offset = button.localToGlobal(Offset(0, button.size.height + 6),
        ancestor: overlay);
    final choice = await showMenu<ThemeMode>(
      context: anchor,
      semanticLabel: '主题模式',
      position: RelativeRect.fromRect(
        offset & Size(button.size.width, 0),
        Offset.zero & overlay.size,
      ),
      color: channelCardColor(Theme.of(anchor).brightness),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: [
        for (final mode in ThemeMode.values)
          CheckedPopupMenuItem<ThemeMode>(
            value: mode,
            checked: mode == _themeMode.mode,
            child: Text(_themeLabel(mode)),
          ),
      ],
    );
    if (!mounted || choice == null) return;
    try {
      await _themeMode.setMode(choice);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('主题未保存，请重试。')),
      );
    }
  }

  static String _themeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.system => '跟随系统',
        ThemeMode.light => '浅色',
        ThemeMode.dark => '深色',
      };

  Widget _themeAction() => ListenableBuilder(
        listenable: _themeMode,
        builder: (anchor, _) {
          final (icon, symbol) = switch (_themeMode.mode) {
            ThemeMode.system => (
                Icons.brightness_auto_outlined,
                'circle.lefthalf.filled'
              ),
            ThemeMode.light => (Icons.light_mode_outlined, 'sun.max'),
            ThemeMode.dark => (Icons.dark_mode_outlined, 'moon'),
          };
          return TopBarAction(
            tooltip: '切换主题：${_themeLabel(_themeMode.mode)}',
            icon: icon,
            symbol: symbol,
            onPressed: () => _chooseTheme(anchor),
          );
        },
      );

  Future<void> _chooseTitleTemplate() async {
    final choice = await showDialog<TitleDisplayTemplate>(
      context: context,
      builder: (dialogContext) {
        final isCupertino = isCupertinoPlatform(dialogContext);
        final current = _titleDisplay.template;
        return AlertDialog.adaptive(
          surfaceTintColor: Colors.transparent,
          scrollable: true,
          title: const Text('Hanime1 标题模板'),
          content: Padding(
            padding: EdgeInsets.only(top: isCupertino ? 8 : 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0;
                    i < TitleDisplayTemplate.values.length;
                    i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _TitleTemplateOption(
                    template: TitleDisplayTemplate.values[i],
                    selected: TitleDisplayTemplate.values[i] == current,
                    onTap: () => Navigator.of(dialogContext)
                        .pop(TitleDisplayTemplate.values[i]),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            buildAdaptiveDialogAction(
              dialogContext,
              label: '取消',
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        );
      },
    );
    if (!mounted || choice == null) return;
    try {
      await _titleDisplay.setTemplate(choice);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('标题模板未保存，请重试。')),
        );
    }
  }

  Widget _sourcesCard() => SettingsCard(
        code: 'Sources.',
        title: '内容来源',
        children: settingsDividedRows([
          SettingsRow(
            icon: Icons.travel_explore,
            title: '内置网页抓图 / 登录',
            trailing: const Icon(Icons.chevron_right),
            onTap: _openBrowser,
          ),
          ListenableBuilder(
            listenable: _sourcesStore,
            builder: (context, _) => SettingsRow(
              icon: Icons.rss_feed,
              title: '发现页订阅源',
              subtitle: '已启用 ${_sourcesStore.prefs.enabledCount} 项',
              trailing: const Icon(Icons.chevron_right),
              onTap: _openSources,
            ),
          ),
          SettingsRow(
            icon: Icons.translate,
            title: '作品显示与翻译',
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => TranslationSettingsPage(
                  settings:
                      widget.translationSettings ?? TranslationSettings.shared,
                  titles: _titleDisplay,
                  chooseTitle: _chooseTitleTemplate,
                ),
              ),
            ),
          ),
          SettingsRow(
            icon: Icons.receipt_long_outlined,
            title: '订阅源日志',
            trailing: const Icon(Icons.chevron_right),
            onTap: _openFeedDiagnostics,
          ),
        ]),
      );

  Widget _storageCard() => FutureBuilder<SavedRepository>(
        future: _repository,
        builder: (context, snapshot) {
          final repo = snapshot.data;
          return SettingsCard(
            code: 'Storage.',
            title: '收藏与备份',
            children: settingsDividedRows([
              if (repo == null)
                SettingsReadout(
                  icon: Icons.inventory_2_outlined,
                  title: '本地收藏库',
                  subtitle: snapshot.hasError ? '收藏库读取失败' : '读取中…',
                )
              else
                StreamBuilder<List<SavedItem>>(
                  stream: repo.database.watchActive(),
                  builder: (context, items) => SettingsRow(
                    icon: Icons.inventory_2_outlined,
                    title: '本地收藏库',
                    subtitle: items.hasError
                        ? '统计失败'
                        : items.hasData
                            ? _archiveSummary(items.data!)
                            : '统计中…',
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _openSavedStorage(repo),
                  ),
                ),
              SettingsRow(
                icon: Icons.storage_outlined,
                title: '浏览器与缓存',
                trailing: const Icon(Icons.chevron_right),
                onTap: _openDataMaintenance,
              ),
              if (repo != null &&
                  Theme.of(context).platform == TargetPlatform.android &&
                  widget.backupPicker.supported)
                SettingsRow(
                  icon: Icons.import_export_rounded,
                  title: '本地备份',
                  enabled: !_backupBusy,
                  trailing: SettingsActionPair(
                    first: SettingsAction(
                      label: '导出',
                      tooltip: '导出本地备份',
                      onPressed: _backupBusy ? null : () => _exportBackup(repo),
                    ),
                    second: SettingsAction(
                      label: '导入',
                      tooltip: '导入本地备份',
                      onPressed: _backupBusy ? null : () => _importBackup(repo),
                    ),
                  ),
                ),
            ]),
          );
        },
      );

  Widget _privacyCard(BuildContext context) {
    final mobile = const {TargetPlatform.android, TargetPlatform.iOS}
        .contains(Theme.of(context).platform);
    final privacy = widget.privacyPreference ?? AppPrivacyPreference.shared;
    return SettingsCard(
      code: 'Privacy.',
      title: '隐私与安全',
      children: settingsDividedRows([
        ListenableBuilder(
          listenable: Listenable.merge([
            _customTagsStore,
            sensitiveBlurEnabled,
            contentBlockPreferences,
          ]),
          builder: (context, _) {
            final count = _customTagsStore.tags.length;
            final groupCount =
                contentBlockPreferences.value.enabledGroups.length;
            return SettingsRow(
              icon: Icons.shield_outlined,
              title: '分级与安全规则',
              subtitle: [
                if (!sensitiveBlurEnabled.value) '已关闭模糊',
                if (groupCount > 0) '$groupCount 组内容屏蔽',
                count == 0 ? '永久黑名单已启用' : '永久黑名单 + $count 条自定义屏蔽',
              ].join(' · '),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openSafetySettings,
            );
          },
        ),
        if (mobile) ...[
          ListenableBuilder(
            listenable: privacy,
            builder: (context, _) => SettingsSwitchRow(
              icon: Icons.visibility_off_outlined,
              title: '多任务预览遮罩',
              value: privacy.enabled,
              onChanged: (value) => _setTaskPreviewCover(privacy, value),
            ),
          ),
          ListenableBuilder(
            listenable: _appLock,
            builder: (context, _) => SettingsRow(
              icon: _appLock.enabled
                  ? Icons.lock_outline
                  : Icons.lock_open_outlined,
              title: '应用锁与自动锁定',
              subtitle: _appLock.enabled ? _appLock.statusLabel : '未开启',
              trailing: const Icon(Icons.chevron_right),
              onTap: _openAppLockSettings,
            ),
          ),
        ],
      ]),
    );
  }

  Widget _systemCard() => SettingsCard(
        code: 'System.',
        title: '系统与关于',
        children: settingsDividedRows([
          ListenableBuilder(
            listenable: _networkProxyStore,
            builder: (context, _) {
              final proxy = _networkProxyStore.manualProxy;
              return SettingsRow(
                icon: Icons.router_outlined,
                title: '网络代理',
                subtitle: proxy == null ? '跟随系统代理' : '手动代理：${proxy.authority}',
                trailing: const Icon(Icons.chevron_right),
                onTap: _openProxySettings,
              );
            },
          ),
          SettingsRow(
            icon: Icons.info_outline,
            title: '关于 Hako',
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (_) => HakoAboutPage(repository: _repository),
            )),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => ChannelScaffold(
        title: topBarTitle('设置', _scroll),
        actions: [_themeAction()],
        onTopBarDoubleTap: () => scrollSettingsToTop(context, _scroll),
        backdrop: const ChannelBackdrop(
          word: 'SYSTEM',
          subtitle: 'HAKO // SYSTEM TERMINAL\nSOURCES · STORAGE · PRIVACY',
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Builder(
            builder: (bodyContext) => TopScrollEdge(
              controller: _scroll,
              showAfter: largeTitleHeight,
              child: CustomScrollView(
                controller: _scroll,
                slivers: [
                  if (useGlassTopBar)
                    LargeTitleSliver(title: '设置', controller: _scroll),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      (useGlassTopBar ? 0 : channelTopInset(bodyContext)) + 8,
                      12,
                      24 + MediaQuery.paddingOf(bodyContext).bottom,
                    ),
                    sliver: SliverList.list(
                      children: [
                        _sourcesCard(),
                        const SizedBox(height: 12),
                        _storageCard(),
                        const SizedBox(height: 12),
                        _privacyCard(bodyContext),
                        const SizedBox(height: 12),
                        _systemCard(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  static String _archiveSummary(List<SavedItem> items) {
    final images = items.where((i) => i.kind == MediaKind.image.name).length;
    final videos = items.where((i) => i.kind == MediaKind.video.name).length;
    return '共 ${items.length} 项（图片 $images · 视频 $videos）';
  }
}

/// 分级与安全规则二级页：展示顶栏 NSFW 快捷筛选说明、敏感/NSFW 缩略图模糊开关、
/// 只读永久黑名单统计，并支持用户添加与移除个人自定义屏蔽标签。
class SafetySettingsPage extends StatefulWidget {
  const SafetySettingsPage({
    super.key,
    required this.store,
    this.blurStore,
    this.incognitoPreference,
  });

  final CustomBlockedTagsStore store;
  final SensitiveBlurStore? blurStore;

  /// 测试可注入独立无痕偏好；不传则使用全局共享实例。
  final IncognitoPreference? incognitoPreference;

  @override
  State<SafetySettingsPage> createState() => _SafetySettingsPageState();
}

class _SafetySettingsPageState extends State<SafetySettingsPage> {
  final TextEditingController _input = TextEditingController();
  late final SensitiveBlurStore _blurStore;
  late final bool _ownsBlurStore;
  String? _feedback;
  bool _feedbackIsWarning = false;
  late final IncognitoPreference _incognito =
      widget.incognitoPreference ?? IncognitoPreference.shared;

  @override
  void initState() {
    super.initState();
    if (!_incognito.loaded) _incognito.load();
    _ownsBlurStore = widget.blurStore == null;
    _blurStore = widget.blurStore ?? createDefaultSensitiveBlurStore();
    if (!_blurStore.loaded) {
      _blurStore.load();
    }
  }

  @override
  void dispose() {
    if (_ownsBlurStore) _blurStore.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _setBlurEnabled(bool value) async {
    await _blurStore.setEnabled(value);
  }

  Future<void> _openContentBlockSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: channelCardColor(Theme.of(context).brightness),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(HakoRadius.sheet),
        ),
      ),
      builder: (_) => _ContentBlockSheet(store: _blurStore),
    );
  }

  static String _formatGroupSummary(List<ContentBlockGroup> active) {
    if (active.isEmpty) return '未开启';
    final names = [
      for (final group in active.take(2)) group.summaryTitle,
    ].join('、');
    final suffix = active.length > 2 ? '…' : '';
    return '已开启 ${active.length} 项：$names$suffix';
  }

  Future<void> _addTag() async {
    final raw = _input.text;
    final result = await widget.store.add(raw);
    if (!mounted) return;
    switch (result) {
      case CustomTagAddResult.added:
        _input.clear();
        setState(() {
          _feedback = null;
          _feedbackIsWarning = false;
        });
      case CustomTagAddResult.empty:
        setState(() {
          _feedback = '请输入要屏蔽的标签名称';
          _feedbackIsWarning = true;
        });
      case CustomTagAddResult.duplicate:
        setState(() {
          _feedback = '该标签已在自定义屏蔽列表中';
          _feedbackIsWarning = true;
        });
      case CustomTagAddResult.alreadyPermanent:
        setState(() {
          _feedback = '该标签已在永久黑名单中，无需重复添加';
          _feedbackIsWarning = false;
        });
    }
  }

  Future<void> _removeTag(String tag) async {
    await widget.store.remove(tag);
    if (!mounted) return;
    if (_feedback != null) {
      setState(() {
        _feedback = null;
        _feedbackIsWarning = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return SettingsSubpage(
      title: '分级与安全规则',
      word: 'SAFETY',
      subtitle: 'HAKO // CONTENT RULES\nDISPLAY · FILTER · CUSTOM',
      slivers: [
        SliverList.list(
          children: [
            SettingsCard(
              code: 'Display.',
              title: '浏览与显示',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '顶栏 NSFW 快捷筛选',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final mode in NsfwFilter.values)
                            _SafetyModeChip(mode: mode),
                        ],
                      ),
                    ],
                  ),
                ),
                const SettingsRowDivider(),
                ValueListenableBuilder<bool>(
                  valueListenable: sensitiveBlurEnabled,
                  builder: (context, blurEnabled, _) => SettingsSwitchRow(
                    icon: blurEnabled
                        ? Icons.blur_on_outlined
                        : Icons.blur_off_outlined,
                    title: '敏感 / NSFW 缩略图模糊',
                    value: blurEnabled,
                    onChanged: _setBlurEnabled,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsCard(
              code: 'Filter.',
              title: '内容过滤',
              children: [
                ListenableBuilder(
                  listenable: _blurStore,
                  builder: (context, _) {
                    final activeGroups = [
                      for (final group in ContentBlockGroup.values)
                        if (_blurStore.isGroupBlocked(group)) group,
                    ];
                    return SettingsRow(
                      icon: Icons.filter_alt_outlined,
                      title: '在线内容屏蔽组',
                      subtitle: _formatGroupSummary(activeGroups),
                      reading:
                          '${activeGroups.length}/${ContentBlockGroup.values.length}',
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openContentBlockSheet,
                    );
                  },
                ),
                const SettingsRowDivider(),
                SettingsReadout(
                  icon: Icons.shield_outlined,
                  title: '永久标签黑名单',
                  subtitle: '已启用 ${ContentRules.blockedTags.length} 条永久规则',
                  trailing: const _LockedChip(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsCard(
              code: 'Custom.',
              title: '自定义屏蔽标签',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _input,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _addTag(),
                              onChanged: (_) {
                                if (_feedback != null) {
                                  setState(() => _feedback = null);
                                }
                              },
                              onTapOutside: (_) =>
                                  FocusManager.instance.primaryFocus?.unfocus(),
                              decoration: InputDecoration(
                                hintText: '输入要屏蔽的标签',
                                hintStyle: channelMono(context, size: 12),
                                filled: true,
                                fillColor: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : const Color(0xFFF3F5F6),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide.none,
                                ),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: '添加屏蔽标签',
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: channelAccent,
                                  foregroundColor: Colors.white,
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: _addTag,
                                child: const Icon(Icons.add, size: 20),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_feedback != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _feedback!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _feedbackIsWarning
                                ? theme.colorScheme.error
                                : channelAccent,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      ListenableBuilder(
                        listenable: widget.store,
                        builder: (context, _) {
                          final tags = widget.store.tags;
                          if (tags.isEmpty) {
                            return Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.04)
                                    : const Color(0xFFF5F7F8),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: channelCardBorder(
                                    theme.brightness,
                                  ),
                                ),
                              ),
                              child: Text(
                                '暂无自定义屏蔽标签，输入标签后点 + 添加',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'CUSTOM // 已添加 ${tags.length} 条',
                                style: channelMono(
                                  context,
                                  size: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final tag in tags)
                                    _CustomTagChip(
                                      tag: tag,
                                      onRemove: () => _removeTag(tag),
                                    ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SettingsCard(
              code: 'Incognito.',
              title: '无痕浏览',
              children: [
                ListenableBuilder(
                  listenable: _incognito,
                  builder: (context, _) => SettingsSwitchRow(
                    icon: Icons.visibility_off_outlined,
                    title: '无痕浏览模式',
                    value: _incognito.enabled,
                    onChanged: (value) => _setIncognito(value),
                  ),
                ),
              ],
            ),
            const SettingsNote('不记录历史与观看进度；已有数据保留。'),
          ],
        ),
      ],
    );
  }

  Future<void> _setIncognito(bool value) async {
    try {
      await _incognito.setEnabled(value);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无痕浏览设置保存失败，请重试。')),
      );
    }
  }
}

class _SafetyModeChip extends StatelessWidget {
  const _SafetyModeChip({required this.mode});

  final NsfwFilter mode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final (icon, accent) = switch (mode) {
      NsfwFilter.sfwOnly => (Icons.visibility_off_outlined, channelAccent),
      NsfwFilter.includeNsfw => (
          Icons.visibility_outlined,
          theme.colorScheme.onSurfaceVariant,
        ),
      NsfwFilter.nsfwOnly => (
          Icons.local_fire_department,
          channelDanger,
        ),
    };
    final label = mode == NsfwFilter.sfwOnly ? '${mode.label}（默认）' : mode.label;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.35 : 0.25),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: mode == NsfwFilter.includeNsfw
                    ? theme.colorScheme.onSurface
                    : accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentBlockSheet extends StatelessWidget {
  const _ContentBlockSheet({required this.store});

  final SensitiveBlurStore store;

  static const _generalGroups = [
    ContentBlockGroup.aiGenerated,
    ContentBlockGroup.heavy,
    ContentBlockGroup.guro,
  ];

  static const _nsfwGroups = [
    ContentBlockGroup.nsfwMale,
    ContentBlockGroup.nsfwFurry,
    ContentBlockGroup.nsfwFutanari,
    ContentBlockGroup.nsfwNtr,
    ContentBlockGroup.nsfwTentacle,
  ];

  static IconData _iconFor(ContentBlockGroup group) => switch (group) {
        ContentBlockGroup.aiGenerated => Icons.auto_awesome_outlined,
        ContentBlockGroup.heavy => Icons.warning_amber_outlined,
        ContentBlockGroup.guro => Icons.dangerous_outlined,
        ContentBlockGroup.nsfwMale => Icons.male_outlined,
        ContentBlockGroup.nsfwFurry => Icons.pets_outlined,
        ContentBlockGroup.nsfwFutanari => Icons.transgender_outlined,
        ContentBlockGroup.nsfwNtr => Icons.heart_broken_outlined,
        ContentBlockGroup.nsfwTentacle => Icons.bug_report_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final hasActive = store.blockedGroups.isNotEmpty;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ChannelSheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '在线内容屏蔽组',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (hasActive)
                      TextButton(
                        onPressed: store.clearBlockedGroups,
                        child: const Text('重置'),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  '仅作用于在线发现与搜索；NSFW 组不会拦截全年龄内容。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ),
              Divider(
                height: 1,
                color: channelCardBorder(theme.brightness),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(12, 10, 12, 16 + bottomPad),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _ContentBlockSection(
                        code: 'General.',
                        title: '通用屏蔽',
                        groups: _generalGroups,
                        store: store,
                        iconFor: _iconFor,
                      ),
                      const SizedBox(height: 10),
                      _ContentBlockSection(
                        code: 'NSFW.',
                        title: 'NSFW 屏蔽',
                        groups: _nsfwGroups,
                        store: store,
                        iconFor: _iconFor,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ContentBlockSection extends StatelessWidget {
  const _ContentBlockSection({
    required this.code,
    required this.title,
    required this.groups,
    required this.store,
    required this.iconFor,
  });

  final String code;
  final String title;
  final List<ContentBlockGroup> groups;
  final SensitiveBlurStore store;
  final IconData Function(ContentBlockGroup) iconFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : const Color(0xFFF5F7F8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: channelCardBorder(theme.brightness),
          width: 0.75,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Row(
                children: [
                  Text(
                    code,
                    style: channelMono(
                      context,
                      size: 11,
                      fontWeight: FontWeight.w700,
                      color: channelAccent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...settingsDividedRows([
              for (final group in groups)
                SettingsSwitchRow(
                  icon: iconFor(group),
                  title: group.title,
                  value: store.isGroupBlocked(group),
                  onChanged: (value) => store.setGroupBlocked(group, value),
                ),
            ]),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _LockedChip extends StatelessWidget {
  const _LockedChip();

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: muted.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_outline, size: 11, color: muted),
          const SizedBox(width: 3),
          Text('已锁定', style: channelMono(context, size: 10)),
        ],
      ),
    );
  }
}

class _CustomTagChip extends StatelessWidget {
  const _CustomTagChip({
    required this.tag,
    required this.onRemove,
  });

  final String tag;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
      decoration: BoxDecoration(
        color: channelAccent.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: channelAccent.withValues(alpha: isDark ? 0.40 : 0.30),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '#$tag',
            style: channelMono(
              context,
              size: 12,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: '移除 $tag',
            child: InkWell(
              onTap: onRemove,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  Icons.close,
                  size: 15,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 标题显示模板选择弹窗中的单个选项卡片。
class _TitleTemplateOption extends StatelessWidget {
  const _TitleTemplateOption({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final TitleDisplayTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCupertino = isCupertinoPlatform(context);
    final activeColor =
        isDark ? HakoColors.accentLight : HakoColors.accentTextOnLight;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? channelAccent.withValues(alpha: isDark ? 0.16 : 0.10)
            : (isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF6F7F8)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
          side: BorderSide(
            color: selected
                ? channelAccent.withValues(alpha: isDark ? 0.45 : 0.35)
                : channelCardBorder(theme.brightness),
            width: HakoSpacing.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          splashFactory: isCupertino ? NoSplash.splashFactory : null,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: HakoInteraction.minTapTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          template.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600,
                            color: selected ? activeColor : null,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          template.description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked,
                    size: HakoInteraction.actionIcon,
                    color: selected
                        ? activeColor
                        : theme.colorScheme.onSurfaceVariant,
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

/// 代理设置弹窗的返回值；[proxy] 为 null 表示跟随系统。
class _ProxyChoice {
  const _ProxyChoice(this.proxy);

  final NetworkProxy? proxy;
}

class _ProxyDialog extends StatefulWidget {
  const _ProxyDialog({this.initial});

  final NetworkProxy? initial;

  @override
  State<_ProxyDialog> createState() => _ProxyDialogState();
}

class _ProxyDialogState extends State<_ProxyDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial?.authority ?? '');
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      Navigator.of(context).pop(const _ProxyChoice(null));
      return;
    }
    final proxy = NetworkProxy.tryParse(text);
    if (proxy == null) {
      setState(() => _error = '请输入 host:port，例如 127.0.0.1:7890。');
      return;
    }
    Navigator.of(context).pop(_ProxyChoice(proxy));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog.adaptive(
      surfaceTintColor: Colors.transparent,
      title: const Text('网络代理'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '手动代理优先于系统代理。留空并保存即跟随系统；'
            'Clash / Surge 等本地代理通常填 127.0.0.1:7890。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: '127.0.0.1:7890',
              hintStyle: channelMono(context, size: 12),
              isDense: true,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
      actions: [
        buildAdaptiveDialogAction(
          context,
          label: '取消',
          onPressed: () => Navigator.of(context).pop(),
        ),
        buildAdaptiveDialogAction(
          context,
          label: '跟随系统',
          onPressed: () => Navigator.of(context).pop(const _ProxyChoice(null)),
        ),
        buildAdaptiveDialogAction(
          context,
          label: '保存',
          isDefault: true,
          onPressed: _save,
        ),
      ],
    );
  }
}
