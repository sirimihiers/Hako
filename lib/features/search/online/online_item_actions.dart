import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/image_viewer_page.dart';
import '../../../shared/media/channel_detail_sheet.dart';
import '../../../shared/media/channel_media_detail.dart';
import '../../../shared/title_display_preference.dart';
import '../../../shared/channel_style.dart'
    show ratingBadgeLabel, ratingRequiresBlur;
import '../../discover/actions/online_media_actions.dart'
    show withFormattedDetailMetadata;
import '../../discover/data/content_rules.dart'
    show
        ContentRules,
        CustomBlockedTagsStore,
        NsfwFilter,
        contentBlockPreferences;
import '../../discover/data/hanime_parser.dart';
import '../../discover/data/hanime_source.dart';
import '../../discover/feed_channel_card.dart' show FeedAttribution;
import '../../discover/feed_controller.dart';
import '../../discover/feed_image_preview.dart';
import '../../discover/feed_item_access_guard.dart';
import '../../discover/hanime_verification_page.dart';
import '../../discover/image_saver.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/model/source_capabilities.dart';
import '../../discover/original_request_queue.dart';
import '../../discover/save_image_action.dart';
import '../../discover/sources_store.dart';
import '../../author/author_page.dart';
import '../../author/author_source.dart';
import '../../saved/data/browse_history_store.dart';
import '../../saved/data/saved_repository.dart';
import '../../video/inline_video_preview.dart';
import '../../video/online_video.dart';
import '../../video/playback_diagnostics.dart';
import '../../video/video_progress_store.dart';
import 'online_search_session.dart';

/// 在线条目的保存、导出、播放、全屏与详情动作。
class OnlineItemActions {
  OnlineItemActions({
    required this.session,
    required this.repository,
    required this.sourcesStore,
    required this.customBlockedTagsStore,
    required this.nsfwFilter,
    required this.onSaveImage,
    required this.onTagSelected,
    required this.onReveal,
    this.videoProgressStore,
    this.onVerify,
    this.onVerifyHanime,
    this.browseHistoryStore,
  });

  final OnlineSearchSession session;
  final Future<SavedRepository> repository;
  final SourcesStore? sourcesStore;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final NsfwFilter Function() nsfwFilter;
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;
  final ValueChanged<String> onTagSelected;
  final ValueChanged<String> onReveal;
  final VideoProgressStore? videoProgressStore;
  final Future<bool> Function()? onVerify;
  final HanimeVerificationRunner? onVerifyHanime;

  /// 测试可注入独立历史；不传则写入全局共享实例。
  final BrowseHistoryStore? browseHistoryStore;

  BrowseHistoryStore get _history =>
      browseHistoryStore ?? BrowseHistoryStore.shared;

  void _recordHistory(FeedItem item) {
    unawaited(_history.record(
      item,
      rules: customBlockedTagsStore?.toRules() ?? const ContentRules(),
    ));
  }

  Future<String?> exportImage(
    FeedItem item,
    bool Function() canAccess, {
    String? knownOriginalUrl,
    bool Function()? canSave,
  }) async {
    bool canExportSave() {
      if (canSave != null && !canSave()) return false;
      final latest = session.controller.itemWithCurrentAccess(item);
      return latest.hasVerifiedOriginal &&
          (!latest.isPluginWork || latest.pluginAccess?.canSaveLocally == true);
    }

    bool canExportAccess() => canAccess() && canExportSave();

    final current = session.controller.itemWithCurrentAccess(item);
    checkFeedImageAccess(
      current,
      customBlockedTagsStore: customBlockedTagsStore,
      canAccess: canAccess,
    );
    if (!canExportSave()) {
      return unverifiedOriginalImageMessage;
    }
    return exportFeedImage(
      current,
      canAccess: canExportAccess,
      customBlockedTagsStore: customBlockedTagsStore,
      knownOriginalUrl: knownOriginalUrl,
      resolvePixiv: () async => sourcesStore?.resolvePixivOriginal(
        current,
        canExportAccess,
        foreground: true,
      ),
    );
  }

