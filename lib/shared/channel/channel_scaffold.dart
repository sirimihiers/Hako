import 'package:material_ui/material_ui.dart';

import '../channel_style.dart' show ChannelBackdrop, channelBackground;
import '../glass_top_bar.dart' show ChannelBarLevel, glassAwareAppBar;

/// Common page chrome and backdrop for the Hako channel pages.
///
/// [body] owns its scrolling, slivers, focus, safe-area padding and overlays.
/// The shell above this widget remains responsible for bottom navigation.
class ChannelScaffold extends StatelessWidget {
  const ChannelScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions = const <Widget>[],
    this.onTopBarDoubleTap,
    this.backdrop = const ChannelBackdrop(),
  });

  final Widget title;
  final List<Widget> actions;
  final VoidCallback? onTopBarDoubleTap;
  final Widget backdrop;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: channelBackground(theme.brightness),
      ),
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: glassAwareAppBar(
          context,
          level: ChannelBarLevel.primary,
          title: title,
          actions: actions,
          onDoubleTap: onTopBarDoubleTap,
        ),
        body: Stack(
          children: [
            Positioned.fill(child: backdrop),
            body,
          ],
        ),
      ),
    );
  }
}
