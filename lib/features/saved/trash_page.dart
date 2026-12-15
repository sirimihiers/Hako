import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import '../discover/model/feed_item.dart';
import 'data/saved_database.dart';
import 'data/saved_repository.dart';

/// 回收站页：列出已软删除的作品，支持逐条恢复、彻底删除和一键清空。
class TrashPage extends StatelessWidget {
  const TrashPage({super.key, required this.repository});

  final SavedRepository repository;

  @override
  Widget build(BuildContext context) {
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
                            message:
                                '回收站是空的。\n在作品详情里点「移入回收站」后，内容会先暂存在这里。',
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
                          return _TrashCard(
                            item: item,
                            repository: repository,
                            isDark: isDark,
                            onRestore: () async {
                              await repository.restoreFromTrash(item);
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  const SnackBar(content: Text('已恢复到收藏库。')),
                                );
                            },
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
    required this.onRestore,
    required this.onDeleteForever,
  });

  final SavedItem item;
  final SavedRepository repository;
  final bool isDark;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isVideo = item.kind == MediaKind.video.name;
    final rating = ContentRating.values.byName(item.rating);
    final blurred = ratingRequiresBlur(rating);
    final path = isVideo
        ? repository.thumbnailPathOf(item)
        : repository.filePathOf(item);
    final deletedAt = item.deletedAt?.toLocal();
    final deletedLabel = deletedAt == null
        ? ''
        : '${deletedAt.month.toString().padLeft(2, '0')}/'
            '${deletedAt.day.toString().padLeft(2, '0')} '
            '${deletedAt.hour.toString().padLeft(2, '0')}:'
            '${deletedAt.minute.toString().padLeft(2, '0')}';

    Widget thumb = item.isOnlineReference == true
        ? const Center(child: Icon(Icons.link, size: 22))
        : Image.file(
            File(path),
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => ColoredBox(
              color: theme.colorScheme.surfaceContainerHighest,
              child: Icon(
                isVideo ? Icons.videocam_outlined : Icons.broken_image_outlined,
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
            Expanded(
              child: Column(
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
                    '${SourceId.values.byName(item.source).label} · 删除于 $deletedLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: channelMono(context, size: 10),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '恢复',
              icon: const Icon(Icons.restore, color: channelAccent),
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
