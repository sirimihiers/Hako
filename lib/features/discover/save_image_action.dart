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

const unverifiedOriginalImageMessage = '站方未提供原图或禁止下载，仅支持浏览预览。';

typedef _TargetKey = ({String workId, Object? scope, String? handle});

final class _TargetState {
  bool busy = false;
  SavedRepository? owner;
  BookmarkResult? receipt;
}

typedef _BookmarkSubmitOutcome = ({
  String? message,
  _TargetKey target,
  SavedRepository? owner,
  BookmarkResult? receipt,
});

/// One work, one operation for normal/Pixiv works; per-handle receipt and busy
/// state for plugin multi-image works (handles stay strictly in memory).
class ImageBookmark extends ChangeNotifier implements ImageArchive {
  ImageBookmark({
    required this.item,
    required this.repository,
    required this.canAccess,
    required this.knownOriginalUrl,
    this.isTargetMissing,
    this.blockedTagsStore,
    this.currentTags,
    this.onSaveImage,
  });

  final FeedItem item;
  final Future<SavedRepository> Function() repository;
  final bool Function() canAccess;
  final String? Function() knownOriginalUrl;
  final bool Function()? isTargetMissing;

  /// The viewer may have swiped away from the page selected in the sheet.
  String? _viewerOriginal;
  bool _hasViewerTarget = false;
  String? get viewerOriginal => _viewerOriginal;
  set viewerOriginal(String? value) {
    if (value == null) {
      clearViewerTarget();
    } else {
      setViewerTarget(value);
    }
  }

  final Iterable<String> Function()? currentTags;
  final CustomBlockedTagsStore? blockedTagsStore;
  final Future<BookmarkResult> Function(FeedItem item)? onSaveImage;

  bool _disposed = false;
  // 归类只使用产生这份回执的真实仓库，不按作品 URL 重新查找，也不把
  // 外部自定义收藏回调返回的 ID 写到默认库。
  final Map<_TargetKey, _TargetState> _states = {};
  final Map<_TargetKey, _TargetKey> _resolvedAliases = {};
  _TargetKey? _lastMissingViewerTarget;
  int _missingViewerSeq = 0;

  void setViewerTarget(String? handle) {
    if (_disposed) return;
    final changed = !_hasViewerTarget || _viewerOriginal != handle;
    _hasViewerTarget = true;
    _viewerOriginal = handle;
    _lastMissingViewerTarget =
        handle == null ? _newMissingTarget('viewer') : null;
    if (changed) notifyListeners();
  }

  void clearViewerTarget() {
    if (_disposed) return;
    final changed = _hasViewerTarget || _viewerOriginal != null;
    _hasViewerTarget = false;
    _viewerOriginal = null;
    _lastMissingViewerTarget = null;
    if (changed) notifyListeners();
  }

  /// 详情页切页或图集重新解析后刷新当前目标的展示状态。
  void syncTarget() {
    if (!_disposed) notifyListeners();
  }

  _TargetKey _newMissingTarget(String kind) => (
        workId: item.id,
        scope: item.pluginAccess,
        handle: '__missing__:$kind:${++_missingViewerSeq}',
      );

  ({String? handle, bool missing}) _readCurrentSelection() {
    if (!item.isPluginWork) {
      final handle = _hasViewerTarget ? _viewerOriginal : knownOriginalUrl();
      return (handle: handle, missing: false);
    }
    if (_hasViewerTarget) {
      return (handle: _viewerOriginal, missing: _viewerOriginal == null);
    }
    final handle = knownOriginalUrl();
    final missing = isTargetMissing?.call() == true;
    return (handle: missing ? null : handle, missing: missing);
  }

  _TargetKey _rawTargetKeyFor(String? handle, {bool missing = false}) {
    if (!item.isPluginWork) {
      return (workId: item.id, scope: null, handle: null);
    }
    if (missing) {
      return _hasViewerTarget && _lastMissingViewerTarget != null
          ? _lastMissingViewerTarget!
          : (workId: item.id, scope: item.pluginAccess, handle: '__missing__');
    }
    return (workId: item.id, scope: item.pluginAccess, handle: handle);
  }

  _TargetKey _resolveAlias(_TargetKey key) {
    var current = key;
    final visited = <_TargetKey>{};
    while (visited.add(current)) {
      final next = _resolvedAliases[current];
      if (next == null) break;
      current = next;
    }
    return current;
  }

  _TargetKey get _currentTargetKey {
    final selection = _readCurrentSelection();
    return _resolveAlias(
      _rawTargetKeyFor(selection.handle, missing: selection.missing),
    );
  }

  _TargetState _stateFor(_TargetKey key, {bool create = false}) {
    final resolved = _resolveAlias(key);
    if (!create) return _states[resolved] ?? _TargetState();
    return _states.putIfAbsent(resolved, _TargetState.new);
  }

