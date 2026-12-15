/// Presentation data for a channel card: no provider, database or callbacks.
///
/// Features determine the content rating and whether a preview is revealed.
class MediaCardData {
  const MediaCardData({
    required this.isVideo,
    required this.aspectRatio,
    required this.authorName,
    required this.sourceLabel,
    this.authorAvatarUrl,
    this.title,
    this.metaRight,
    this.sensitive = false,
    this.badgeLabel,
    this.blurred = false,
    this.accentFooter = false,
  });

  final bool isVideo;
  final double aspectRatio;
  final String authorName;
  final String sourceLabel;
  final String? authorAvatarUrl;
  final String? title;
  final String? metaRight;
  final bool sensitive;
  final String? badgeLabel;
  final bool blurred;
  final bool accentFooter;
}
