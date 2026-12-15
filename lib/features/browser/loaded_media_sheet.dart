import 'package:material_ui/material_ui.dart';

import 'loaded_media_snapshot.dart';

/// Read-only results. The existing 页面 action retains its scan/review/save
/// workflow; this section never preview-fetches, copies, or saves a resource.
class LoadedMediaSheet extends StatelessWidget {
  const LoadedMediaSheet({
    super.key,
    required this.capture,
    required this.ticket,
    required this.snapshot,
  });

  final LoadedMediaCapture capture;
  final int ticket;
  final LoadedMediaSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: capture,
      builder: (context, _) {
        final current = capture.isCurrent(ticket);
        final entries = current ? snapshot.entries : const <LoadedMediaLabel>[];
        final images = entries.where((e) => e.kind == LoadedMediaKind.image);
        final videos = entries.where((e) => e.kind == LoadedMediaKind.video);
        return SafeArea(
          top: false,
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.62,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                Text('已加载媒体', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                if (!current)
                  const Text('网页已变化，请关闭后重新查看。')
                else ...[
                  const Text(
                      '只显示当前文档能识别的加载记录，不是完整列表。站内切换若未重载网页，可能保留部分较早的记录。这里不显示地址，也不能保存。'),
                  const SizedBox(height: 16),
                  if (entries.isEmpty)
                    const Text('这页暂未检测到可识别的已加载图片或视频。')
                  else ...[
                    if (images.isNotEmpty) ..._group('图片', images),
                    if (videos.isNotEmpty) ..._group('视频', videos),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Iterable<Widget> _group(
    String label,
    Iterable<LoadedMediaLabel> entries,
  ) sync* {
    yield Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text('$label · ${entries.length}'),
    );
    for (final entry in entries) {
      yield ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(entry.host, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          entry.extension == null
              ? '$label · 格式未识别'
              : '$label · .${entry.extension}',
        ),
        leading: Icon(
          entry.kind == LoadedMediaKind.image
              ? Icons.image_outlined
              : Icons.video_file_outlined,
        ),
      );
    }
  }
}
