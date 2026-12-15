import 'package:material_ui/material_ui.dart';

enum MediaThumbnailFallback { brokenImage, mediaIcon }

/// The same crop, cache and error surface for local and remote thumbnails.
///
/// The caller supplies the [ImageProvider], including any source-specific
/// request headers. A missing preview does not attempt to load media. The
/// card controls masking of the entire rendered thumbnail.
class MediaThumbnail extends StatelessWidget {
  const MediaThumbnail({
    super.key,
    required this.isVideo,
    this.image,
    this.fallbackImage,
    this.onUseFallback,
    this.onPrimaryFrame,
    this.loadingImage,
    this.lastResortImage,
    this.onPreviewFrame,
    this.useFallbackWhileLoading = false,
    this.errorFallback = MediaThumbnailFallback.brokenImage,
    this.loading,
    this.onRetry,
  });

  final bool isVideo;
  final ImageProvider<Object>? image;
  final ImageProvider<Object>? fallbackImage;
  final VoidCallback? onUseFallback;
  final VoidCallback? onPrimaryFrame;
  final ImageProvider<Object>? loadingImage;
  final ImageProvider<Object>? lastResortImage;
  final ValueChanged<ImageProvider<Object>>? onPreviewFrame;
  final bool useFallbackWhileLoading;
  final MediaThumbnailFallback errorFallback;
  final Widget? loading;
  final VoidCallback? onRetry;

  Widget _mediaIcon(BuildContext context) => ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Center(
          child: Icon(isVideo ? Icons.videocam_outlined : Icons.image_outlined),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final provider = image;
    if (provider == null) return _mediaIcon(context);
    return _image(provider, fallbackImage, isPrimary: true);
  }

  Widget _image(
    ImageProvider<Object> provider,
    ImageProvider<Object>? alternative, {
    bool isPrimary = false,
  }) =>
      Image(
        image: provider,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, synchronouslyLoaded) {
          if (frame != null || synchronouslyLoaded) {
            if (isPrimary) onPrimaryFrame?.call();
            onPreviewFrame?.call(provider);
            return child;
          }
          if (isPrimary && useFallbackWhileLoading) {
            final temporary = loadingImage ?? alternative;
            if (temporary != null) {
              onUseFallback?.call();
              return _image(temporary, null);
            }
          }
          return loading ?? child;
        },
        errorBuilder: (context, error, stackTrace) {
          if (alternative != null) {
            onUseFallback?.call();
            return _image(alternative, isPrimary ? lastResortImage : null);
          }
          final fallback = errorFallback == MediaThumbnailFallback.mediaIcon
              ? _mediaIcon(context)
              : const Center(child: Icon(Icons.broken_image_outlined));
          final retry = onRetry;
          if (retry == null) return fallback;
          return Semantics(
            label: '重试缩略图',
            button: true,
            child: GestureDetector(onTap: retry, child: fallback),
          );
        },
      );
}
