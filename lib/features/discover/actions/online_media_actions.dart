import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart'
    show ratingBadgeLabel, ratingRequiresBlur;
import '../../../shared/image_viewer_page.dart';
import '../../../shared/local_media_exporter.dart';
import '../../../shared/media/channel_detail_sheet.dart';
import '../../../shared/media/channel_media_detail.dart';
import '../../../shared/title_display_preference.dart';
import '../../author/author_page.dart';
import '../../author/author_source.dart';
import '../../saved/data/browse_history_store.dart';
import '../../saved/data/saved_repository.dart';
import '../../video/inline_video_preview.dart';
import '../../video/online_video.dart';
import '../../video/playback_diagnostics.dart';
import '../../video/video_progress_store.dart';
import '../data/content_rules.dart';
import '../data/hanime_parser.dart';
import '../data/hanime_source.dart';
import '../feed_channel_card.dart' show FeedAttribution;
import '../feed_controller.dart';
import '../feed_image_preview.dart';
import '../feed_item_access_guard.dart';
import '../hanime_verification_page.dart';
import '../image_saver.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import '../original_request_queue.dart';
import '../save_image_action.dart';
import '../sources_store.dart';

/// 一次在线详情会话：统一详情模型，以及弹窗关闭后必须释放的原图焦点。
class OnlineMediaDetail {
  const OnlineMediaDetail({
    required this.detail,
    this.detailListenable,
    this.focus,
    this.bookmark,
    VoidCallback? onRelease,
  }) : _onRelease = onRelease;

  final ImageBookmark? bookmark;

  final ChannelMediaDetail detail;

  /// 详情页打开后由延迟解析更新的详情通知器；静态详情时为 `null`。
  final ValueListenable<ChannelMediaDetail>? detailListenable;

  /// 图片详情期间占用的原图请求焦点；视频详情为 `null`。
  final OriginalImageFocus? focus;

  final VoidCallback? _onRelease;

  /// 释放详情期间占用的原图焦点；可重复调用。
  void release() {
    bookmark?.dispose();
    focus?.close();
    _onRelease?.call();
  }
}

/// 用最新 [item] 元数据刷新已有 [ChannelMediaDetail] 的标题与核验发布日期。
ChannelMediaDetail withFormattedDetailMetadata(
  ChannelMediaDetail current,
  FeedItem item,
) {
  final nextTitle = formatFeedItemTitle(
    item,
    template: TitleDisplayPreference.shared.template,
  );
  final nextPublishedAt = formatVerifiedPublishedDate(item);
  if (nextTitle == current.title &&
      nextPublishedAt == current.publishedAtText &&
      item.rawTitle == current.rawTitle &&
      item.description == current.description) {
    return current;
  }
  return ChannelMediaDetail(
    isVideo: current.isVideo,
    authorName: current.authorName,
    isCircle: current.isCircle,
    authorAvatarUrl: current.authorAvatarUrl,
    sourceLabel: current.sourceLabel,
    pageUrl: current.pageUrl,
    originSourceUrl: current.originSourceUrl,
    title: nextTitle,
    rawTitle: item.rawTitle,
    description: item.description,
    authorKey: current.authorKey,
    onOpenAuthor: current.onOpenAuthor,
    authorStatus: current.authorStatus,
    publishedAtText: nextPublishedAt,
    savedAtText: current.savedAtText,
    tags: current.tags,
    sensitive: current.sensitive,
    ratingBadge: current.ratingBadge,
    preview: current.preview,
    previewIsPlayer: current.previewIsPlayer,
    motion: current.motion,
    useMotionSheet: current.useMotionSheet,
    footerHint: current.footerHint,
    onOpenFullImage: current.onOpenFullImage,
    onPlayVideo: current.onPlayVideo,
    onTapTag: current.onTapTag,
    actions: current.actions,
    customActionsWidget: current.customActionsWidget,
    wrapContent: current.wrapContent,
    localFollows: current.localFollows,
  );
}

/// 在线 `FeedItem` 的详情、大图、播放、收藏与导出动作。
///
/// 发现页与后续的筛选页共用这一份实现：调用方只需提供控制器引用、当前
/// 分级筛选与可选的外部回调，其余能力判断全部按 [SourceCapabilities] 决定。
class OnlineMediaActions {
  OnlineMediaActions({
    required this.controllerRef,
    required this.nsfwFilter,
    this.sourcesStore,
    this.customBlockedTagsStore,
    this.videoProgressStore,
    this.onVerify,
    this.onVerifyHanime,
    this.onPlayVideo,
    this.onSaveImage,
    this.onExportToLocal,
    this.onTapTag,
    this.onReveal,
    this.browseHistoryStore,
    this.repository = defaultSavedRepository,
  });