  BookmarkResult? _receiptFor(_TargetKey key) => _stateFor(key).receipt;
  SavedRepository? _ownerFor(_TargetKey key) => _stateFor(key).owner;

  BookmarkResult? get receipt => _stateFor(_currentTargetKey).receipt;
  SavedRepository? get _owner => _stateFor(_currentTargetKey).owner;

  bool _canOrganizeFor(_TargetKey key) {
    final state = _stateFor(key);
    if (_disposed ||
        state.owner == null ||
        state.receipt?.active != true ||
        blockedTagsStore?.loaded == false ||
        !canAccess()) {
      return false;
    }
    final blocked = blockedTagsStore?.tags ?? const <String>[];
    return ![...item.tags, ...?currentTags?.call()]
        .any((tag) => ContentRules.isBlockedByAny(tag, blocked));
  }

  @override
  bool get busy => _stateFor(_currentTargetKey).busy;
  @override
  bool get archived => receipt != null;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  @override
  Future<String?> submit(BuildContext context) async {
    return (await _submitWithTarget(context))?.message;
  }

  Future<_BookmarkSubmitOutcome?> _submitWithTarget(
      BuildContext context) async {
    if (_disposed || !context.mounted) return null;
    final selection = _readCurrentSelection();
    final requestedKey =
        _rawTargetKeyFor(selection.handle, missing: selection.missing);
    final initialKey = _resolveAlias(requestedKey);
    final initialState = _stateFor(initialKey, create: true);
    if (initialState.busy || initialState.receipt != null) return null;

    if (!item.hasVerifiedOriginal) {
      return (
        message: unverifiedOriginalImageMessage,
        target: initialKey,
        owner: null,
        receipt: null,
      );
    }

    if (item.isPluginWork && selection.missing) {
      return (
        message: '这张原图暂不可用，请先重试。',
        target: initialKey,
        owner: null,
        receipt: null,
      );
    }

    bool active() =>
        !_disposed &&
        context.mounted &&
        blockedTagsStore?.loaded != false &&
        canAccess();
    void check() => checkFeedImageAccess(item,
        customBlockedTagsStore: blockedTagsStore, canAccess: active);

    final busyStates = <_TargetState>{initialState};
    initialState.busy = true;
    var frozenKey = initialKey;
    var frozenOriginal = selection.handle;
    var addedAlias = false;
    notifyListeners();
    try {
      check();
      final override = onSaveImage;
      SavedRepository? owner;
      ({SaveOutcome outcome, String hash, FeedItem stored})? offline;
      if (override == null &&
          item.isPluginWork &&
          (frozenOriginal == null || frozenOriginal == item.mediaUrl)) {
        final access = item.pluginAccess!;
        final pages = await access.gallery(() => active() && access.active);
        if (!context.mounted || _disposed) return null;
        check();
        final resolved = frozenOriginal == null ||
                (frozenOriginal == item.mediaUrl &&
                    !pages.contains(frozenOriginal))
            ? pages.firstOrNull
            : frozenOriginal;
        if (resolved == null || !pages.contains(resolved)) {
          throw const ImageDownloadException('该页原图暂不可用。');
        }
        if (resolved != frozenOriginal) {
          frozenOriginal = resolved;
          final resolvedKey = _rawTargetKeyFor(resolved);
          final resolvedState = _stateFor(resolvedKey, create: true);
          if (resolvedState.receipt != null) {
            _resolvedAliases[requestedKey] = resolvedKey;
            return (
              message: '这张图片已经在收藏库里了。',
              target: resolvedKey,
              owner: resolvedState.owner,
              receipt: resolvedState.receipt,
            );
          }
          if (resolvedState.busy) return null;
          _resolvedAliases[requestedKey] = resolvedKey;
          addedAlias = true;
          resolvedState.busy = true;
          busyStates.add(resolvedState);
          frozenKey = resolvedKey;
        }
      }
      Future<BookmarkResult> write({int? restoreId}) async {
        final repo = owner ??= await repository();
        check();
        if (item.isPluginWork && offline == null) {
          final saver = FeedImageSaver(
              repository: repo, customBlockedTagsStore: blockedTagsStore);
          try {
            offline = await saver.savePluginOriginal(item,
                handle: frozenOriginal, canAccess: active);
          } finally {
            saver.close();
          }
        }
        final result = await repo.bookmarkImage(offline?.stored ?? item,
            offlineHash: offline?.hash,
            knownOriginalUrl: frozenOriginal,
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
      if (!context.mounted || _disposed) {
        if (addedAlias) _resolvedAliases.remove(requestedKey);
        return null;
      }
      check();
      if (!result.active) {
        final confirmed = await showChannelConfirmDialog(context,
            title: '从回收站恢复？',
            message: '这张图片在回收站中。恢复后会保留原来的收藏夹。',
            confirmLabel: '恢复');
        if (!confirmed || !context.mounted || _disposed) {
          if (addedAlias) _resolvedAliases.remove(requestedKey);
          return null;
        }
        check();
        result = await write(restoreId: result.itemId);
        if (!context.mounted || _disposed) {
          if (addedAlias) _resolvedAliases.remove(requestedKey);
          return null;
        }
        check();
      }
      if (!result.active || result.itemId <= 0) {
        throw BookmarkFailure(BookmarkProblem.stale);
      }
      final targetState = _stateFor(frozenKey, create: true);
      targetState.owner = owner;
      targetState.receipt = result;
      final message = switch (result.status) {
        BookmarkStatus.added => MediaActionCopy.addedToLibrary,
        BookmarkStatus.existing => '这张图片已经在收藏库里了。',
        BookmarkStatus.restored => '已从回收站恢复。',
        BookmarkStatus.trashed => null,
      };
      return (
        message: message,
        target: frozenKey,
        owner: owner,
        receipt: result,
      );
    } on BookmarkFailure catch (error) {
      if (addedAlias) _resolvedAliases.remove(requestedKey);
      return (
        message: error.problem.message,
        target: frozenKey,
        owner: null,
        receipt: null,
      );
    } on ImageDownloadException {
      if (addedAlias) _resolvedAliases.remove(requestedKey);
      return (
        message: BookmarkProblem.blocked.message,
        target: frozenKey,
        owner: null,
        receipt: null,
      );
    } catch (_) {
      if (addedAlias) _resolvedAliases.remove(requestedKey);
      return (
        message: '收藏失败，请重试。',
        target: frozenKey,
        owner: null,
        receipt: null,
      );
    } finally {
      for (final state in busyStates) {
        state.busy = false;
      }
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
  void _feedback(
    String message, {
    bool allowPicker = false,
    _TargetKey? target,
    SavedRepository? owner,
    int? itemId,
  }) {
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
        action: allowPicker && target != null && owner != null && itemId != null
            ? SnackBarAction(
                label: '加入收藏夹',
                textColor: HakoColors.accentLight,
                onPressed: () {
                  if (_current(bookmark)) {
                    _file(target: target, owner: owner, itemId: itemId);
                  }
                })
            : null,
      ));
      bar.closed.then((_) {
        if (mounted && version == _noticeVersion) _notice.hide();
      });
    });
  }

