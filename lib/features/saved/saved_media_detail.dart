import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/image_viewer_page.dart';
import '../../shared/local_media_exporter.dart';
import '../../shared/media/channel_media_detail.dart';
import '../../shared/media/media_action_copy.dart';
import '../../shared/media_headers.dart';
import '../browser/browser_page.dart';
import '../discover/data/content_rules.dart';
import '../discover/feed_image_preview.dart';
import '../discover/image_saver.dart';
import '../discover/saved_source_names.dart';
import '../discover/sources_store.dart';
import '../discover/model/feed_item.dart';
import '../video/video_player_page.dart';
import '../video/video_progress_store.dart';
import 'collections_page.dart';
import 'data/browse_history_store.dart';
import 'data/saved_database.dart';
import 'data/saved_rating_filter.dart';
import 'data/saved_repository.dart';
import 'data/saved_source_label.dart';

/// 把一条收藏记录组装成统一详情模型。
///
/// 保留离线文件/在线引用的差异、回收站撤销、加入收藏夹、下载原图、
/// 打开原站以及个人屏蔽标签守卫；被屏蔽时返回 `null`。
ChannelMediaDetail? buildSavedMediaDetail(
  BuildContext context, {
  required SavedRepository repository,
  required SavedItem item,
  void Function(SavedItem item, String path)? onPlayVideo,
  Future<String?> Function(SavedItem item, String path)? onExportToLocal,
  SourcesStore? sourcesStore,
  CustomBlockedTagsStore? customBlockedTagsStore,
  Object? motionTag,
  ImageProvider<Object>? motionFrame,
  Widget Function(VideoPlayerPage page)? buildVideoPlayer,
}) {
  bool canAccess() => allowsSavedItem(item, customBlockedTagsStore);
  if (!canAccess()) return null;
  final online = item.isOnlineReference == true;
  final page = online ? reusableOnlineWorkPage(item.pageUrl) : null;
  final original = online ? reusableOnlineImageLink(item.onlineImageUrl) : null;
  final onlinePreview = online ? _savedOnlinePreview(item) : null;
  final tags = (jsonDecode(item.tags) as List<dynamic>).cast<String>();
  final savedAt = item.savedAt.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final savedAtText =
      '${savedAt.year}-${two(savedAt.month)}-${two(savedAt.day)} '
      '${two(savedAt.hour)}:${two(savedAt.minute)}';
  final isVideo = item.kind == MediaKind.video.name;
  final filePath = repository.filePathOf(item);
  final previewPath = isVideo ? repository.thumbnailPathOf(item) : filePath;
  final previewFile = File(previewPath);
  final rating = ContentRating.values.byName(item.rating);
  final sourceLabel = resolveSavedSourceLabel(
    source: SourceId.values.byName(item.source),
    pageUrl: item.pageUrl,
    customSourceNames: savedSourceNames(sourcesStore?.prefs),
  );
  // The name is presentation only. Bind all resolver callbacks to the trusted
  // work identity instead, even when a user literally names a source Pixiv.
  final pixivId = savedPixivWorkId(item);
  final pixivResolver = pixivId == null ? null : sourcesStore;
  final resolveAvailable = pixivResolver != null;
  final canDownload = !online || original != null || resolveAvailable;
  final reference = !online
      ? null
      : FeedItem(
          id: pixivId == null ? 'saved:${item.id}' : 'pixiv:$pixivId',
          source: SourceId.values.byName(item.source),
          kind: MediaKind.image,
          rating: rating,
          mediaUrl: original ?? savedOnlinePreviewUrl(item) ?? '',
          pageUrl: page ?? '',
          authorName: savedAuthorLabel(item),
          tags: tags,
          publishedAt: item.savedAt,
          width: item.width,
          height: item.height,
          pixivPageCount: item.pageCount,
        );
  final messenger = ScaffoldMessenger.maybeOf(context);
  var activePageIndex = 0;
  String? activePageUrl = original;
  List<String?>? resolvedGalleryPages;
  List<ImageProvider<Object>?>? resolvedGalleryProviders;

  void play() {
    if (!canAccess()) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('内容已被屏蔽，暂无法播放。')));
      return;
    }
    if (onPlayVideo != null) {
      onPlayVideo(item, filePath);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) {
          final player = VideoPlayerPage(
            url: Uri.file(filePath).toString(),
            title: item.authorName,
            progressKey: VideoProgressKey.forFile(item.sha256),
            customBlockedTagsStore: customBlockedTagsStore,
            canAccess: canAccess,
            accessChanges: customBlockedTagsStore,
            onPlaybackStarted: () {
              if (!canAccess()) return;
              final source = SourceId.values.firstWhere(
                (value) => value.name == item.source,
                orElse: () => SourceId.custom,
              );
              unawaited(
                BrowseHistoryStore.shared.recordEntry(
                  BrowseHistoryEntry(
                    id: 'saved:${item.sha256}',
                    itemId: 'saved:${item.sha256}',
                    kind: MediaKind.video,
                    source: source,
                    title: item.authorName,
                    authorName: savedAuthorLabel(item),
                    pageUrl: item.pageUrl,
                    rating: rating,
                    hasExplicitAdultRating: item.isR18Confirmed == true,
                    tags: tags,
                    viewedAt: DateTime.now(),
                  ),
                ),
              );
            },
          );
          return buildVideoPlayer?.call(player) ?? player;
        },
      ),
    );
  }

  Future<String?> exportToLocal([int? pageIndex]) async {
    if (!canAccess()) return '内容已被屏蔽。';
    if (reference != null) {
      final selectedIndex = pageIndex ?? activePageIndex;
      final selectedUrl = (resolvedGalleryPages != null &&
              selectedIndex >= 0 &&
              selectedIndex < resolvedGalleryPages!.length)
          ? resolvedGalleryPages![selectedIndex]
          : (selectedIndex == activePageIndex ? activePageUrl : null);
      if (selectedIndex > 0 &&
          (selectedUrl == null || selectedUrl.trim().isEmpty)) {
        return '这张原图暂不可用，请先重试。';
      }
      final url = selectedUrl != null && selectedUrl.trim().isNotEmpty
          ? selectedUrl
          : await originalFeedImageDownloadUrl(
              reference,
              knownOriginalUrl: original,
              resolvePixiv: () async => pixivResolver?.resolvePixivOriginal(
                reference,
                canAccess,
                foreground: true,
              ),
            );
      if (!canAccess()) return '内容已被屏蔽。';
      final result =
          await LocalMediaExporter.instance.saveNetworkImageToGallery(
        url,
        referer: page,
        checkAccess: () {
          if (!canAccess()) throw const LocalMediaExportException('内容已被屏蔽。');
        },
      );
      if (!canAccess()) return '内容已被屏蔽。';
      return result.message;
    }
    if (onExportToLocal != null) {
      return onExportToLocal(item, filePath);
    }
    final result = await LocalMediaExporter.instance.saveLocalFileToGallery(
      filePath,
      isVideo: isVideo,
      checkAccess: () {
        if (!canAccess()) throw const LocalMediaExportException('内容已被屏蔽。');
      },
    );
    return result.message;
  }

  Widget guard(Widget child, {bool route = false}) {
    final store = customBlockedTagsStore;
    if (store == null) return child;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => canAccess()
          ? child
          : route
              ? const Scaffold(body: Center(child: Text('内容已被屏蔽')))
              : const Center(child: Text('内容已被屏蔽')),
    );
  }

  void openFullImage() {
    if (!canAccess()) return;
    if (reference != null) {
      if (!canDownload) return;
      final plan = feedFullscreenImagePlan(
        reference,
        visibleOriginalUrl: original,
        visiblePreview: onlinePreview,
        canAccess: canAccess,
        resolveOriginal: (entry, stillNeeded, {refresh = false}) async =>
            pixivResolver?.resolvePixivOriginal(
          entry,
          () => canAccess() && stillNeeded(),
          refresh: refresh,
          foreground: true,
        ),
      );
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => guard(
            ChannelImageViewerPage(
              imageProvider: plan.initial,
              previewImageProvider: plan.preview,
              resolveOriginalOnOpen: plan.resolveOnOpen,
              resolveOriginal: plan.resolve,
              initialIndex: activePageIndex,
              initialGalleryPages: resolvedGalleryProviders,
              loadGallery: feedFullscreenGallery(
                reference,
                canAccess: canAccess,
                resolvePages: (entry, stillNeeded, {refresh = false}) async {
                  final pages = await pixivResolver?.resolvePixivArtworkPages(
                    entry,
                    stillNeeded,
                    refresh: refresh,
                    foreground: true,
                  );
                  if (pages != null) {
                    resolvedGalleryPages = pages;
                    resolvedGalleryProviders = null;
                    if (activePageIndex >= 0 &&
                        activePageIndex < pages.length) {
                      activePageUrl = pages[activePageIndex] ??
                          (activePageIndex == 0 ? original : null);
                    }
                  }
                  return pages;
                },
              ),
              galleryCountHint: item.pageCount,
              authorName: savedAuthorLabel(item),
              sourceLabel: sourceLabel,
              onSaveToGallery: exportToLocal,
              onSavePageToGallery: (index) => exportToLocal(index),
            ),
            route: true,
          ),
        ),
      );
      return;
    }
    if (isVideo || !previewFile.existsSync()) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => guard(
          ChannelImageViewerPage(
            imageProvider: FileImage(previewFile),
            authorName: savedAuthorLabel(item),
            sourceLabel: sourceLabel,
            onSaveToGallery: exportToLocal,
          ),
          route: true,
        ),
      ),
    );
  }

  return ChannelMediaDetail(
    isVideo: isVideo,
    authorName: savedAuthorLabel(item),
    sourceLabel: sourceLabel,
    pageUrl: (online ? page : reusableOnlineWorkPage(item.pageUrl)) ?? '',
    savedAtText: savedAtText,
    tags: tags,
    wrapContent: (child) => guard(child),
    footerHint: online ? '在线收藏 · 查看时联网，不保存原图' : null,
    sensitive: ratingRequiresBlur(rating),
    useMotionSheet: true,
    motion: motionTag == null || motionFrame == null
        ? null
        : ChannelDetailMotionConfig(
            tag: motionTag,
            frame: motionFrame,
          ),
    preview: online
        ? (reference != null &&
                pixivResolver != null &&
                (item.pageCount ?? 0) > 1
            ? FeedDetailGalleryPreview(
                item: reference,
                gridImage: onlinePreview,
                originalUrl: original,
                stillNeeded: canAccess,
                deferOriginalUntilMotionEnds: motionTag != null,
                resolveOriginal: (entry, stillNeeded,
                        {refresh = false}) async =>
                    pixivResolver.resolvePixivOriginal(
                  entry,
                  () => canAccess() && stillNeeded(),
                  refresh: refresh,
                  foreground: true,
                ),
                resolvePages: (entry, stillNeeded, {refresh = false}) async =>
                    pixivResolver.resolvePixivArtworkPages(
                  entry,
                  () => canAccess() && stillNeeded(),
                  refresh: refresh,
                  foreground: true,
                ),
                onPagesResolved: (pages, providers) {
                  resolvedGalleryPages = pages;
                  resolvedGalleryProviders = providers;
                  if (activePageIndex >= 0 && activePageIndex < pages.length) {
                    activePageUrl = pages[activePageIndex] ??
                        (activePageIndex == 0 ? original : null);
                  }
                },
                onPageChanged: (index, pageUrl, _) {
                  activePageIndex = index;
                  activePageUrl = pageUrl ?? (index == 0 ? original : null);
                },
              )
            : (onlinePreview == null
                ? null
                : Image(
                    image: onlinePreview,
                    width: double.infinity,
                    fit: BoxFit.fitWidth,
                    errorBuilder: (_, __, ___) => const SizedBox(height: 56),
                  )))
        : previewFile.existsSync()
            ? Image.file(
                previewFile,
                width: double.infinity,
                fit: isVideo ? BoxFit.cover : BoxFit.fitWidth,
                errorBuilder: (context, error, stackTrace) => isVideo
                    ? const SizedBox.shrink()
                    : ColoredBox(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        child: const SizedBox(
                          height: 140,
                          child: Center(
                            child: Icon(Icons.image_outlined, size: 32),
                          ),
                        ),
                      ),
              )
            : null,
    onOpenFullImage:
        (!isVideo && (online ? canDownload : previewFile.existsSync()))
            ? openFullImage
            : null,
    onPlayVideo: isVideo ? play : null,
    customActionsWidget: Builder(
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (online && canDownload && onlinePreview == null)
            OutlinedButton.icon(
              style: channelSecondaryButtonStyle(sheetContext, accent: true),
              onPressed: openFullImage,
              icon: const Icon(Icons.image_outlined, size: 16),
              label: const Text('查看大图'),
            ),
          if (canDownload)
            _SavedExportLocalButton(
              label: online ? '下载原图' : null,
              onExport: exportToLocal,
              onMessage: (text) {
                messenger
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(content: Text(text)));
              },
            ),
          if (page != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: channelSecondaryButtonStyle(sheetContext, accent: true),
              onPressed: () {
                if (!canAccess()) return;
                Navigator.of(sheetContext).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BrowserPage(
                      initialUrl: page,
                      sourcesStore: sourcesStore,
                      customBlockedTagsStore: customBlockedTagsStore,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('打开原站'),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style:
                      channelSecondaryButtonStyle(sheetContext, accent: true),
                  onPressed: () {
                    showCollectionPickerSheet(
                      sheetContext,
                      repository: repository,
                      itemIds: {item.id},
                      mode: CollectionPickerMode.edit,
                      canAccess: canAccess,
                    );
                  },
                  icon: const Icon(Icons.folder_outlined, size: 18),
                  label: const Text('加入收藏夹'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: channelSecondaryButtonStyle(
                    sheetContext,
                    destructive: true,
                  ),
                  onPressed: () async {
                    Navigator.of(sheetContext).pop();
                    await repository.moveToTrash(item);
                    messenger
                      ?..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          content: const Text('已移入回收站。'),
                          action: SnackBarAction(
                            label: '撤销',
                            onPressed: () async {
                              try {
                                await repository.restoreFromTrash(
                                  item,
                                  blockedTagsStore: customBlockedTagsStore,
                                );
                              } on RestoreFromTrashFailure catch (error) {
                                messenger
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(content: Text(error.message)),
                                  );
                              } catch (_) {
                                messenger
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    const SnackBar(
                                      content: Text('恢复失败，请稍后重试。'),
                                    ),
                                  );
                              }
                            },
                          ),
                        ),
                      );
                  },
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('移入回收站'),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

ImageProvider<Object>? _savedOnlinePreview(SavedItem item) {
  final url = savedOnlinePreviewUrl(item);
  if (url == null) return null;
  return NetworkImage(
    url,
    headers: networkMediaHeaders(
      mediaUrl: url,
      pageUrl: reusableOnlineImageLink(item.pageUrl),
    ),
  );
}

class _SavedExportLocalButton extends StatefulWidget {
  const _SavedExportLocalButton({
    required this.onExport,
    required this.onMessage,
    this.label,
  });

  final String? label;
  final Future<String?> Function() onExport;
  final ValueChanged<String> onMessage;

  @override
  State<_SavedExportLocalButton> createState() =>
      _SavedExportLocalButtonState();
}

class _SavedExportLocalButtonState extends State<_SavedExportLocalButton> {
  bool _exporting = false;

  Future<void> _handleTap() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final msg = await widget.onExport();
      if (!mounted) return;
      widget.onMessage(
        (msg != null && msg.trim().isNotEmpty) ? msg : '已导出。',
      );
    } catch (error) {
      if (!mounted) return;
      widget.onMessage(MediaActionCopy.exportFailure(error));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        style: channelSecondaryButtonStyle(context, accent: true),
        onPressed: _exporting ? null : _handleTap,
        icon: _exporting
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              )
            : const Icon(Icons.download_rounded, size: 18),
        label: Text(_exporting
            ? '导出中…'
            : widget.label ?? MediaActionCopy.exportLabel(context)),
      ),
    );
  }
}

/// Suppress legacy importer/site placeholders without rewriting stored data.
String savedAuthorLabel(SavedItem item) {
  final name = item.authorName.trim();
  if (name == '未知作者' ||
      ((item.source == SourceId.hanime.name ||
              item.source == SourceId.hanimeBookmarks.name) &&
          name == 'Hanime1')) {
    return '';
  }
  return name;
}
