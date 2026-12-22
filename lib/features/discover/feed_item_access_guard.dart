import 'package:material_ui/material_ui.dart';

import '../../design_system/primitives/hako_button.dart';
import 'feed_controller.dart';

/// 把当前 FeedController 的更新继续转发给已打开的在线媒体路由。
class FeedControllerReference extends ChangeNotifier {
  FeedControllerReference(FeedController value) : _value = value {
    _value.addListener(notifyListeners);
  }

  FeedController _value;
  FeedController get value => _value;

  set value(FeedController next) {
    _value.removeListener(notifyListeners);
    _value = next;
    _value.addListener(notifyListeners);
    notifyListeners();
  }

  @override
  void dispose() {
    _value.removeListener(notifyListeners);
    super.dispose();
  }
}

/// 在线作品在详情或大图打开后也可能收到新的屏蔽标签。
class FeedItemAccessGuard extends StatelessWidget {
  const FeedItemAccessGuard({
    super.key,
    required this.controller,
    required this.canAccess,
    required this.child,
    this.showBlockedMessage = true,
  });

  final FeedControllerReference controller;
  final bool Function() canAccess;
  final Widget child;
  final bool showBlockedMessage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        child: child,
        builder: (context, child) => canAccess()
            ? child!
            : !showBlockedMessage
                ? const SizedBox.shrink()
                : Material(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: SafeArea(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('此作品已被屏蔽。'),
                              const SizedBox(height: 12),
                              FilledButton.tonal(
                                style: channelTonalButtonStyle(context),
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('关闭'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
      );
}