  final FeedControllerReference controllerRef;
  final NsfwFilter Function() nsfwFilter;
  final SourcesStore? sourcesStore;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final VideoProgressStore? videoProgressStore;
  final Future<bool> Function()? onVerify;
  final HanimeVerificationRunner? onVerifyHanime;

  /// 测试可注入独立历史；不传则写入全局共享实例。
  final BrowseHistoryStore? browseHistoryStore;

  /// 不传则打开内置播放页；测试里传入它就不会启动原生播放器。
  final void Function(FeedItem item)? onPlayVideo;

  /// 不传则只将在线引用写入收藏库。
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;

  /// 不传则通过 [LocalMediaExporter] 写入系统相册。
  final Future<String?> Function(FeedItem item)? onExportToLocal;

  final ValueChanged<String>? onTapTag;
  final ValueChanged<String>? onReveal;
  final Future<SavedRepository> Function() repository;

  FeedController get controller => controllerRef.value;

  BrowseHistoryStore get _history =>
      browseHistoryStore ?? BrowseHistoryStore.shared;

  ContentRules get _historyRules =>
      customBlockedTagsStore?.toRules() ?? const ContentRules();

  void _recordHistory(FeedItem item) {
    unawaited(_history.record(item, rules: _historyRules));
  }

  /// 播放在线视频：优先交给外部回调，否则按来源能力走 Hanime 或原生播放页。
  void playVideo(
    BuildContext context,
    FeedItem item,
    bool Function() canAccess, {
    bool Function()? canDownload,
    bool fromHistory = false,
    HanimeDetailWithQualities? initialDetail,
  }) {
    if (!canAccess()) return;
    final callback = onPlayVideo;
    if (callback != null) {
      callback(item);
      return;
    }
    openOnlineVideo(
      context,
      item,
      nsfwFilter: nsfwFilter(),
      customBlockedTagsStore: customBlockedTagsStore,
      canAccess: canAccess,
      canDownload: canDownload,
      accessChanges: fromHistory
          ? Listenable.merge([controllerRef, sourcesStore])
          : controllerRef,
      progressStore: videoProgressStore,
      resumeWithoutPrompt: fromHistory || initialDetail != null,
      initialDetail: initialDetail,
      onPlaybackStarted: () => _recordHistory(item),
      verifyHanime: onVerifyHanime ?? openHanimeVerification,
    );
  }

  /// 从「继续观看」恢复：没有进度记录时不动作。
  void continueWatching(
    BuildContext context,
    FeedItem item, {
    required bool Function() canResume,
  }) {
    final store = videoProgressStore ?? VideoProgressStore.instance;
    if (store.positionFor(VideoProgressKey.forWork(item)) == null) return;
    final knownTags = controller.tagsFor(item);
    playVideo(
      context,
      item,
      () =>
          context.mounted &&
          canResume() &&
          controller.canDisplayItem(
            item,
            nsfwFilter(),
            additionalTags: knownTags,
          ),
      canDownload: () {
        final current = controller.itemWithCurrentAccess(item);
        return current.hasVerifiedOriginal &&
            (!current.isPluginWork ||
                current.pluginAccess?.canSaveLocally == true);
      },
      fromHistory: true,
    );
  }

