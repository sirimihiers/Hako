import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../shared/channel_filter_popup.dart';
import '../../shared/channel_style.dart';
import 'data/hanime_browse_options.dart';
import 'data/hanime_browse_presets.dart';

class HanimeBrowsePresetsBar extends StatefulWidget {
  const HanimeBrowsePresetsBar({
    super.key,
    required this.active,
    required this.onApply,
    required this.store,
  });

  final HanimeBrowseOptions active;
  final ValueChanged<HanimeBrowseOptions> onApply;
  final HanimeBrowsePresets store;

  @override
  State<HanimeBrowsePresetsBar> createState() => _HanimeBrowsePresetsBarState();
}

class _HanimeBrowsePresetsBarState extends State<HanimeBrowsePresetsBar> {
  List<HanimeBrowseOptions>? _presets;
  bool _managing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final presets = await widget.store.load();
    if (mounted) setState(() => _presets = presets);
  }

  Future<void> _manage(BuildContext anchor) async {
    final presets = _presets;
    if (presets == null || _managing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _managing = true);
    final active = widget.active;
    final draft = presets.toSet();
    final result = await showChannelFilterPopup<List<HanimeBrowseOptions>>(
      context: context,
      anchorContext: anchor,
      maxWidth: 280,
      builder: (popupContext) => StatefulBuilder(
        builder: (context, update) => ChannelFilterPanel(
          title: '管理常用筛选',
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextButton(
                onPressed: draft.contains(active)
                    ? null
                    : () => update(() => draft.add(active)),
                child: Text('保存当前组合：${hanimeBrowsePresetLabel(active)}'),
              ),
              for (final preset in draft)
                ListTile(
                  dense: true,
                  title: Text(hanimeBrowsePresetLabel(preset)),
                  trailing: IconButton(
                    tooltip: '移除 ${hanimeBrowsePresetLabel(preset)}',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => update(() => draft.remove(preset)),
                  ),
                ),
            ],
          ),
          footer: Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () => Navigator.of(popupContext).pop(draft.toList()),
              child: const Text('完成'),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (result != null && !listEquals(result, presets)) {
      try {
        await widget.store.save(result);
        if (mounted) setState(() => _presets = result);
      } on Exception {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(const SnackBar(content: Text('常用筛选未能保存，请重试。')));
        }
      }
    }
    if (mounted) setState(() => _managing = false);
  }

  @override
  Widget build(BuildContext context) {
    final presets = _presets;
    if (presets == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '常用筛选',
                  style: channelMono(context, fontWeight: FontWeight.w700),
                ),
              ),
              Builder(
                builder: (anchor) => TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: _managing ? null : () => _manage(anchor),
                  child: const Text('管理'),
                ),
              ),
            ],
          ),
          if (presets.isEmpty)
            Text(
              '在「浏览范围」选择排序和类型后，可保存为常用组合。',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final preset in presets)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: FilterChip(
                        label: Text(hanimeBrowsePresetLabel(preset)),
                        selected: widget.active == preset,
                        selectedColor: channelAccent.withValues(alpha: 0.14),
                        checkmarkColor: channelAccent,
                        showCheckmark: true,
                        onSelected: preset == widget.active
                            ? (_) {}
                            : (_) => widget.onApply(preset),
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
