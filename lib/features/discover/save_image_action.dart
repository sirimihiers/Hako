import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/image_viewer_page.dart';
import '../../shared/media/media_action_copy.dart';
import '../saved/collections_page.dart';
import '../saved/data/saved_database.dart';
import '../saved/data/saved_repository.dart';

import 'data/content_rules.dart';
import 'image_saver.dart';
import 'model/feed_item.dart';

/// One work, one operation: sheet and viewer share both progress and the
/// committed row ID. The caller owns this object for the detail's lifetime.
class ImageBookmark extends ChangeNotifier implements ImageArchive {
  ImageBookmark({
    required this.item,
    required this.repository,
    required this.canAccess,
    required this.knownOriginalUrl,
    this.blockedTagsStore,
    this.currentTags,
    this.onSaveImage,
  });

  final FeedItem item;
  final Future<SavedRepository> Function() repository;
  final bool Function() canAccess;
  final String? Function() knownOriginalUrl;

  /// The viewer may have swiped away from the page selected in the sheet.
  String? viewerOriginal;
  final Iterable<String> Function()? currentTags;
  final CustomBlockedTagsStore? blockedTagsStore;
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;

  bool _disposed = false;
  bool _busy = false;
  // 归类只使用产生这份回执的真实仓库，不按作品 URL 重新查找，也不把
  // 外部自定义收藏回调返回的 ID 写到默认库。
  SavedRepository? _owner;
  BookmarkResult? _receipt;
  BookmarkResult? get receipt => _receipt;

  bool get _canOrganize {
    if (_disposed ||
        _owner == null ||
        _receipt?.active != true ||
        blockedTagsStore?.loaded == false ||
        !canAccess()) {
      return false;
    }
    final blocked = blockedTagsStore?.tags ?? const <String>[];
    return ![...item.tags, ...?currentTags?.call()]
        .any((tag) => ContentRules.isBlockedByAny(tag, blocked));
  }

  @override
  bool get busy => _busy;
  @override
  bool get archived => _receipt != null;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  @override
  Future<String?> submit(BuildContext context) async {
    if (_disposed || busy || archived || !context.mounted) return null;
    bool active() =>
        !_disposed &&
        context.mounted &&
        blockedTagsStore?.loaded != false &&
        canAccess();
    void check() => checkFeedImageAccess(item,
        customBlockedTagsStore: blockedTagsStore, canAccess: active);

    _busy = true;
    notifyListeners();
    try {
      check();
      // Freeze the identity while a dialog is open; a newly loaded original
      // must not change which row a user just agreed to restore.
      final original = viewerOriginal ?? knownOriginalUrl();
      final override = onSaveImage;
      SavedRepository? owner;
      ({SaveOutcome outcome, String hash, FeedItem stored})? offline;
      Future<BookmarkResult> write({int? restoreId}) async {
        final repo = owner ??= await repository();
        check();
        if (item.isPluginWork && offline == null) {
          final saver = FeedImageSaver(
              repository: repo, customBlockedTagsStore: blockedTagsStore);
          try {
            offline = await saver.savePluginOriginal(item,
                handle: original, canAccess: active);
          } finally {
            saver.close();
          }
        }
        final result = await repo.bookmarkImage(offline?.stored ?? item,
            offlineHash: offline?.hash,
            knownOriginalUrl: original,
            restoreItemId: restoreId,
            currentTags: currentTags,
            currentBlockedTags: () => blockedTagsStore?.tags ?? const [],
            canAccess: active);
        return offline?.outcome == SaveOutcome.saved &&
                result.status == BookmarkStatus.existing
            ? BookmarkResult(result.itemId, BookmarkStatus.added)
            : result;
      }

      var result = await (override == null ? write() : override(item));
      if (!context.mounted || _disposed) return null;
      check();
      if (!result.active) {
        final confirmed = await showChannelConfirmDialog(context,
            title: '从回收站恢复？',
            message: '这张图片在回收站中。恢复后会保留原来的收藏夹。',
            confirmLabel: '恢复');
        if (!confirmed || !context.mounted || _disposed) return null;
        check();
        result = await write(restoreId: result.itemId);
        if (!context.mounted || _disposed) return null;
        check();
      }
      if (!result.active || result.itemId <= 0) {
        throw BookmarkFailure(BookmarkProblem.stale);
      }
      _owner = owner;
      _receipt = result;
      return switch (result.status) {
        BookmarkStatus.added => MediaActionCopy.addedToLibrary,
        BookmarkStatus.existing => '这张图片已经在收藏库里了。',
        BookmarkStatus.restored => '已从回收站恢复。',
        BookmarkStatus.trashed => null,
      };
    } on BookmarkFailure catch (error) {
      return error.problem.message;
    } on ImageDownloadException {
      return BookmarkProblem.blocked.message;
    } catch (_) {
      return '收藏失败，请重试。';
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }
}

/// 发现页 / 在线标签搜索结果共用的「收藏图片和导出」按钮组。
class SaveImageAction extends StatefulWidget {
  const SaveImageAction({
    super.key,
    required this.bookmark,
    required this.onExportToLocal,
    required this.onMessage,
  });

