import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/media/media_card_data.dart';
import '../../shared/media/media_thumbnail.dart';
import '../../shared/title_display_preference.dart';
import '../saved/data/saved_repository.dart' show reusableOnlineWorkPage;
import 'data/metadata_url.dart';
import 'feed_image_preview.dart';
import 'model/feed_item.dart';
import 'saved_source_names.dart';

/// Keep a circle's actual name intact for local following; the prefix belongs
/// to the card and viewer presentation only.
extension FeedAttribution on FeedItem {
  String get sourceCaption =>
      safeSourceName(displaySourceLabel) ?? source.label;

  String get authorCaption => authorRole == FeedAuthorRole.circle
      ? '社团 · $displayAuthorName'
      : displayAuthorName;

  String? get displayAvatar {
    if (authorRole != FeedAuthorRole.author || authorAvatarUrl == null) {
      return null;
    }
    final host = Uri.tryParse(pageUrl)?.host;
    final adapter = switch (source) {
      SourceId.bluesky => AvatarSource.bluesky,
      SourceId.deviantArt => AvatarSource.deviantArt,
      SourceId.custom when host == 'www.pixiv.net' || host == 'pixiv.net' =>
        AvatarSource.pixiv,
      SourceId.custom when host == 'x.com' || host == 'twitter.com' =>
        AvatarSource.x,
      _ => null,
    };
    return adapter?.read(authorAvatarUrl);
  }

  String? get displayOrigin {
    final value = publicMetadataUrl(originSourceUrl, allowHttp: true);
    return value == pageUrl ? null : value;
  }

  String get displayPage {
    if ((source == SourceId.hanime || source == SourceId.hanimeBookmarks) &&
        RegExp(r'^https://(?:www\.)?hanime1\.me/watch\?v=[1-9][0-9]{0,17}$')
            .hasMatch(pageUrl)) {
      return pageUrl;
    }
    return reusableOnlineWorkPage(pageUrl) ?? '';
  }
}

String? _feedMetaRight(FeedItem item) {
  if (item.kind == MediaKind.video) {
    return formatMediaDuration(item.durationSeconds);
  }
  final pages = item.pixivPageCount;
  if (pages != null && pages > 1) {
    return '1/$pages';
  }
  return null;
}

/// Convert feed metadata once for both discover and remote search.
MediaCardData feedMediaCardData(
  FeedItem item, {
  required bool revealed,
  TitleDisplayTemplate? titleTemplate,
}) {
  final sensitive = ratingRequiresBlur(item.rating);
  return MediaCardData(
    isVideo: item.kind == MediaKind.video,
    aspectRatio: item.aspectRatio,
    authorName: item.authorCaption,
    authorAvatarUrl: item.displayAvatar,
    sourceLabel: item.sourceCaption,
    title: formatFeedItemTitle(
      item,
      template: titleTemplate ?? TitleDisplayPreference.shared.template,
    ),
    metaRight: _feedMetaRight(item),
    sensitive: sensitive,
    badgeLabel: ratingBadgeLabel(item.rating),
    blurred: sensitive && !revealed,
  );
}

double feedMediaCardHeight(FeedItem item) {
  final hasTitle = (item.title?.trim().isNotEmpty ?? false) ||
      (item.rawTitle?.trim().isNotEmpty ?? false) ||
      (item.localizedTitle?.trim().isNotEmpty ?? false);
  return 1 / clampChannelAspectRatio(item.aspectRatio) +
      (hasTitle ? 0.55 : 0.35);
}

/// Online preview adapter. Public URL fallback and error style are selected by
/// the feature; the thumbnail keeps the caller's source-specific headers.
typedef FeedPreviewTap = void Function(
  ImageProvider<Object>? gridImage,
  String? originalUrl,
  Object? motionTag,
);

typedef ResolveVisibleOriginal = Future<String?> Function(
  FeedItem item,
  bool Function() stillNeeded,
);

class FeedChannelCard extends StatefulWidget {
  const FeedChannelCard({
    super.key,
    required this.item,
    required this.revealed,
    required this.onTap,
    this.resolveOriginal,
    this.fallbackToMediaUrl = false,
    this.showVideoPlayBadge = false,
    this.titleTemplate,
  });

