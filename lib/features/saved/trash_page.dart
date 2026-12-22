import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../discover/data/content_rules.dart';
import '../discover/model/feed_item.dart';
import 'data/saved_database.dart';
import 'data/saved_rating_filter.dart';
import 'data/saved_repository.dart';

/// 回收站页：列出已软删除的作品，支持逐条恢复、彻底删除和一键清空。
class TrashPage extends StatelessWidget {
  const TrashPage({
    super.key,
    required this.repository,
    this.customBlockedTagsStore,
  });

  final SavedRepository repository;
  final CustomBlockedTagsStore? customBlockedTagsStore;

  @override
  Widget build(BuildContext context) {
    final store = customBlockedTagsStore;
    if (store == null) return _buildContent(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: channelBackground(theme.brightness),
      ),
      child: StreamBuilder<List<SavedItem>>(
        stream: repository.database.watchDeleted(),
        builder: (context, snapshot) {
          final items = snapshot.data;
          final hasItems = items != null && items.isNotEmpty;

          return Scaffold(
            extendBodyBehindAppBar: true,
            appBar: glassAwareAppBar(
              context,
              level: ChannelBarLevel.secondary,
              title: const Text('回收站'),
              actions: [
                if (hasItems)
                  TopBarAction(
                    tooltip: '清空回收站',
                    icon: Icons.delete_forever_outlined,
                    symbol: 'trash.slash',
                    onPressed: () => _confirmEmptyTrash(context, items.length),
                  ),
              ],
            ),
            body: Stack(
              children: [
                const Positioned.fill(
                  child: ChannelBackdrop(
                    word: 'TRASH',
                    subtitle: 'HAKO // RECYCLE BIN\nRESTORE OR PURGE FILES',
                  ),
                ),
                SafeArea(
                  top: false,
                  bottom: false,
                  child: Builder(
                    builder: (bodyContext) {
                      final topInset = channelTopInset(bodyContext);
                      final bottomInset =
                          MediaQuery.paddingOf(bodyContext).bottom;
                      if (snapshot.hasError) {
                        return Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: const ChannelEmptyCard(
                            code: 'Trash // ERROR',
                            message: '无法读取回收站，请稍后再试。',
                          ),
                        );
                      }
                      if (items == null) {
                        return Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: const Center(
                            child: CircularProgressIndicator.adaptive(),
                          ),
                        );
                      }
                      if (items.isEmpty) {
                        return Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: const ChannelEmptyCard(
                            code: 'Trash // CLEAN',
                            message: '回收站为空',
                          ),
                        );
                      }
                      return ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          topInset + 12,
                          12,
                          24 + bottomInset,
                        ),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final blockReason = savedItemBlockReason(
                            item,
                            blockedTagsStore: customBlockedTagsStore,
                          );
                          return _TrashCard(
                            item: item,
                            repository: repository,
                            isDark: isDark,
                            blockReason: blockReason,
                            onRestore: blockReason != null
                                ? null
                                : () => _restoreItem(context, item),
                            onDeleteForever: () =>
                                _confirmDeleteItem(context, item),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _restoreItem(BuildContext context, SavedItem item) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await repository.restoreFromTrash(
        item,
        blockedTagsStore: customBlockedTagsStore,
      );
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已恢复到收藏库。')));
    } on RestoreFromTrashFailure catch (error) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('恢复失败，请稍后重试。')));
    }
  }

  Future<void> _confirmDeleteItem(BuildContext context, SavedItem item) async {
    final ok = await showChannelConfirmDialog(
      context,
      title: '彻底删除',
      message: item.isOnlineReference == true
          ? '将永久删除这条收藏记录，无法恢复。确定继续吗？'
          : '将永久删除这条记录和本地文件，无法恢复。确定继续吗？',
      confirmLabel: '彻底删除',
      destructive: true,
    );
    if (ok) {
      await repository.deletePermanently(item);
    }
  }

  Future<void> _confirmEmptyTrash(BuildContext context, int count) async {
    final ok = await showChannelConfirmDialog(
      context,
      title: '清空回收站',
      message: '将永久删除回收站里的全部 $count 项及其本地文件，无法恢复。确定清空吗？',
      confirmLabel: '清空',
      destructive: true,
    );
    if (ok) {
      final removed = await repository.emptyTrash();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已彻底清理 $removed 项。')));
    }
  }
}

class _TrashCard extends StatelessWidget {
  const _TrashCard({
    required this.item,
    required this.repository,
    required this.isDark,
    required this.blockReason,
    required this.onRestore,
    required this.onDeleteForever,
  });

