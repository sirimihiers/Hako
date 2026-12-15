import 'package:material_ui/material_ui.dart';

/// 在应用失活时遮盖整个 Flutter 导航层，保留当前页面及弹窗状态。
class AppPrivacyCover extends StatefulWidget {
  const AppPrivacyCover({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<AppPrivacyCover> createState() => _AppPrivacyCoverState();
}

class _AppPrivacyCoverState extends State<AppPrivacyCover> {
  late final AppLifecycleListener _listener;
  late bool _covered;

  bool _shouldCover(AppLifecycleState? state) =>
      state != null && state != AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    _covered = _shouldCover(WidgetsBinding.instance.lifecycleState);
    _listener = AppLifecycleListener(onStateChange: _onLifecycleChanged);
  }

  void _onLifecycleChanged(AppLifecycleState state) {
    final covered = _shouldCover(state);
    if (covered != _covered) setState(() => _covered = covered);
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final covered = _covered && widget.enabled;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: covered,
          child: AbsorbPointer(absorbing: covered, child: widget.child),
        ),
        if (covered)
          Semantics(
            label: 'Hako 隐私遮盖',
            child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
          ),
      ],
    );
  }
}