  /// 导出到本地相册；解析与落盘前后各校验一次内容规则。
  Future<String?> exportToLocal(
    FeedItem item,
    bool Function() canAccess, {
    String? knownOriginalUrl,
    bool Function()? canSave,
  }) async {
    bool canExportSave() {
      if (canSave != null && !canSave()) return false;
      final latest = controller.itemWithCurrentAccess(item);
      return latest.hasVerifiedOriginal &&
          (!latest.isPluginWork || latest.pluginAccess?.canSaveLocally == true);
    }

    bool canExportAccess() => canAccess() && canExportSave();

    final current = controller.itemWithCurrentAccess(item);
    checkFeedImageAccess(
      current,
      customBlockedTagsStore: customBlockedTagsStore,
      canAccess: canAccess,
    );
    if (!canExportSave()) {
      return unverifiedOriginalImageMessage;
    }
    final callback = onExportToLocal;
    if (callback != null) {
      final exportItem =
          knownOriginalUrl != null && knownOriginalUrl != current.mediaUrl
              ? current.copyWithMediaUrl(knownOriginalUrl)
              : current;
      return callback(exportItem);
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

  /// 打开全屏看图：管理原图焦点、Pixiv 多图画廊与详情已解码帧的零等待带入。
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
              controller: controllerRef,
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
                  return exportToLocal(
                    item,
                    canAccess,
                    knownOriginalUrl: pageUrl ?? originalUrl,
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

  /// 构造统一详情模型；不可访问时返回 `null` 且不占用原图焦点。
  ///
  /// 单独暴露是为了让测试直接断言能力分流，而不必真的弹出底部面板。
  OnlineMediaDetail? buildDetail(
    BuildContext context,
    FeedItem item, {
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  }) {
    final sourceController = controller;
    final knownTags = sourceController.tagsFor(item);
    bool allows(FeedController target) {
      final rated = target.itemWithCurrentRating(item);
      if (rated.pixivXRestrict == 2 && item.pixivXRestrict != 2) return false;
      return !(rated.rating.index > item.rating.index &&
              ratingRequiresBlur(rated.rating)) &&
          target.canDisplayItem(
            item,
            nsfwFilter(),
            additionalTags: knownTags,
          );
    }

    bool canAccess() =>
        context.mounted &&
        controller.sourceKeysForItem(item.id).isNotEmpty &&
        allows(sourceController) &&
        (identical(controller, sourceController) || allows(controller));
    if (!canAccess()) return null;

    FeedItem currentItem() {
      var current = sourceController.itemWithCurrentAccess(item);
      if (!identical(controller, sourceController)) {
        current = controller.itemWithCurrentAccess(current);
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

    var released = false;
    late final ValueNotifier<ChannelMediaDetail> detailNotifier;
    final isVideo = item.kind == MediaKind.video;
    final messenger = ScaffoldMessenger.maybeOf(context);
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
        [controllerRef, customBlockedTagsStore, contentBlockPreferences],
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
                !controller.canDisplayItem(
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
            repository: repository,
            canAccess: () =>
                active() &&
                canBookmarkCurrent() &&
                sourceController.itemWithCurrentRating(item).rating.index <=
                    item.rating.index &&
                controller.itemWithCurrentRating(item).rating.index <=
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
              ...controller.tagsFor(item),
            },
            blockedTagsStore: customBlockedTagsStore,
            onSaveImage: onSaveImage,
          );
    final focusOwner = focus;
    final author = authorIdentityFor(item);
    final access = author == null
        ? null
        : AuthorAccess(
            author,
            sourcesStore,
            controllerRef,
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
                  repository: repository,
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
                  controller: controllerRef,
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
                  playVideo(
                    context,
                    item,
                    canAccess,
                    canDownload: canSaveCurrent,
                    initialDetail: resolvedHanimeDetail,
                  );
                }
              }
            : null,
        onTapTag: onTapTag,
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
                  return exportToLocal(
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
        wrapContent: (content) {
          final guarded = FeedItemAccessGuard(
            controller: controllerRef,
            canAccess: canAccess,
            child: content,
          );
          return focusOwner == null
              ? guarded
              : OriginalImageFocusOwner(focus: focusOwner, child: guarded);
        },
      ),
    );
    return OnlineMediaDetail(
      bookmark: bookmark,
      detail: detailNotifier.value,
      detailListenable: detailNotifier,
      focus: focus,
      onRelease: () {
        if (released) return;
        released = true;
        detailNotifier.dispose();
      },
    );
  }

  /// 弹出在线详情；弹窗关闭后释放原图焦点。
  Future<void> showDetail(
    BuildContext context,
    FeedItem item, {
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  }) async {
    final session = buildDetail(
      context,
      item,
      gridImage: gridImage,
      originalUrl: originalUrl,
      motionTag: motionTag,
    );
    if (session == null) return;
    if (item.kind == MediaKind.image) _recordHistory(item);
    try {
      await showChannelMediaDetail(
        context,
        session.detail,
        detailListenable: session.detailListenable,
      );
    } finally {
      session.release();
    }
  }

  /// 卡片点击：先揭开敏感模糊，已揭开或全年龄时打开详情。
  void onTapItem(
    BuildContext context,
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag, {
    bool Function(String itemId)? isRevealed,
  }) {
    if (!controller.canDisplayItem(item, nsfwFilter())) return;
    final rated = controller.itemWithCurrentRating(item);
    final revealed = isRevealed?.call(item.id) ?? true;
    final blurred = ratingRequiresBlur(rated.rating) && !revealed;
    if (blurred) {
      onReveal?.call(item.id);
    } else {
      unawaited(
        showDetail(
          context,
          rated,
          gridImage: gridImage,
          originalUrl: originalUrl,
          motionTag: motionTag,
        ),
      );
    }
  }
}