  final SavedItem item;
  final SavedRepository repository;
  final bool isDark;
  final SavedAccessBlockReason? blockReason;
  final VoidCallback? onRestore;
  final VoidCallback onDeleteForever;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final blocked = blockReason != null;
    final deletedAt = item.deletedAt?.toLocal();
    final deletedLabel = deletedAt == null
        ? ''
        : '${deletedAt.month.toString().padLeft(2, '0')}/'
            '${deletedAt.day.toString().padLeft(2, '0')} '
            '${deletedAt.hour.toString().padLeft(2, '0')}:'
            '${deletedAt.minute.toString().padLeft(2, '0')}';

    Widget thumb;
    Widget info;
    if (blocked) {
      final reason = blockReason!;
      final (title, detail) = switch (reason) {
        SavedAccessBlockReason.permanentBlacklist => (
            '已屏蔽的记录',
            '命中永久规则，不可恢复',
          ),
        SavedAccessBlockReason.customBlockedTag => (
            '已隐藏的记录',
            '命中屏蔽词，解除后可恢复',
          ),
        SavedAccessBlockReason.untrustedTags => (
            '标签异常的记录',
            '无法核验标签，暂不可恢复',
          ),
        SavedAccessBlockReason.loadingRules => (
            '正在核对规则…',
            '请等待屏蔽规则加载完成',
          ),
      };
      thumb = ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: const Center(
          child: Icon(Icons.visibility_off_outlined, size: 22),
        ),
      );
      info = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: channelMono(context, size: 10),
          ),
        ],
      );
    } else {
      final isVideo = item.kind == MediaKind.video.name;
      final rating = ContentRating.values.asNameMap()[item.rating] ??
          ContentRating.sensitive;
      final blurred = ratingRequiresBlur(rating);
      final path = isVideo
          ? repository.thumbnailPathOf(item)
          : repository.filePathOf(item);
      final cacheSize =
          (56 * MediaQuery.devicePixelRatioOf(context)).ceil().clamp(64, 256);
      thumb = item.isOnlineReference == true
          ? const Center(child: Icon(Icons.link, size: 22))
          : Image.file(
              File(path),
              cacheWidth: cacheSize,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => ColoredBox(
                color: theme.colorScheme.surfaceContainerHighest,
                child: Icon(
                  isVideo
                      ? Icons.videocam_outlined
                      : Icons.broken_image_outlined,
                  size: 22,
                ),
              ),
            );
      if (blurred) {
        thumb = ClipRect(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: thumb,
          ),
        );
      }
      final sourceLabel = SourceId.values.asNameMap()[item.source]?.label ??
          SourceId.custom.label;
      info = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                isVideo ? 'Vid.' : 'Pic.',
                style: channelMono(
                  context,
                  size: 10,
                  fontWeight: FontWeight.w700,
                  color: channelAccent,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '$sourceLabel · 删除于 $deletedLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: channelMono(context, size: 10),
          ),
        ],
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: channelCardColor(theme.brightness),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: channelCardBorder(theme.brightness),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(width: 56, height: 56, child: thumb),
            ),
            const SizedBox(width: 12),
            Expanded(child: info),
            IconButton(
              tooltip: blocked ? '不可恢复' : '恢复',
              icon: Icon(
                Icons.restore,
                color: blocked
                    ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4)
                    : channelAccent,
              ),
              onPressed: onRestore,
            ),
            IconButton(
              tooltip: '彻底删除',
              icon: const Icon(Icons.delete_forever_outlined),
              onPressed: onDeleteForever,
            ),
          ],
        ),
      ),
    );
  }
}
