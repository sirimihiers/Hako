import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../video/video_progress_store.dart';
import 'model/feed_item.dart';

/// Deliberately text-only: opening history never reveals an unblurred poster.
class ContinueWatchingRail extends StatefulWidget {
  const ContinueWatchingRail({
    super.key,
    required this.progressStore,
    required this.candidates,
    required this.onResume,
  });

  final VideoProgressStore progressStore;
  final Iterable<FeedItem> candidates;
  final ValueChanged<FeedItem> onResume;

  @override
  State<ContinueWatchingRail> createState() => _ContinueWatchingRailState();
}

class _ContinueWatchingRailState extends State<ContinueWatchingRail> {
  late Future<void> _load = widget.progressStore.load();

  @override
  void didUpdateWidget(covariant ContinueWatchingRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progressStore != widget.progressStore) {
      _load = widget.progressStore.load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
        future: _load,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox.shrink();
          }
          return ListenableBuilder(
            listenable: widget.progressStore,
            builder: (context, _) => _buildRail(context),
          );
        },
      );

  Widget _buildRail(BuildContext context) {
    final recent =
        widget.progressStore.recentWorks(widget.candidates, limit: 6);
    if (recent.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('继续观看', style: text.titleSmall),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final entry in recent)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: SizedBox(
                      width: 180,
                      child: OutlinedButton(
                        style: channelSecondaryButtonStyle(context),
                        onPressed: () => widget.onResume(entry.item),
                        child: Row(
                          children: [
                            const Icon(Icons.play_arrow, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.item.title ?? 'Hanime1',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    _positionLabel(entry.position),
                                    style: text.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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

String _positionLabel(Duration position) {
  final minutes = position.inMinutes;
  final seconds = (position.inSeconds % 60).toString().padLeft(2, '0');
  return '看到 $minutes:$seconds';
}
