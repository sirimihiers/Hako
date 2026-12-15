import 'package:material_ui/material_ui.dart';

import '../../design_system/platform/adaptive_dialog.dart';
import '../../design_system/tokens/hako_colors.dart';
import '../../shared/channel/glass_top_bar.dart';
import '../../shared/states/channel_empty_state.dart';
import '../discover/data/feed_diagnostic_log.dart';
import 'feed_diagnostic_export.dart';
import 'widgets/settings_components.dart';

class FeedDiagnosticLogPage extends StatefulWidget {
  const FeedDiagnosticLogPage({
    super.key,
    required this.log,
    this.saveLog,
  });

  final FeedDiagnosticLog log;
  final Future<bool> Function(String text)? saveLog;

  @override
  State<FeedDiagnosticLogPage> createState() => _FeedDiagnosticLogPageState();
}

class _FeedDiagnosticLogPageState extends State<FeedDiagnosticLogPage> {
  final _levels = FeedDiagnosticLevel.values.toSet();
  final _selected = Set<FeedDiagnosticEntry>.identity();
  bool _selecting = false;
  bool _exporting = false;

  bool get _savingFile => widget.saveLog != null || canSaveFeedDiagnosticLog;

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  Future<void> _clear() async {
    final confirmed = await showChannelConfirmDialog(
      context,
      title: '清除请求日志？',
      message: '只清除本次运行已记录的订阅源请求，不影响订阅、缓存和收藏。',
      confirmLabel: '清除',
      destructive: true,
    );
    if (!mounted || !confirmed) return;
    setState(() {
      _selected.clear();
      _selecting = false;
    });
    widget.log.clear();
  }

