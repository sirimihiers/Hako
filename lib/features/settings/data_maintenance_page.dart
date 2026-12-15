import 'package:material_ui/material_ui.dart';

import '../../design_system/platform/adaptive_dialog.dart';
import '../../shared/channel/glass_top_bar.dart';
import '../saved/data/browse_history_store.dart';
import 'widgets/settings_components.dart';

class DataMaintenanceAction {
  const DataMaintenanceAction({
    required this.title,
    required this.description,
    required this.icon,
    required this.run,
    this.confirmation,
    this.destructive = true,
  });

  final String title;
  final String description;
  final IconData icon;
  final Future<String?> Function() run;
  final String? confirmation;

  /// A cache can be rebuilt but still requires confirmation before clearing.
  final bool destructive;
}

class CacheUsageDetails {
  const CacheUsageDetails({
    required this.encodedImageBytes,
    required this.decodedImageBytes,
    required this.metadataDiskBytes,
  });

  final int encodedImageBytes;
  final int decodedImageBytes;
  final int? metadataDiskBytes;
}

class DataMaintenancePage extends StatefulWidget {
  const DataMaintenancePage({
    super.key,
    required this.inspect,
    required this.clearImageCache,
    required this.clearMetadataCache,
    required this.browserActions,
    this.browserOptions = const [],
    this.inspectArchive,
    this.browseHistoryStore,
  });

  final Future<CacheUsageDetails> Function() inspect;
  final Future<void> Function() clearImageCache;
  final Future<void> Function() clearMetadataCache;
  final List<DataMaintenanceAction> browserActions;
  final List<Widget> browserOptions;
  final Future<int> Function()? inspectArchive;

  /// 测试可注入独立历史；不传则使用全局共享实例。
  final BrowseHistoryStore? browseHistoryStore;

  @override
  State<DataMaintenancePage> createState() => _DataMaintenancePageState();
}

class _DataMaintenancePageState extends State<DataMaintenancePage> {
  CacheUsageDetails? _usage;
  bool _reading = true;
  bool _readFailed = false;
  String? _clearing;
  int _inspection = 0;
  bool get _busy => _clearing != null;
  bool _confirming = false;
  Future<int>? _archiveBytes;
  late final BrowseHistoryStore _history =
      widget.browseHistoryStore ?? BrowseHistoryStore.shared;

  @override
  void initState() {
    super.initState();
    _history.load();
    _archiveBytes = widget.inspectArchive?.call();
    _inspect();
  }

  void _refreshStats() {
    setState(() => _archiveBytes = widget.inspectArchive?.call());
    _inspect();
  }

  Future<void> _inspect() async {
    final inspection = ++_inspection;
    setState(() {
      _reading = true;
      _readFailed = false;
    });
    try {
      final usage = await widget.inspect();
      if (mounted && inspection == _inspection) {
        setState(() => _usage = usage);
      }
    } catch (_) {
      if (mounted && inspection == _inspection) {
        setState(() => _readFailed = true);
      }
    } finally {
      if (mounted && inspection == _inspection) {
        setState(() => _reading = false);
      }
    }
  }

