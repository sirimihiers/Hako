import 'package:material_ui/material_ui.dart';

import '../../design_system/platform/adaptive_dialog.dart';
import '../../design_system/primitives/hako_button.dart';
import '../../design_system/tokens/hako_interaction.dart';
import '../discover/library_download_executor.dart';
import '../discover/model/feed_item.dart';
import '../saved/data/download_manager.dart';

typedef _Choice = ({String quality, String label});

/// 详情和播放器复用同一入口。站方不提供下载或无法确认许可时不占用空间。
class VideoDownloadAction extends StatefulWidget {
  const VideoDownloadAction({
    super.key,
    required this.item,
    this.canAccess,
    this.compact = false,
    this.manager,
  });

  final FeedItem item;
  final bool Function()? canAccess;
  final bool compact;
  final DownloadManager? manager;

  @override
  State<VideoDownloadAction> createState() => _VideoDownloadActionState();
}

class _VideoDownloadActionState extends State<VideoDownloadAction> {
  DownloadManager get _manager => widget.manager ?? DownloadManager.shared;
  LibraryDownloadExecutor? _executor;
  List<_Choice> _choices = const [];
  int _generation = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    final executor = _manager.executor;
    if (executor is! LibraryDownloadExecutor) return;
    _executor = executor;
    executor.sourcesStore?.addListener(_refresh);
    executor.customBlockedTagsStore?.addListener(_refresh);
    _load();
  }

  void _detach() {
    _generation++;
    _executor?.sourcesStore?.removeListener(_refresh);
    _executor?.customBlockedTagsStore?.removeListener(_refresh);
    _executor = null;
    _choices = const [];
    _busy = false;
  }

  @override
  void didUpdateWidget(VideoDownloadAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item != widget.item || oldWidget.manager != widget.manager) {
      _detach();
      _attach();
    }
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      _choices = const [];
      _busy = false;
    });
    _load();
  }

  bool _current(int generation) =>
      mounted &&
      generation == _generation &&
      (widget.canAccess?.call() ?? true);

  Future<void> _load() async {
    final generation = ++_generation;
    final executor = _executor;
    if (executor == null || !_current(generation)) return;
    try {
      final result = await executor.videoOptions(widget.item);
      if (!_current(generation)) return;
      setState(() => _choices = [
            for (final option in result)
              (quality: option.quality, label: option.label),
          ]);
    } on Exception {
      // 不能确认许可时不显示下载入口，播放不受影响。
    }
  }

  Future<void> _enqueue() async {
    final generation = _generation;
    if (_busy || _choices.isEmpty || !_current(generation)) return;
    setState(() => _busy = true);
    try {
      final selected = _choices.length == 1
          ? _choices.single.quality
          : await _chooseQuality(
              context, _choices, _manager.preferredVideoQuality);
      if (selected == null || !_current(generation)) return;
      final task = await _manager.enqueue(
        widget.item,
        videoQuality: selected,
        canAccess: () => _current(generation),
      );
      if (!_current(generation)) return;
      _message(switch (task.status) {
        DownloadTaskStatus.completed => '视频已在收藏库。',
        DownloadTaskStatus.paused => '下载已暂停，可在下载管理中继续。',
        _ => '视频已加入下载管理。',
      });
    } on DownloadTaskFailure catch (error) {
      if (_current(generation)) {
        _message(error.message);
        _refresh();
      }
    } on Exception {
      if (_current(generation)) _message('未能确认下载许可，请稍后重试。');
    } finally {
      if (mounted && _generation == generation) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    if (_choices.isEmpty || !_current(_generation)) {
      return const SizedBox.shrink();
    }
    final onPressed = _busy ? null : _enqueue;
    const label = '下载视频';
    if (widget.compact) {
      return IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: const Icon(Icons.download_outlined),
      );
    }
    return OutlinedButton.icon(
      style: channelSecondaryButtonStyle(context),
      onPressed: onPressed,
      icon:
          const Icon(Icons.download_outlined, size: HakoInteraction.actionIcon),
      label: const Text(label),
    );
  }
}

Future<String?> _chooseQuality(
    BuildContext context, List<_Choice> options, String? preferred) {
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog.adaptive(
      title: const Text('下载清晰度'),
      surfaceTintColor: Colors.transparent,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final option in options)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, HakoInteraction.minTapTarget),
              ),
              onPressed: () => Navigator.pop(context, option.quality),
              child: Text(option.quality == preferred
                  ? '${option.label}（上次选择）'
                  : option.label),
            ),
        ],
      ),
      actions: [
        buildAdaptiveDialogAction(
          context,
          label: '取消',
          onPressed: () => Navigator.pop(context),
        ),
      ],
    ),
  );
}
