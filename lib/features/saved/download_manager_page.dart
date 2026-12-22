import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../discover/model/feed_item.dart';
import '../settings/widgets/settings_components.dart';
import 'data/download_manager.dart';
import 'data/saved_source_label.dart';

enum _QueueFilter {
  all('全部'),
  active('进行中'),
  paused('已暂停'),
  failed('失败'),
  completed('已完成');

  const _QueueFilter(this.label);

  final String label;

  bool matches(DownloadTask task) => switch (this) {
        _QueueFilter.all => true,
        _QueueFilter.active => task.isActive,
        _QueueFilter.paused => task.status == DownloadTaskStatus.paused,
        _QueueFilter.failed => task.status == DownloadTaskStatus.failed,
        _QueueFilter.completed => task.status == DownloadTaskStatus.completed ||
            task.status == DownloadTaskStatus.cancelled,
      };
}

/// 下载管理二级页：并发调节、异常中断恢复与逐条任务控制。
class DownloadManagerPage extends StatefulWidget {
  const DownloadManagerPage(
      {super.key, this.manager, this.customSourceNames = const {}});
  final Map<String, String> customSourceNames;

  /// 测试时传入；不传则使用全局共享实例。
  final DownloadManager? manager;

  @override
  State<DownloadManagerPage> createState() => _DownloadManagerPageState();
}

class _DownloadManagerPageState extends State<DownloadManagerPage> {
  late final DownloadManager _manager =
      widget.manager ?? DownloadManager.shared;
  _QueueFilter _filter = _QueueFilter.all;

  @override
  void initState() {
    super.initState();
    unawaited(_manager.load());
  }