  Future<void> _perform(DataMaintenanceAction action) async {
    if (_busy || _confirming) return;
    if (action.confirmation case final message?) {
      _confirming = true;
      final confirmed = await showChannelConfirmDialog(
        context,
        title: action.title,
        message: message,
        confirmLabel: '确认清除',
        destructive: action.destructive,
      );
      _confirming = false;
      if (!mounted || !confirmed) return;
    }
    setState(() => _clearing = action.title);
    var feedback = '未能完成清除，请重试。';
    try {
      feedback = (await action.run()) ?? '${action.title}完成';
    } catch (_) {
      // Native/platform errors may contain private paths or website data.
    }
    if (!mounted) return;
    setState(() => _clearing = null);
    _inspect();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(feedback),
      ));
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < (1 << 30)) {
      return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  }

  Widget _action(DataMaintenanceAction action,
      {String? label, String? reading}) {
    final clearing = _clearing == action.title;
    return SettingsRow(
      icon: action.icon,
      title: label ?? action.title,
      subtitle: action.description,
      reading: reading,
      trailing: SettingsAction(
        danger: action.destructive,
        tooltip: action.title,
        onPressed: _busy ? null : () => _perform(action),
        label: clearing ? '清除中' : '清除',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final usage = _readFailed ? null : _usage;
    final disk = usage?.metadataDiskBytes;
    final status = _reading ? '正在统计…' : '暂时无法统计';
    final sections = [
      if (_archiveBytes != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsCard(
              code: 'Archive.',
              title: '收藏占用（不清理）',
              children: [
                FutureBuilder<int>(
                  future: _archiveBytes,
                  builder: (context, snapshot) => SettingsReadout(
                    icon: Icons.bookmark_outline,
                    title: '本地收藏文件',
                    reading: snapshot.hasError
                        ? '无法读取'
                        : snapshot.hasData
                            ? _size(snapshot.data!)
                            : '正在统计…',
                  ),
                ),
              ],
            ),
            const SettingsNote('含回收站文件，不含相册。'),
          ],
        ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCard(
            code: 'Cache.',
            title: '缓存占用',
            children: settingsDividedRows([
              _action(
                DataMaintenanceAction(
                  title: '清除图片缓存',
                  destructive: false,
                  description: usage == null
                      ? ''
                      : '下载数据 ${_size(usage.encodedImageBytes)} · 已解码 ${_size(usage.decodedImageBytes)}',
                  icon: Icons.memory,
                  confirmation: '只释放内存中的图片缓存，不会移除收藏或已下载的文件。继续吗？',
                  run: () async {
                    await widget.clearImageCache();
                    return null;
                  },
                ),
                label: '图片内存缓存',
                reading: usage == null
                    ? status
                    : _size(usage.encodedImageBytes + usage.decodedImageBytes),
              ),
              _action(
                DataMaintenanceAction(
                  title: '清除 Hanime1 列表缓存',
                  destructive: false,
                  description: '',
                  icon: Icons.storage_outlined,
                  confirmation: '下次打开会重新加载列表，不涉及视频、收藏或浏览记录。继续吗？',
                  run: () async {
                    await widget.clearMetadataCache();
                    return null;
                  },
                ),
                label: 'Hanime1 列表磁盘缓存',
                reading: disk == null ? status : _size(disk),
              ),
            ]),
          ),
          const SettingsNote('图片缓存占用内存，不占用磁盘空间。'),
        ],
      ),
      SettingsCard(
        code: 'History.',
        title: '浏览历史',
        children: [
          ListenableBuilder(
            listenable: _history,
            builder: (context, _) => _action(
              DataMaintenanceAction(
                title: '清除浏览历史',
                description: '',
                icon: Icons.history,
                confirmation: '将删除全部浏览记录，且无法恢复。收藏、下载与图片缓存不受影响。',
                run: () async {
                  await _history.clear();
                  return '浏览历史已清空';
                },
              ),
              label: '浏览记录',
              reading: '${_history.length} 条',
            ),
          ),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCard(
            code: 'Browser.',
            title: '内置浏览器',
            children: settingsDividedRows([
              ...widget.browserOptions,
              for (final action in widget.browserActions) _action(action),
              if (widget.browserActions.isEmpty)
                const SettingsReadout(
                  icon: Icons.info_outline,
                  title: '无法清理内置网页数据',
                  subtitle: '当前平台不支持此操作。',
                ),
            ]),
          ),
          if (widget.browserActions.isNotEmpty)
            const SettingsNote('网页数据由系统 WebView 管理，占用无法单独统计。'),
        ],
      ),
    ];

    return SettingsSubpage(
      title: '浏览器与缓存',
      word: 'BROWSER',
      subtitle: 'HAKO // BROWSER & STORAGE\nCACHE · WEBSITE DATA',
      actions: [
        TopBarAction(
          tooltip: '重新统计',
          icon: Icons.refresh,
          symbol: 'arrow.clockwise',
          onPressed: _reading || _busy ? null : _refreshStats,
        ),
      ],
      slivers: [
        SliverList.separated(
          itemCount: sections.length,
          itemBuilder: (context, index) => sections[index],
          separatorBuilder: (context, index) => const SizedBox(height: 12),
        ),
      ],
    );
  }
}