  Future<void> _export(List<FeedDiagnosticEntry> entries) async {
    if (_exporting || entries.isEmpty) return;
    final savingFile = _savingFile;
    final save = widget.saveLog ??
        (savingFile ? saveFeedDiagnosticLog : copyFeedDiagnosticLog);
    setState(() => _exporting = true);
    try {
      final completed = await save(formatFeedDiagnosticExport(entries));
      if (completed && mounted) {
        _notice(savingFile
            ? '已保存 ${entries.length} 条日志'
            : '已复制 ${entries.length} 条日志');
      }
    } catch (_) {
      if (mounted) _notice(savingFile ? '日志未保存，请重试。' : '无法复制日志，请重试。');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _notice(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _setLevel(FeedDiagnosticLevel level, bool value) => setState(() {
        if (value) {
          _levels.add(level);
        } else {
          _levels.remove(level);
          _selected.removeWhere((entry) => entry.level == level);
        }
      });

  void _setEntry(FeedDiagnosticEntry entry, bool value) => setState(() {
        // Retain only live entries even if background requests evict old rows.
        _selected.retainAll(widget.log.entries);
        if (value) {
          _selected.add(entry);
        } else {
          _selected.remove(entry);
        }
      });

  Widget _check(String label, bool checked, ValueChanged<bool> onChanged) =>
      MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onChanged(!checked),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox.adaptive(
                  value: checked,
                  activeColor: channelAccent,
                  onChanged: (value) => onChanged(value ?? false),
                ),
                Text(label),
              ],
            ),
          ),
        ),
      );

  Widget _entry(FeedDiagnosticEntry entry) {
    final details = [
      '${entry.level.label} · ${entry.operation}',
      '${entry.elapsedMs} 毫秒',
      if (entry.httpStatus case final code?) 'HTTP $code',
      if (entry.itemCount case final count?) '返回 $count 条',
    ].join(' · ');
    final label = '${entry.sourceLabel} · ${entry.statusLabel}';
    final icon = switch (entry.level) {
      FeedDiagnosticLevel.error => Icons.error_outline,
      FeedDiagnosticLevel.warning => Icons.warning_amber_outlined,
      FeedDiagnosticLevel.info => Icons.receipt_long_outlined,
    };
    final subtitle = '${_formatTime(entry.time)}\n$details';
    final error = entry.level == FeedDiagnosticLevel.error;
    if (!_selecting) {
      return SettingsReadout(
          icon: icon, danger: error, title: label, subtitle: subtitle);
    }
    final checked = _selected.contains(entry);
    return MergeSemantics(
      child: SettingsRow(
        icon: icon,
        danger: error,
        title: label,
        subtitle: subtitle,
        onTap: () => _setEntry(entry, !checked),
        trailing: Tooltip(
          message: '选择 $label',
          child: Checkbox.adaptive(
            value: checked,
            activeColor: channelAccent,
            onChanged: (value) => _setEntry(entry, value ?? false),
          ),
        ),
      ),
    );
  }

  Widget _button(String label, VoidCallback? onPressed) => SettingsAction(
        label: label,
        tooltip: label,
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.log,
        builder: (context, _) {
          final all = widget.log.entries;
          final entries = all
              .where((entry) => _levels.contains(entry.level))
              .toList(growable: false);
          final selected =
              entries.where(_selected.contains).toList(growable: false);
          final selecting = _selecting && all.isNotEmpty;
          final exportable = selecting ? selected : entries;
          final verb = _savingFile ? '导出' : '复制';
          return SettingsSubpage(
            title: '订阅源日志',
            word: 'REQUESTS',
            subtitle: 'HAKO // FEED SOURCES\nREQUEST LOG',
            actions: [
              if (all.isNotEmpty)
                TopBarAction(
                  tooltip: '清除日志',
                  icon: Icons.delete_outline,
                  symbol: 'trash',
                  onPressed: _exporting ? null : _clear,
                ),
            ],
            slivers: [
              SliverToBoxAdapter(
                child: SettingsCard(
                  code: 'View.',
                  title: '日志级别（可多选）',
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Wrap(
                        children: [
                          for (final level in FeedDiagnosticLevel.values)
                            _check(level.label, _levels.contains(level),
                                (value) => _setLevel(level, value)),
                        ],
                      ),
                    ),
                    const SettingsRowDivider(),
                    const SettingsReadout(
                      icon: Icons.lock_outline,
                      title: '仅记录本次运行',
                      subtitle: '不记录网址参数、Cookie 或搜索词。',
                    ),
                    if (entries.isNotEmpty || selecting)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (selecting)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text('已选 ${selected.length} 条',
                                    style:
                                        Theme.of(context).textTheme.bodySmall),
                              ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                if (selecting) ...[
                                  if (entries.isNotEmpty)
                                    _button(
                                        selected.length == entries.length
                                            ? '取消全选'
                                            : '全选筛选结果', () {
                                      setState(() {
                                        // 直接读当前选择，避免用到本次 build 的快照。
                                        final wasAllSelected =
                                            _selected.length == entries.length;
                                        _selected.clear();
                                        if (!wasAllSelected) {
                                          _selected.addAll(entries);
                                        }
                                      });
                                    }),
                                  _button(
                                      '退出选择',
                                      () => setState(() {
                                            _selecting = false;
                                            _selected.clear();
                                          })),
                                ] else
                                  _button(
                                      '选择记录',
                                      () => setState(() {
                                            _selecting = true;
                                            _selected.clear();
                                          })),
                                if (exportable.isNotEmpty)
                                  _button(
                                    _exporting
                                        ? '正在处理…'
                                        : selecting
                                            ? '$verb所选'
                                            : '$verb筛选结果',
                                    _exporting
                                        ? null
                                        : () => _export(exportable),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              if (entries.isEmpty)
                SliverToBoxAdapter(
                  child: ChannelEmptyCard(
                    code: 'Logs.',
                    outerPadding: const EdgeInsets.only(top: 12),
                    message: all.isEmpty
                        ? '暂无日志。打开「发现」或在线搜索后，回来查看请求结果。'
                        : _levels.isEmpty
                            ? '没有勾选日志级别。'
                            : '所选级别暂无记录。',
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(top: 12),
                  sliver: SliverToBoxAdapter(
                    child: SettingsCard(
                      code: 'Logs.',
                      title: '请求记录（${entries.length} 条）',
                      children:
                          settingsDividedRows(entries.map(_entry).toList()),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}