  final ImageBookmark bookmark;
  final Future<String?> Function() onExportToLocal;
  final ValueChanged<String> onMessage;

  @override
  State<SaveImageAction> createState() => _SaveImageActionState();
}

class _SaveImageActionState extends State<SaveImageAction> {
  bool _exporting = false;
  bool _filing = false;
  final _notice = OverlayPortalController();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  int _noticeVersion = 0;

  bool _current(ImageBookmark bookmark) =>
      mounted && identical(widget.bookmark, bookmark) && !bookmark._disposed;

  // 页面级 ScaffoldMessenger 在模态详情背后。提示属于当前详情路由，
  // 随弹层销毁，不把可点击的旧作品 ID 留在返回后的页面上。
  void _feedback(String message, {bool allowPicker = false}) {
    final bookmark = widget.bookmark;
    if (!_current(bookmark)) return;
    final version = ++_noticeVersion;
    _notice.show();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current(bookmark) || version != _noticeVersion) return;
      final host = _messenger.currentState;
      if (host == null) return;
      host.removeCurrentSnackBar();
      final bar = host.showSnackBar(SnackBar(
        persist: false,
        content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
        actionOverflowThreshold: 1,
        action: allowPicker
            ? SnackBarAction(
                label: '加入收藏夹',
                textColor: HakoColors.accentLight,
                onPressed: () {
                  if (_current(bookmark)) _file();
                })
            : null,
      ));
      bar.closed.then((_) {
        if (mounted && version == _noticeVersion) _notice.hide();
      });
    });
  }

  Future<void> _file({int? quickId}) async {
    final bookmark = widget.bookmark;
    final owner = bookmark._owner;
    final id = bookmark.receipt?.itemId;
    if (_filing || owner == null || id == null) return;
    bool active() => _current(bookmark) && bookmark._canOrganize;
    if (!active()) {
      _feedback(BookmarkProblem.blocked.message);
      return;
    }
    setState(() => _filing = true);
    try {
      if (quickId != null) {
        await owner.addItemsToCollections({id}, {quickId});
      } else {
        final confirmed = await showCollectionPickerSheet(context,
            repository: owner,
            itemIds: {id},
            mode: CollectionPickerMode.edit,
            canAccess: active);
        if (!confirmed) return;
      }
      if (_current(bookmark)) {
        _feedback(quickId == null ? '已更新收藏夹。' : '已加入收藏夹。');
      }
    } catch (_) {
      if (_current(bookmark)) _feedback('归类失败，请检查作品和收藏夹是否仍然存在。');
    } finally {
      if (mounted) setState(() => _filing = false);
    }
  }

  Future<void> _handleSaveTap() async {
    final bookmark = widget.bookmark;
    final message = await bookmark.submit(context);
    if (!_current(bookmark) || message == null) return;
    if (bookmark._canOrganize) {
      _feedback(message, allowPicker: true);
    } else {
      widget.onMessage(message);
    }
  }

  Future<void> _handleExportTap() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final msg = await widget.onExportToLocal();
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
    final isCupertino = isCupertinoPlatform(context);
    return OverlayPortal(
        controller: _notice,
        overlayChildBuilder: (context) => SafeArea(
              child: Align(
                  alignment: Alignment.topCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(HakoRadius.control),
                    child: SizedBox(
                      width:
                          (MediaQuery.sizeOf(context).width - 24).clamp(0, 540),
                      height:
                          MediaQuery.textScalerOf(context).scale(14) * 3 + 32,
                      child: ScaffoldMessenger(
                          key: _messenger,
                          child: const Scaffold(
                            backgroundColor: Colors.transparent,
                            resizeToAvoidBottomInset: false,
                          )),
                    ),
                  )),
            ),
        child: ListenableBuilder(
            listenable: widget.bookmark,
            builder: (context, _) {
              final saving = widget.bookmark.busy;
              final saved = widget.bookmark.archived;
              final owner = widget.bookmark._owner;
              final organize = saved && owner != null;
              final primary = FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: channelAccent,
                  foregroundColor: channelBackground(Brightness.dark),
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  splashFactory: isCupertino ? NoSplash.splashFactory : null,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: saving || _filing || (saved && !organize)
                    ? null
                    : organize
                        ? () => _file()
                        : _handleSaveTap,
                icon: saving
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      )
                    : Icon(saved ? Icons.check : Icons.bookmark_add_outlined,
                        size: 18),
                label: Text(
                  saving
                      ? MediaActionCopy.collecting
                      : organize
                          ? '已收藏 · 收藏夹'
                          : saved
                              ? MediaActionCopy.collected
                              : MediaActionCopy.collectImage,
                ),
              );
              final download = OutlinedButton.icon(
                style: channelSecondaryButtonStyle(context, accent: true),
                onPressed: _exporting ? null : _handleExportTap,
                icon: _exporting
                    ? const SizedBox.square(
                        dimension: 16,
                        child:
                            CircularProgressIndicator.adaptive(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(_exporting ? '下载中…' : '下载原图'),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  LayoutBuilder(builder: (context, constraints) {
                    final stacked = constraints.maxWidth <
                        MediaQuery.textScalerOf(context).scale(14) *
                                (organize ? 14 : 10) +
                            90;
                    if (stacked) {
                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            primary,
                            const SizedBox(height: 8),
                            download
                          ]);
                    }
                    return Row(children: [
                      Expanded(flex: organize ? 3 : 2, child: primary),
                      const SizedBox(width: 10),
                      Expanded(flex: 2, child: download),
                    ]);
                  }),
                  if (organize)
                    _RecentFolders(
                        key: ObjectKey(widget.bookmark),
                        owner: owner,
                        onTap: _filing ? null : (id) => _file(quickId: id)),
                ],
              );
            }));
  }
}