  void play(
    BuildContext context,
    FeedItem item,
    bool Function() canAccess, {
    bool Function()? canDownload,
    HanimeDetailWithQualities? initialDetail,
  }) {
    openOnlineVideo(
      context,
      item,
      nsfwFilter: nsfwFilter(),
      customBlockedTagsStore: customBlockedTagsStore,
      canAccess: canAccess,
      canDownload: canDownload,
      accessChanges: session.reference,
      progressStore: videoProgressStore,
      initialDetail: initialDetail,
      resumeWithoutPrompt: initialDetail != null,
      onPlaybackStarted: () => _recordHistory(item),
      verifyHanime: onVerifyHanime ?? openHanimeVerification,
    );
  }

  Future<void> openFullImage(
    BuildContext context,
    FeedItem item,
    String? originalUrl,
    ImageProvider<Object>? gridImage,
    bool Function() canAccess,
    ImageBookmark bookmark, {
    int initialIndex = 0,
    List<String?>? resolvedPageUrls,
    List<ImageProvider<Object>?>? resolvedGalleryPages,
  }) async {
    final focus = OriginalImageFocus();
    bool active() => focus.isOpen && canAccess();
    List<String?>? galleryUrls = resolvedPageUrls;
    var viewerPageIndex = initialIndex;
    void syncViewerTarget() {
      if (!item.isPluginWork) return;
      final pages = galleryUrls;
      if (pages == null || pages.isEmpty) {
        bookmark.clearViewerTarget();
        return;
      }
      final safeIndex = viewerPageIndex.clamp(0, pages.length - 1);
      bookmark.setViewerTarget(pages[safeIndex]);
    }

    syncViewerTarget();
    final page0Url = galleryUrls?.firstOrNull ?? originalUrl;
    final plan = feedFullscreenImagePlan(
      item,
      visibleOriginalUrl: page0Url,
      visiblePreview: gridImage,
      canAccess: active,
      resolveOriginal: (item, stillNeeded, {refresh = false}) async {
        bool allowed() => stillNeeded() && active();
        if (!allowed()) return null;
        final url = await sourcesStore?.resolvePixivOriginal(
          item,
          allowed,
          refresh: refresh,
          foreground: true,
        );
        return allowed() ? url : null;
      },
    );
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => OriginalImageFocusOwner(
            focus: focus,
            child: FeedItemAccessGuard(
              controller: session.reference,
              canAccess: canAccess,
              child: ChannelImageViewerPage(
                imageProvider: plan.initial,
                previewImageProvider: plan.preview,
                resolveOriginalOnOpen: plan.resolveOnOpen,
                resolveOriginal: plan.resolve,
                initialIndex: initialIndex,
                initialGalleryPages: resolvedGalleryPages,
                loadGallery: feedFullscreenGallery(
                  item,
                  canAccess: active,
                  resolvePages: (item, needed, {refresh = false}) async {
                    final pages = item.isPluginWork
                        ? await item.pluginAccess?.gallery(needed)
                        : await sourcesStore?.resolvePixivArtworkPages(
                            item,
                            needed,
                            refresh: refresh,
                            foreground: true,
                          );
                    if (pages != null) {
                      galleryUrls = pages;
                      if (focus.isOpen) syncViewerTarget();
                    }
                    return pages;
                  },
                ),
                galleryCountHint: item.pixivPageCount,
                title: item.title,
                authorName: item.authorCaption,
                authorAvatarUrl: item.displayAvatar,
                sourceLabel: item.sourceCaption,
                onPageChanged: item.isPluginWork
                    ? (index) {
                        viewerPageIndex = index;
                        syncViewerTarget();
                      }
                    : null,
                onSavePageToGallery: (pageIndex) {
                  final pageUrl = galleryUrls != null &&
                          pageIndex >= 0 &&
                          pageIndex < galleryUrls!.length
                      ? galleryUrls![pageIndex]
                      : null;
                  if (pageIndex > 0 && pageUrl == null) {
                    return Future.value('这张原图暂不可用，请先重试。');
                  }
                  return exportImage(
                    item,
                    canAccess,
                    knownOriginalUrl:
                        pageUrl ?? galleryUrls?.firstOrNull ?? originalUrl,
                  );
                },
                archive: bookmark,
              ),
            ),
          ),
        ),
      );
    } finally {
      bookmark.clearViewerTarget();
      focus.close();
    }
  }

  Future<void> showDetail(
    BuildContext context,
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) async {
    final sourceController = session.controller;
    final knownTags = sourceController.tagsFor(item);
    bool allows(FeedController controller) {
      final rated = controller.itemWithCurrentRating(item);
      if (rated.pixivXRestrict == 2 && item.pixivXRestrict != 2) return false;
      return !(rated.rating.index > item.rating.index &&
              ratingRequiresBlur(rated.rating)) &&
          controller.canDisplayItem(
            item,
            nsfwFilter(),
            additionalTags: knownTags,
          );
    }

    bool canAccess() =>
        context.mounted &&
        session.controller.sourceKeysForItem(item.id).isNotEmpty &&
        allows(sourceController) &&
        (identical(session.controller, sourceController) ||
            allows(session.controller));
    if (!canAccess()) return;

    FeedItem currentItem() {
      var current = sourceController.itemWithCurrentAccess(item);
      if (!identical(session.controller, sourceController)) {
        current = session.controller.itemWithCurrentAccess(current);
      }
      return current;
    }

    bool canSaveCurrent() {
      final current = currentItem();
      if (!current.hasVerifiedOriginal) return false;
      if (current.isPluginWork &&
          current.pluginAccess?.canSaveLocally != true) {
        return false;
      }
      return true;
    }

    bool canBookmarkCurrent() {
      final current = currentItem();
      if (item.hasVerifiedOriginal && !current.hasVerifiedOriginal) {
        return false;
      }
      if (current.isPluginWork) {
        if (item.pluginAccess?.canSaveLocally == true &&
            current.pluginAccess?.canSaveLocally != true) {
          return false;
        }
        if (item.pluginAccess?.canBookmark == true &&
            current.pluginAccess?.canBookmark != true) {
          return false;
        }
      }
      return true;
    }
    if (item.kind == MediaKind.image) _recordHistory(item);
    var released = false;
    late final ValueNotifier<ChannelMediaDetail> detailNotifier;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final isVideo = item.kind == MediaKind.video;
    final focus = isVideo ? null : OriginalImageFocus();
    bool active() => (focus?.isOpen ?? false) && canAccess();
    ImageProvider<Object>? drawnDetail;
    ImageProvider<Object>? drawnMotionFrame;
    var videoPlaybackStarted = false;
    String? drawnDetailUrl;
    HanimeDetailWithQualities? resolvedHanimeDetail;
    var playbackAttempt = 0;
    final imageMotionTag = motionTag;
    var currentPageIndex = 0;
    List<String?>? resolvedPageUrls;
    List<ImageProvider<Object>?>? resolvedPageProviders;
    ImageBookmark? bookmark;

    String? page0Url() =>
        resolvedPageUrls?.firstOrNull ?? drawnDetailUrl ?? originalUrl;

    String? activePageUrl() {
      final urls = resolvedPageUrls;
      if (urls != null &&
          currentPageIndex >= 0 &&
          currentPageIndex < urls.length) {
        final current = urls[currentPageIndex];
        if (current != null) return current;
      }
      return currentPageIndex == 0 ? page0Url() : null;
    }

    final isGallery = !isVideo &&
        supportsFeedGallery(item) &&
        (item.isPluginWork || sourcesStore != null);
    final Widget? poster = isGallery
        ? FeedDetailGalleryPreview(
            item: item,
            gridImage: gridImage,
            originalUrl: originalUrl,
            stillNeeded: active,
            deferOriginalUntilMotionEnds: imageMotionTag != null,
            onFullFrame: (image) {
              drawnDetail = image;
              drawnDetailUrl = image.url;
            },
            onRenderedFrame: (frame) => drawnMotionFrame = frame,
            resolveOriginal: (item, needed, {refresh = false}) async =>
                sourcesStore?.resolvePixivOriginal(item, needed,
                    refresh: refresh, foreground: true),
            resolvePages: (item, needed, {refresh = false}) async =>
                item.isPluginWork
                    ? item.pluginAccess?.gallery(needed)
                    : sourcesStore?.resolvePixivArtworkPages(item, needed,
                        refresh: refresh, foreground: true),
            onPagesResolved: (urls, providers) {
              resolvedPageUrls = urls;
              resolvedPageProviders = providers;
              bookmark?.syncTarget();
            },
            onPageChanged: (index, _, provider) {
              currentPageIndex = index;
              if (provider != null) drawnMotionFrame = provider;
              bookmark?.syncTarget();
            },
          )
        : feedDetailPreview(
            item,
            gridImage,
            originalUrl,
            stillNeeded: active,
            deferOriginalUntilMotionEnds: imageMotionTag != null,
            onFullFrame: (image) {
              drawnDetail = image;
              drawnDetailUrl = image.url;
            },
            onRenderedFrame: (frame) => drawnMotionFrame = frame,
            resolveOriginal: sourcesStore == null
                ? null
                : (item, needed, {refresh = false}) async =>
                    sourcesStore?.resolvePixivOriginal(item, needed,
                        refresh: refresh, foreground: true),
          );
    Widget? preview = poster;
    var previewIsPlayer = false;
    if (isVideo) {
      final progressKey = VideoProgressKey.forWork(item);
      final previewAccessChanges = Listenable.merge(
        [session.reference, customBlockedTagsStore, contentBlockPreferences],
      );
      final verifyInline = onVerify ??
          (onVerifyHanime == null
              ? null
              : () => context.mounted
                  ? onVerifyHanime!(context)
                  : Future.value(false));
      if (item.source.usesHanimePlayer) {
        preview = InlineVideoPreview(
          source: item.source,
          pageUrl: item.pageUrl,
          poster: poster,
          canAccess: canAccess,
          accessChanges: previewAccessChanges,
          onVerify: verifyInline,
          progressKey: progressKey,
          progressStore: videoProgressStore,
          onPlaybackStarted: () {
            videoPlaybackStarted = true;
            _recordHistory(item);
          },
          resolveStreams: () async {
            final attempt = ++playbackAttempt;
            resolvedHanimeDetail = null;
            final detail = await resolveHanimeVideoWithQualities(item);
            if (attempt != playbackAttempt) return const [];
            if (!context.mounted || detail == null) return const [];
            if (!canAccess() ||
                !session.controller.canDisplayItem(
                  detail.item,
                  nsfwFilter(),
                  additionalTags: detail.item.tags,
                )) {
              throw const PlaybackAccessRevokedException();
            }
            resolvedHanimeDetail = detail;
            if (!released) {
              final enriched = detail.item.fillMissingMetadata(item);
              final next =
                  withFormattedDetailMetadata(detailNotifier.value, enriched);
              if (!identical(next, detailNotifier.value)) {
                detailNotifier.value = next;
              }
            }
            return detail.streams;
          },
        );
        previewIsPlayer = true;
      } else if (item.mediaUrl.isNotEmpty && !item.isPluginWork) {
        preview = InlineVideoPreview(
          source: item.source,
          pageUrl: item.pageUrl,
          url: item.mediaUrl,
          poster: poster,
          canAccess: canAccess,
          accessChanges: previewAccessChanges,
          onVerify: verifyInline,
          progressKey: progressKey,
          progressStore: videoProgressStore,
          onPlaybackStarted: () {
            videoPlaybackStarted = true;
            _recordHistory(item);
          },
        );
        previewIsPlayer = true;
      }
    }
    final isPixivWork = RegExp(r'^pixiv:[0-9]+$').hasMatch(item.id);
    bookmark = isVideo
        ? null
        : ImageBookmark(
            item: item,
            repository: () => repository,
            canAccess: () =>
                active() &&
                canBookmarkCurrent() &&
                sourceController.itemWithCurrentRating(item).rating.index <=
                    item.rating.index &&
                session.controller.itemWithCurrentRating(item).rating.index <=
                    item.rating.index,
            knownOriginalUrl: isPixivWork ? page0Url : activePageUrl,
            isTargetMissing: item.isPluginWork
                ? () {
                    final urls = resolvedPageUrls;
                    return urls != null &&
                        currentPageIndex >= 0 &&
                        currentPageIndex < urls.length &&
                        urls[currentPageIndex] == null;
                  }
                : null,
            currentTags: () => {
              ...knownTags,
              ...sourceController.tagsFor(item),
              ...session.controller.tagsFor(item),
            },
            blockedTagsStore: customBlockedTagsStore,
            onSaveImage: onSaveImage,
          );
    final focusOwner = focus;
    Widget wrapContent(Widget content) {
      final guarded = FeedItemAccessGuard(
        controller: session.reference,
        canAccess: canAccess,
        child: content,
      );
      return focusOwner == null
          ? guarded
          : OriginalImageFocusOwner(focus: focusOwner, child: guarded);
    }

    final author = authorIdentityFor(item);
    final access = author == null
        ? null
        : AuthorAccess(
            author,
            sourcesStore,
            session.reference,
            () => !released && canAccess(),
          );
    detailNotifier = ValueNotifier(
      ChannelMediaDetail(
        authorKey: author?.key,
        authorStatus: access?.status,
        onOpenAuthor: access == null
            ? null
            : () => access.open(
                  context,
                  filter: nsfwFilter(),
                  blockedTags: customBlockedTagsStore,
                  repository: () => repository,
                  progress: videoProgressStore,
                  history: browseHistoryStore,
                ),
        description: item.description,
        rawTitle: item.rawTitle,
        isVideo: isVideo,
        authorName: author?.name ?? item.displayAuthorName,
        isCircle: item.authorRole == FeedAuthorRole.circle,
        originSourceUrl: item.displayOrigin,
        authorAvatarUrl: item.displayAvatar,
        sourceLabel: item.sourceCaption,
        pageUrl: item.displayPage,
        title: formatFeedItemTitle(
          item,
          template: TitleDisplayPreference.shared.template,
        ),
        publishedAtText: formatVerifiedPublishedDate(item),
        tags: item.tags,
        sensitive: ratingRequiresBlur(item.rating),
        ratingBadge: item.rating == ContentRating.adult
            ? ratingBadgeLabel(item.rating)
            : null,
        preview: preview,
        previewIsPlayer: previewIsPlayer,
        useMotionSheet: true,
        motion: gridImage == null
            ? null
            : ChannelDetailMotionConfig(
                tag: imageMotionTag,
                frame: gridImage,
                resolvePopFrame: () => drawnMotionFrame,
                allowPopFlight: () =>
                    !videoPlaybackStarted && currentPageIndex == 0,
                wrapFrame: (child) => FeedItemAccessGuard(
                  controller: session.reference,
                  canAccess: canAccess,
                  showBlockedMessage: false,
                  child: child,
                ),
              ),
        footerHint: isVideo ? videoHint(item) : null,
        onOpenFullImage: isVideo
            ? null
            : () {
                if (canAccess()) {
                  openFullImage(
                    context,
                    item,
                    page0Url(),
                    drawnDetail ?? gridImage,
                    canAccess,
                    bookmark!,
                    initialIndex: currentPageIndex,
                    resolvedPageUrls: resolvedPageUrls,
                    resolvedGalleryPages: resolvedPageProviders,
                  );
                }
              },
        onPlayVideo: isVideo && !item.isPluginWork
            ? () {
                if (canAccess()) {
                  videoPlaybackStarted = true;
                  play(
                    context,
                    item,
                    canAccess,
                    canDownload: canSaveCurrent,
                    initialDetail: resolvedHanimeDetail,
                  );
                }
              }
            : null,
        onTapTag: onTagSelected,
        customActionsWidget: isVideo
            ? onlineVideoAction(
                item,
                sourcesStore,
                customBlockedTagsStore: customBlockedTagsStore,
                canAccess: () => canAccess() && canSaveCurrent(),
              )
            : SaveImageAction(
                bookmark: bookmark!,
                onExportToLocal: () {
                  final url = activePageUrl();
                  if (currentPageIndex > 0 && url == null) {
                    return Future.value('这张原图暂不可用，请先重试。');
                  }
                  return exportImage(
                    currentItem(),
                    canAccess,
                    canSave: canSaveCurrent,
                    knownOriginalUrl: url,
                  );
                },
                onMessage: (text) {
                  messenger
                    ?..hideCurrentSnackBar()
                    ..showSnackBar(SnackBar(content: Text(text)));
                },
              ),
        wrapContent: wrapContent,
      ),
    );
    try {
      await showChannelMediaDetail(
        context,
        detailNotifier.value,
        detailListenable: detailNotifier,
      );
    } finally {
      released = true;
      detailNotifier.dispose();
      bookmark?.dispose();
      focus?.close();
    }
  }

  /// 卡片点击：先揭开敏感模糊，已揭开或全年龄时打开详情。
  void onTapItem(
    BuildContext context,
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) {
    if (!session.controller.canDisplayItem(item, nsfwFilter())) return;
    final rated = session.controller.itemWithCurrentRating(item);
    final blurred =
        ratingRequiresBlur(rated.rating) && !session.isRevealed(item.id);
    if (blurred) {
      onReveal(item.id);
    } else {
      showDetail(context, rated, gridImage, originalUrl, motionTag);
    }
  }
}
