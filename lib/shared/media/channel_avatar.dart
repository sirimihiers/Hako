import 'package:material_ui/material_ui.dart';

import '../../design_system/primitives/hako_avatar.dart';
import '../media_headers.dart';

/// 将媒体来源 URL 和现有请求头转换成设计层使用的图片提供者。
class ChannelAvatar extends StatelessWidget {
  const ChannelAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 28,
    this.bordered = false,
  }) : _bylineGap = null;

  /// Real-image-only media byline. Loading and failure must not reserve the
  /// circle or its gap. Other uses keep the existing initial-based fallback.
  const ChannelAvatar.byline({
    super.key,
    required String url,
    required this.size,
    required double gap,
    this.bordered = false,
  })  : imageUrl = url,
        name = '',
        _bylineGap = gap;

  final double? _bylineGap;
  final String name;
  final String? imageUrl;
  final double size;
  final bool bordered;

  ImageProvider<Object> _avatarImageProvider(BuildContext context, String url) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodePx = (size * dpr).ceil().clamp(48, 256);
    return ResizeImage(
      NetworkImage(url, headers: networkMediaHeaders(mediaUrl: url)),
      width: decodePx,
      height: decodePx,
      policy: ResizeImagePolicy.fit,
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    final gap = _bylineGap;
    if (gap != null && url != null) return _byline(context, url, gap);
    return HakoAvatar(
      name: name,
      imageProvider: url == null ? null : _avatarImageProvider(context, url),
      size: size,
      bordered: bordered,
    );
  }

  Widget _byline(BuildContext context, String url, double gap) {
    // Only display HTTPS metadata. Never forward account/session headers.
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^https://[a-zA-Z0-9.-]+/').hasMatch(url)) {
      return const SizedBox.shrink();
    }
    return Image(
      image: _avatarImageProvider(context, url),
      excludeFromSemantics: true,
      fit: BoxFit.cover,
      width: size,
      height: size,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      frameBuilder: (context, child, frame, _) {
        if (frame == null) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsetsDirectional.only(end: gap),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: bordered
                  ? Border.all(
                      color: Colors.white.withValues(alpha: 0.85), width: 1.5)
                  : null,
            ),
            child: ClipOval(child: child),
          ),
        );
      },
    );
  }
}