class _RecentFolders extends StatefulWidget {
  const _RecentFolders({super.key, required this.owner, required this.onTap});
  final SavedRepository owner;
  final ValueChanged<int>? onTap;

  @override
  State<_RecentFolders> createState() => _RecentFoldersState();
}

class _RecentFoldersState extends State<_RecentFolders> {
  late final _folders = widget.owner.database.watchCollectionsWithCount();

  @override
  void initState() {
    super.initState();
    widget.owner.recentCollections.load();
  }

  @override
  Widget build(BuildContext context) {
    final usage = widget.owner.recentCollections;
    return StreamBuilder<List<CollectionSummary>>(
      stream: _folders,
      builder: (context, snapshot) => ListenableBuilder(
        listenable: usage,
        builder: (context, _) {
          final rows = usage.recent(snapshot.data ?? const []).take(3);
          if (rows.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, children: [
              for (final row in rows)
                ActionChip(
                  key: ValueKey('recent-folder-${row.collection.id}'),
                  avatar: const Icon(Icons.folder_outlined, size: 16),
                  label: Text(row.collection.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  shape: StadiumBorder(
                      side: BorderSide(
                          color:
                              channelCardBorder(Theme.of(context).brightness))),
                  backgroundColor: channelAccent.withValues(alpha: .08),
                  onPressed: widget.onTap == null
                      ? null
                      : () => widget.onTap?.call(row.collection.id),
                ),
            ]),
          );
        },
      ),
    );
  }
}