  List<DownloadTask> get _visible => [
        for (final task in _manager.tasks)
          if (_filter.matches(task)) task
      ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final visible = _visible;
        return SettingsSubpage(
          title: '下载管理',
          word: 'QUEUE',
          subtitle: 'HAKO // DOWNLOAD QUEUE\nCONCURRENCY · RESUME · RECOVERY',
          slivers: [
            SliverToBoxAdapter(child: _queueCard()),
            if (_manager.interruptedCount > 0) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              SliverToBoxAdapter(child: _interruptedBanner()),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverToBoxAdapter(child: _filterChips()),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            if (visible.isEmpty)
              SliverToBoxAdapter(
                child: ChannelEmptyCard(
                  code: 'Queue // EMPTY',
                  message: _manager.tasks.isEmpty
                      ? '还没有下载任务。\n收藏或导出内容时会在这里排队。'
                      : '当前筛选下没有任务。',
                ),
              )
            else
              SliverList.separated(
                itemCount: visible.length,
                itemBuilder: (context, index) =>
                    _taskTile(context, visible[index]),
                separatorBuilder: (context, index) => const SizedBox(height: 8),
              ),
          ],
        );
      },
    );
  }

  Widget _queueCard() {
    final theme = Theme.of(context);
    return SettingsCard(
      code: 'Queue.',
      title: '队列与并发',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '同时下载',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (var value = DownloadManager.minConcurrent;
                  value <= DownloadManager.maxConcurrentLimit;
                  value++) ...[
                if (value > DownloadManager.minConcurrent)
                  const SizedBox(width: 6),
                ChoiceChip(
                  label: Text('$value'),
                  selected: _manager.maxConcurrent == value,
                  onSelected: (_) => _manager.setMaxConcurrent(value),
                ),
              ],
            ],
          ),
        ),
        const SettingsRowDivider(),
        SettingsReadout(
          icon: Icons.queue_outlined,
          title: '任务概览',
          subtitle: '排队 ${_manager.activeCount - _manager.downloadingCount}'
              ' · 下载中 ${_manager.downloadingCount}'
              ' · 已暂停 ${_manager.pausedCount}'
              ' · 失败 ${_manager.failedCount}'
              ' · 已完成 ${_manager.completedCount}',
        ),
        const SettingsRowDivider(),
        SettingsRow(
          icon: Icons.cleaning_services_outlined,
          title: '清理已完成',
          subtitle: '只移除已完成记录，不删除收藏库里的文件',
          trailing: OutlinedButton(
            style: channelSecondaryButtonStyle(context),
            onPressed:
                _manager.completedCount == 0 ? null : _manager.clearCompleted,
            child: const Text('清理'),
          ),
        ),
        if (_manager.retryableFailedCount > 0) ...[
          const SettingsRowDivider(),
          SettingsRow(
            icon: Icons.refresh,
            title: '重试失败任务',
            subtitle: '仅重试 ${_manager.retryableFailedCount} 个临时失败项，跳过规则或授权限制',
            trailing: OutlinedButton(
              style: channelSecondaryButtonStyle(context),
              onPressed: _manager.retryAllFailed,
              child: const Text('重试可重试项'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _interruptedBanner() {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: channelAccent.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.16 : 0.12,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: channelAccent.withValues(alpha: 0.5),
          width: 0.75,
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.restart_alt,
            size: HakoInteraction.mediaIcon,
            color: channelAccent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '上次退出时有 ${_manager.interruptedCount} 个任务中断，已暂停等待确认。',
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _manager.resumeInterrupted,
            child: const Text('全部继续'),
          ),
        ],
      ),
    );
  }

  Widget _filterChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final filter in _QueueFilter.values)
          ChoiceChip(
            label: Text(filter.label),
            selected: _filter == filter,
            onSelected: (_) => setState(() => _filter = filter),
          ),
      ],
    );
  }

  Widget _taskTile(BuildContext context, DownloadTask task) {
    final theme = Theme.of(context);
    final status = _statusLabel(task);
    final progress = task.progress;
    final sourceLabel = resolveSavedSourceLabel(
        source: task.source,
        pageUrl: task.pageUrl,
        customSourceNames: widget.customSourceNames);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
      decoration: BoxDecoration(
        color: channelCardColor(theme.brightness),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: channelCardBorder(theme.brightness),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                task.kind == MediaKind.video
                    ? Icons.movie_outlined
                    : Icons.image_outlined,
                size: HakoInteraction.statusIcon,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  task.title.isEmpty ? task.authorName : task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _statusBadge(context, status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              sourceLabel,
              if (task.videoQuality case final quality?)
                videoQualityLabel(quality),
              if (task.authorName.isNotEmpty) task.authorName,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 6,
              value: switch (task.status) {
                DownloadTaskStatus.completed => 1,
                DownloadTaskStatus.failed => 1,
                DownloadTaskStatus.queued => 0,
                _ => progress,
              },
              backgroundColor:
                  channelCardBorder(theme.brightness).withValues(alpha: 0.6),
              color: task.status == DownloadTaskStatus.failed
                  ? channelDanger
                  : channelAccent,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  _progressText(task),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: task.status == DownloadTaskStatus.failed
                        ? channelDanger
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              ..._taskActions(task),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _taskActions(DownloadTask task) {
    Widget action({
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
      bool danger = false,
    }) {
      return SizedBox(
        width: HakoInteraction.minTapTarget,
        height: HakoInteraction.minTapTarget,
        child: IconButton(
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          iconSize: HakoInteraction.actionIcon,
          color: danger ? channelDanger : null,
          onPressed: onPressed,
          icon: Icon(icon),
        ),
      );
    }

    return switch (task.status) {
      DownloadTaskStatus.queued => [
          action(
            tooltip: '取消',
            icon: Icons.close,
            onPressed: () => _manager.cancel(task.id),
          ),
          action(
            tooltip: '删除',
            icon: Icons.delete_outline,
            danger: true,
            onPressed: () => _manager.remove(task.id),
          ),
        ],
      DownloadTaskStatus.downloading => [
          action(
            tooltip: '暂停',
            icon: Icons.pause,
            onPressed: () => _manager.pause(task.id),
          ),
          action(
            tooltip: '取消',
            icon: Icons.close,
            onPressed: () => _manager.cancel(task.id),
          ),
        ],
      DownloadTaskStatus.paused => [
          action(
            tooltip: '继续',
            icon: Icons.play_arrow,
            onPressed: () => _manager.resume(task.id),
          ),
          action(
            tooltip: '删除',
            icon: Icons.delete_outline,
            danger: true,
            onPressed: () => _manager.remove(task.id),
          ),
        ],
      DownloadTaskStatus.failed => [
          if (task.canRetry)
            action(
              tooltip: '重试',
              icon: Icons.refresh,
              onPressed: () => _manager.retry(task.id),
            ),
          action(
            tooltip: '删除',
            icon: Icons.delete_outline,
            danger: true,
            onPressed: () => _manager.remove(task.id),
          ),
        ],
      DownloadTaskStatus.cancelled => [
          if (task.canRetry)
            action(
              tooltip: '重试',
              icon: Icons.refresh,
              onPressed: () => _manager.retry(task.id),
            ),
          action(
            tooltip: '删除',
            icon: Icons.delete_outline,
            danger: true,
            onPressed: () => _manager.remove(task.id),
          ),
        ],
      DownloadTaskStatus.completed => [
          action(
            tooltip: '删除',
            icon: Icons.delete_outline,
            danger: true,
            onPressed: () => _manager.remove(task.id),
          ),
        ],
    };
  }

  ({String label, Color tint, Color foreground}) _statusLabel(
      DownloadTask task) {
    final brightness = Theme.of(context).brightness;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final accentFg = HakoColors.accentText(brightness);
    final dangerFg = HakoColors.dangerText(brightness);
    return switch (task.status) {
      DownloadTaskStatus.queued => (
          label: '排队中',
          tint: channelAccent,
          foreground: accentFg,
        ),
      DownloadTaskStatus.downloading => (
          label: '下载中',
          tint: channelAccent,
          foreground: accentFg,
        ),
      DownloadTaskStatus.paused => (
          label: task.interruptedByRestart ? '已中断' : '已暂停',
          tint: muted,
          foreground: muted,
        ),
      DownloadTaskStatus.completed => (
          label: '已完成',
          tint: channelAccent,
          foreground: accentFg,
        ),
      DownloadTaskStatus.failed => (
          label: switch (task.effectiveFailureKind) {
            final kind? when kind != DownloadFailureKind.retryable =>
              kind.label,
            _ => '失败',
          },
          tint: channelDanger,
          foreground: dangerFg,
        ),
      DownloadTaskStatus.cancelled => (
          label: '已取消',
          tint: muted,
          foreground: muted,
        ),
    };
  }

  Widget _statusBadge(
    BuildContext context,
    ({String label, Color tint, Color foreground}) status,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: status.tint.withValues(
          alpha: Theme.of(context).brightness == Brightness.dark ? 0.2 : 0.12,
        ),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        status.label,
        style: channelMono(context, size: 10, color: status.foreground),
      ),
    );
  }

  static String _progressText(DownloadTask task) {
    if (task.status == DownloadTaskStatus.failed) {
      final raw = task.errorMessage?.trim();
      if (raw != null && raw.isNotEmpty) return raw;
      return switch (task.effectiveFailureKind) {
        DownloadFailureKind.reconfirmRequired => '授权已失效，请返回作品重新确认。',
        DownloadFailureKind.sourceUnavailable => '当前来源已停用或卸载，无法继续下载。',
        DownloadFailureKind.policyBlocked => '内容不符合保存规则，已禁止下载。',
        _ => '下载失败，请稍后重试。',
      };
    }
    if (task.status == DownloadTaskStatus.completed) {
      return task.savedItemId == null ? '已保存' : '已保存 · 收藏 #${task.savedItemId}';
    }
    if (task.status == DownloadTaskStatus.queued) return '等待开始';
    if (task.status == DownloadTaskStatus.cancelled) return '已取消';
    final received = _formatBytes(task.receivedBytes);
    if (task.totalBytes <= 0) return '已接收 $received';
    final percent = ((task.progress ?? 0) * 100).toStringAsFixed(0);
    return '$received / ${_formatBytes(task.totalBytes)} · $percent%';
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}