  Future<void> _file({
    required _TargetKey target,
    required SavedRepository? owner,
    required int? itemId,
    int? quickId,
  }) async {
    final bookmark = widget.bookmark;
    if (_filing || owner == null || itemId == null) return;
    bool active() =>
        _current(bookmark) &&
        bookmark._canOrganizeFor(target) &&
        identical(bookmark._ownerFor(target), owner) &&
        bookmark._receiptFor(target)?.itemId == itemId;
    if (!active()) {
      _feedback(BookmarkProblem.blocked.message);
      return;
    }
    setState(() => _filing = true);
    try {
      if (quickId != null) {
        await owner.addItemsToCollections({itemId}, {quickId});
      } else {
        final confirmed = await showCollectionPickerSheet(context,
            repository: owner,
            itemIds: {itemId},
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
    final outcome = await bookmark._submitWithTarget(context);
    if (!_current(bookmark) || outcome == null || outcome.message == null) {
      return;
    }
    if (outcome.owner != null &&
        outcome.receipt != null &&
        bookmark._canOrganizeFor(outcome.target)) {
      _feedback(
        outcome.message!,
        allowPicker: true,
        target: outcome.target,
        owner: outcome.owner,
        itemId: outcome.receipt!.itemId,
      );
    } else {
      widget.onMessage(outcome.message!);
    }
  }

  Future<void> _handleExportTap() async {
    if (_exporting) return;
    if (!widget.bookmark.item.hasVerifiedOriginal) {
      widget.onMessage(unverifiedOriginalImageMessage);
      return;
    }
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
              final target = widget.bookmark._currentTargetKey;
              final saving = widget.bookmark.busy;
              final saved = widget.bookmark.archived;
              final owner = widget.bookmark._owner;
              final itemId = widget.bookmark.receipt?.itemId;
              final organize = saved && owner != null && itemId != null;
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
                        ? () =>
                            _file(target: target, owner: owner, itemId: itemId)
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
                  if (saved && owner != null && itemId != null)
                    _RecentFolders(
                        key: ValueKey((widget.bookmark, target, itemId)),
                        owner: owner,
                        onTap: _filing
                            ? null
                            : (id) => _file(
                                  target: target,
                                  owner: owner,
                                  itemId: itemId,
                                  quickId: id,
                                )),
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
