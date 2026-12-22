import 'package:material_ui/material_ui.dart';

import '../../discover/actions/online_media_actions.dart';
import '../../discover/data/content_rules.dart'
    show CustomBlockedTagsStore, NsfwFilter;
import '../../discover/data/hanime_parser.dart';
import '../../discover/hanime_verification_page.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/save_image_action.dart' show ImageBookmark;
import '../../discover/sources_store.dart';
import '../../saved/data/browse_history_store.dart';
import '../../saved/data/saved_repository.dart';
import '../../video/video_progress_store.dart';
import 'online_search_session.dart';

/// 在线条目的保存、导出、播放、全屏与详情动作。
///
/// 内部统一委托给 [OnlineMediaActions]，保证搜索页与发现页共用同一套
/// 权限复核、动态下载撤权与安全拦截逻辑。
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
  }) : _delegate = OnlineMediaActions(
          controllerRef: session.reference,
          nsfwFilter: nsfwFilter,
          sourcesStore: sourcesStore,
          customBlockedTagsStore: customBlockedTagsStore,
          videoProgressStore: videoProgressStore,
          onVerify: onVerify,
          onVerifyHanime: onVerifyHanime,
          onSaveImage: onSaveImage,
          onTapTag: onTagSelected,
          onReveal: onReveal,
          browseHistoryStore: browseHistoryStore,
          repository: () => repository,
        );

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

  final OnlineMediaActions _delegate;

  Future<String?> exportImage(
    FeedItem item,
    bool Function() canAccess, {
    String? knownOriginalUrl,
    bool Function()? canSave,
  }) =>
      _delegate.exportToLocal(
        item,
        canAccess,
        knownOriginalUrl: knownOriginalUrl,
        canSave: canSave,
      );

  void play(
    BuildContext context,
    FeedItem item,
    bool Function() canAccess, {
    bool Function()? canDownload,
    HanimeDetailWithQualities? initialDetail,
  }) =>
      _delegate.playVideo(
        context,
        item,
        canAccess,
        canDownload: canDownload,
        initialDetail: initialDetail,
      );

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
  }) =>
      _delegate.openFullImage(
        context,
        item,
        originalUrl,
        gridImage,
        canAccess,
        bookmark,
        initialIndex: initialIndex,
        resolvedPageUrls: resolvedPageUrls,
        resolvedGalleryPages: resolvedGalleryPages,
      );

  Future<void> showDetail(
    BuildContext context,
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) =>
      _delegate.showDetail(
        context,
        item,
        gridImage: gridImage,
        originalUrl: originalUrl,
        motionTag: motionTag,
      );

  /// 卡片点击：先揭开敏感模糊，已揭开或全年龄时打开详情。
  void onTapItem(
    BuildContext context,
    FeedItem item,
    ImageProvider<Object>? gridImage,
    String? originalUrl,
    Object? motionTag,
  ) =>
      _delegate.onTapItem(
        context,
        item,
        gridImage,
        originalUrl,
        motionTag,
        isRevealed: session.isRevealed,
      );
}