  final FeedItem item;
  final bool revealed;
  final FeedPreviewTap onTap;
  final ResolveVisibleOriginal? resolveOriginal;
  final bool fallbackToMediaUrl;
  final bool showVideoPlayBadge;
  final TitleDisplayTemplate? titleTemplate;

  @override
  State<FeedChannelCard> createState() => _FeedChannelCardState();
}

class _FeedChannelCardState extends State<FeedChannelCard> {
  // 元数据补齐会创建新的 FeedItem，但不代表换了图片。只有资源/保护
  // 状态切换才增代；A → B → A 也不能接纳第一次 A 的异步回调。
  int _generation = 0;
  late bool _wasBlurred;
  Object _motionTag = Object();
  ImageProvider<Object>? _renderedPreview;
  bool _started = false;
  bool _fullLoaded = false;
  String? _fullUrl;

  bool _current(int generation) => mounted && generation == _generation;

  bool get _blurred =>
      ratingRequiresBlur(widget.item.rating) && !widget.revealed;

  @override
  void initState() {
    super.initState();
    _wasBlurred = _blurred;
  }

  void _recordPreviewFrame(ImageProvider<Object> image, int generation) {
    if (_renderedPreview == image) return;
    _renderedPreview = image;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current(generation) && _renderedPreview == image) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant FeedChannelCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.item;
    final item = widget.item;
    final blurred = _blurred;
    if (_wasBlurred != blurred ||
        old.id != item.id ||
        old.source != item.source ||
        old.kind != item.kind ||
        old.pageUrl != item.pageUrl ||
        old.mediaUrl != item.mediaUrl ||
        old.thumbnailUrl != item.thumbnailUrl ||
        old.rating != item.rating ||
        oldWidget.revealed != widget.revealed) {
      _generation++;
      _motionTag = Object();
      _renderedPreview = null;
      _started = false;
      _fullLoaded = false;
      _fullUrl = null;
    }
    _wasBlurred = blurred;
  }

  bool _stillNeeded(int generation) {
    if (!_current(generation) || _blurred) return false;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return false;
    }
    final ancestor = RenderAbstractViewport.maybeOf(render);
    if (ancestor is! RenderBox) return true;
    final viewport = ancestor as RenderBox;
    if (!viewport.attached || !viewport.hasSize) {
      return true;
    }
    final offset = render.localToGlobal(Offset.zero, ancestor: viewport);
    return (offset & render.size).overlaps(Offset.zero & viewport.size);
  }

  bool _stillNeedsBytes(int generation) {
    if (!_current(generation) || _blurred) return false;
    if (_stillNeeded(generation)) return true;
    if (_fullLoaded && _fullUrl != null) return true;
    // A request can leave the bounded queue after its card has scrolled away.
    // Let the next paint start it again, even if the sliver retained the child.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current(generation) &&
          !_stillNeeded(generation) &&
          !(_fullLoaded && _fullUrl != null)) {
        setState(() {
          _fullUrl = null;
          _started = false;
        });
      }
    });
    return false;
  }

  Future<void> _startOriginal(int generation) async {
    if (_started || !_stillNeeded(generation)) return;
    final item = widget.item;
    final best = bestFeedImageUrl(item);
    if (best == null) return;
    _started = true;
    final resolver = widget.resolveOriginal;
    final isPixiv = item.id.startsWith('pixiv:');
    final needsPixivMetadata =
        isPixiv && !Uri.parse(best).path.startsWith('/img-original/');
    final resolved = resolver != null && needsPixivMetadata
        ? await resolver(item, () => _stillNeeded(generation))
        : null;
    if (!_current(generation)) return;
    if (_stillNeeded(generation)) {
      setState(() => _fullUrl = resolved ?? best);
    } else {
      setState(() => _started = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final template = widget.titleTemplate;
    if (template != null) {
      return _buildCard(context, template);
    }
    return ListenableBuilder(
      listenable: TitleDisplayPreference.shared,
      builder: (context, _) =>
          _buildCard(context, TitleDisplayPreference.shared.template),
    );
  }

  Widget _buildCard(BuildContext context, TitleDisplayTemplate titleTemplate) {
    final generation = _generation;
    final item = widget.item;
    final data = feedMediaCardData(
      item,
      revealed: widget.revealed,
      titleTemplate: titleTemplate,
    );
    final best = bestFeedImageUrl(item);
    final fallbackUrl = item.thumbnailUrl ??
        (data.isVideo &&
                !item.isPluginWork &&
                widget.fallbackToMediaUrl &&
                item.mediaUrl.isNotEmpty
            ? item.mediaUrl
            : null);
    // A provider may use its original as both URLs. In that case it is not
    // a cheap preview and must not load in sliver cacheExtent.
    final lowUrl = !data.isVideo && fallbackUrl == best ? null : fallbackUrl;
    final fullUrl = data.blurred ? null : _fullUrl;
    return LayoutBuilder(
      builder: (context, constraints) {
        final decodeWidth = feedImageDecodeWidth(
          constraints.maxWidth,
          MediaQuery.devicePixelRatioOf(context),
        );
        final primaryUrl = fullUrl ?? lowUrl;
        final primary = primaryUrl == null
            ? null
            : feedGridImage(item, primaryUrl, decodeWidth,
                original: fullUrl != null,
                stillNeeded: () => _stillNeedsBytes(generation));
        final preview = fullUrl != null && lowUrl != null && fullUrl != lowUrl
            ? feedGridImage(item, lowUrl, decodeWidth)
            : null;
        final highFallback =
            fullUrl != null && best != null && best != fullUrl && best != lowUrl
                ? feedGridImage(item, best, decodeWidth,
                    original: true,
                    stillNeeded: () => _stillNeedsBytes(generation))
                : null;

        final platform = Theme.of(context).platform;
        final motionEnabled = !MediaQuery.disableAnimationsOf(context) &&
            platform != TargetPlatform.iOS &&
            platform != TargetPlatform.macOS;
        final motionTag =
            motionEnabled && _renderedPreview != null ? _motionTag : null;
        Widget thumbnail = MediaThumbnail(
          image: primary,
          fallbackImage: highFallback ?? preview,
          loadingImage: preview,
          lastResortImage: highFallback != null ? preview : null,
          useFallbackWhileLoading: preview != null,
          onPreviewFrame: (image) {
            if (!_current(generation)) return;
            _recordPreviewFrame(image, generation);
            if (fullUrl != null && image != preview) {
              _fullLoaded = true;
            }
          },
          isVideo: data.isVideo,
          errorFallback: widget.fallbackToMediaUrl
              ? MediaThumbnailFallback.mediaIcon
              : MediaThumbnailFallback.brokenImage,
        );
        return ChannelMediaCard.fromData(
          data: data,
          revealed: widget.revealed,
          itemIdentity: item.id,
          showVideoPlayBadge: widget.showVideoPlayBadge,
          motionTag: motionTag,
          media: _OnPreviewPaint(
            notify: () => _startOriginal(generation),
            child: thumbnail,
          ),
          onTap: () => widget.onTap(
              _renderedPreview ?? preview ?? primary, fullUrl, null),
          onTapWithBlurredMedia: (blurred) => widget.onTap(
            _renderedPreview ?? preview ?? primary,
            fullUrl,
            !blurred ? motionTag : null,
          ),
        );
      },
    );
  }
}

/// Slivers may build children in cacheExtent, but only a painted thumbnail may
/// start the large image request. No expensive work happens from paint itself.
class _OnPreviewPaint extends SingleChildRenderObjectWidget {
  const _OnPreviewPaint({required this.notify, required super.child});

  final VoidCallback notify;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _NotifyOnPaint(notify);

  @override
  void updateRenderObject(
      BuildContext context, covariant _NotifyOnPaint renderObject) {
    renderObject.notify = notify;
  }
}

class _NotifyOnPaint extends RenderProxyBox {
  _NotifyOnPaint(this.notify);

  VoidCallback notify;
  bool _scheduled = false;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (attached) notify();
    });
  }
}
