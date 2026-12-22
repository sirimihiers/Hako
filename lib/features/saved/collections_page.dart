import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/glass_top_bar.dart';
import 'data/saved_database.dart';
import 'data/saved_repository.dart';

/// 弹出「新建收藏夹」对话框；创建成功返回新建的收藏夹 id，取消返回 null。
Future<int?> showCreateCollectionDialog(
  BuildContext context, {
  required SavedDatabase database,
}) {
  return showDialog<int>(
    context: context,
    builder: (dialogContext) => _CollectionNameDialog<int>(
      title: '新建收藏夹',
      confirmLabel: '创建',
      hintText: '例如：最爱、作画参考',
      onSubmit: (name) => database.createCollection(name),
    ),
  );
}

/// 弹出「重命名收藏夹」对话框。
Future<void> showRenameCollectionDialog(
  BuildContext context, {
  required SavedDatabase database,
  required Collection collection,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _CollectionNameDialog<void>(
      title: '重命名收藏夹',
      confirmLabel: '保存',
      initialText: collection.name,
      onSubmit: (name) => database.renameCollection(collection.id, name),
    ),
  );
}

class _CollectionNameDialog<T> extends StatefulWidget {
  const _CollectionNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.onSubmit,
    this.initialText = '',
    this.hintText,
  });

  final String title;
  final String confirmLabel;
  final String initialText;
  final String? hintText;
  final Future<T> Function(String name) onSubmit;

  @override
  State<_CollectionNameDialog<T>> createState() =>
      _CollectionNameDialogState<T>();
}

class _CollectionNameDialogState<T> extends State<_CollectionNameDialog<T>> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    try {
      final result = await widget.onSubmit(_controller.text);
      if (mounted) Navigator.of(context).pop(result);
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() => _errorText = e.message?.toString() ?? '名称无效');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCupertino = isCupertinoPlatform(context);

    final field = TextField(
      controller: _controller,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        hintText: widget.hintText,
        errorText: _errorText,
        isDense: isCupertino,
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : const Color(0xFFF3F5F6),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: channelCardBorder(theme.brightness)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: channelCardBorder(theme.brightness)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: channelAccent, width: 1.4),
        ),
      ),
    );

    return AlertDialog.adaptive(
      surfaceTintColor: Colors.transparent,
      title: Text(widget.title),
      content: isCupertino
          ? Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Material(
                type: MaterialType.transparency,
                child: field,
              ),
            )
          : field,
      actions: [
        buildAdaptiveDialogAction(
          context,
          label: '取消',
          onPressed: () => Navigator.of(context).pop(),
        ),
        buildAdaptiveDialogAction(
          context,
          label: widget.confirmLabel,
          isDefault: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// 显式区分完整编辑与增量追加。批量只选了一件时仍然不能替换原有归属。
enum CollectionPickerMode { edit, append }

Future<bool> showCollectionPickerSheet(
  BuildContext context, {
  required SavedRepository repository,
  required Set<int> itemIds,
  required CollectionPickerMode mode,
  required bool Function() canAccess,
}) async {
  final ids = Set<int>.unmodifiable(itemIds);
  final edit = mode == CollectionPickerMode.edit;
  if (ids.isEmpty || (edit && ids.length != 1) || !canAccess()) return false;
  final entry = ModalRoute.of(context);
  bool active() => context.mounted && entry?.isCurrent != false && canAccess();
  final Set<int> initial;
  try {
    initial = edit
        ? await repository.database.getCollectionIdsForItem(ids.single)
        : <int>{};
    if (!active()) return false;
    await repository.recentCollections.load();
  } catch (_) {
    if (context.mounted && active()) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('无法读取收藏夹，请稍后再试。')));
    }
    return false;
  }
  if (!context.mounted || !active()) return false;
  return await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        useSafeArea: true,
        showDragHandle: false,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        backgroundColor: channelCardColor(Theme.of(context).brightness),
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(HakoRadius.sheet)),
        ),
        builder: (_) => _CollectionPicker(
          repository: repository,
          selected: initial,
          edit: edit,
          itemIds: ids,
          canAccess: () =>
              context.mounted && entry?.isActive != false && canAccess(),
        ),
      ) ??
      false;
}

class _CollectionPicker extends StatefulWidget {
  const _CollectionPicker({
    required this.repository,
    required this.selected,
    required this.edit,
    required this.itemIds,
    required this.canAccess,
  });
  final SavedRepository repository;
  final Set<int> selected;
  final bool edit;
  final Set<int> itemIds;
  final bool Function() canAccess;

  @override
  State<_CollectionPicker> createState() => _CollectionPickerState();
}

class _CollectionPickerState extends State<_CollectionPicker> {
  late final _stream = widget.repository.database.watchCollectionsWithCount();
  late final _selected = widget.selected.toSet();
  final _search = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy || !widget.canAccess()) return;
    final id = await showCreateCollectionDialog(context,
        database: widget.repository.database);
    if (!mounted || id == null) return;
    setState(() {
      _selected.add(id);
      _search.clear();
    });
  }

  Future<void> _submit() async {
    if (_busy || (!widget.edit && _selected.isEmpty)) return;
    if (!widget.canAccess()) {
      setState(() => _error = '作品状态已变化，请返回重新选择。');
      return;
    }
    setState(() => _busy = true);
    try {
      if (widget.edit) {
        await widget.repository
            .setItemCollections(widget.itemIds.single, _selected);
      } else {
        await widget.repository
            .addItemsToCollections(widget.itemIds, _selected);
      }
      if (!mounted) return;
      final route = ModalRoute.of<bool>(context);
      if (route?.isCurrent == true) {
        Navigator.pop(context, true);
      } else if (route != null && route.isActive) {
        // 应用锁等独立覆盖层不能替本次确认被弹出。
        Navigator.of(context).removeRoute(route, true);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '归类失败，请检查作品和收藏夹是否仍然存在。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
        canPop: !_busy,
        child: Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: StreamBuilder<List<CollectionSummary>>(
              stream: _stream,
              builder: (context, snapshot) => ListenableBuilder(
                listenable: widget.repository.recentCollections,
                builder: (context, _) => _buildPicker(snapshot),
              ),
            ),
          ),
        ));
  }

  Widget _buildPicker(AsyncSnapshot<List<CollectionSummary>> snapshot) {
    final all =
        widget.repository.recentCollections.ordered(snapshot.data ?? const []);
    final searchable = all.length >= 7;
    final query = searchable ? _search.text.trim().toLowerCase() : '';
    final visible = query.isEmpty
        ? all
        : all
            .where((row) => row.collection.name.toLowerCase().contains(query))
            .toList();
    final canCommit =
        !_busy && snapshot.hasData && (widget.edit || _selected.isNotEmpty);
    // 即使整页都是收藏夹，也不用滚到底才能确认。横屏键盘下标题和搜索框可以一同滚走。
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
          child: CustomScrollView(
        shrinkWrap: true,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
              child: Column(children: [
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: Text('加入收藏夹',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700))),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: channelAccent,
                  splashFactory: isCupertinoPlatform(context)
                      ? NoSplash.splashFactory
                      : null,
                ),
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新建'),
              ),
            ]),
            if (searchable)
              TextField(
                controller: _search,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜索收藏夹',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(_search.clear)),
                ),
              ),
            if (snapshot.hasError)
              const Text('无法读取收藏夹，请稍后再试。')
            else if (!snapshot.hasData)
              const Center(child: CircularProgressIndicator.adaptive())
            else if (visible.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(all.isEmpty ? '还没有收藏夹，点右上角「新建」创建一个。' : '未找到收藏夹。',
                      textAlign: TextAlign.center)),
          ])),
          SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) => _option(visible[index])),
        ],
      )),
      if (_error case final message?)
        Text(message, style: const TextStyle(color: channelDanger)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
            child: OutlinedButton(
                style: channelSecondaryButtonStyle(context),
                onPressed: _busy ? null : () => Navigator.pop(context, false),
                child: const Text('取消'))),
        const SizedBox(width: 10),
        Expanded(
            child: FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: channelAccent,
                    foregroundColor: Colors.white,
                    padding: HakoSpacing.primaryButton,
                    splashFactory: isCupertinoPlatform(context)
                        ? NoSplash.splashFactory
                        : null,
                    shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(HakoRadius.control))),
                onPressed: canCommit ? _submit : null,
                child: Text(_busy ? '处理中…' : '完成'))),
      ]),
    ]);
  }

  Widget _option(CollectionSummary row) {
    final folder = row.collection;
    return CheckboxListTile.adaptive(
      key: ValueKey('collection-picker-${folder.id}'),
      activeColor: channelAccent,
      value: _selected.contains(folder.id),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control)),
      title: Text(folder.name),
      secondary:
          Text('${row.itemCount}', style: channelMono(context, size: 12)),
      onChanged: _busy
          ? null
          : (checked) => setState(() {
                _error = null;
                if (checked == true) {
                  _selected.add(folder.id);
                } else {
                  _selected.remove(folder.id);
                }
              }),
    );
  }
}

/// 收藏夹管理页：创建、重命名、删除收藏夹。
class CollectionsPage extends StatelessWidget {
  const CollectionsPage({
    super.key,
    required this.repository,
    this.onSelectCollection,
  });

  final SavedRepository repository;
  final ValueChanged<int>? onSelectCollection;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: channelBackground(theme.brightness),
      ),
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: glassAwareAppBar(
          context,
          level: ChannelBarLevel.secondary,
          title: const Text('收藏夹'),
          actions: [
            TopBarAction(
              tooltip: '新建收藏夹',
              icon: Icons.add,
              symbol: 'plus',
              onPressed: () => showCreateCollectionDialog(
                context,
                database: repository.database,
              ),
            ),
          ],
        ),
        body: Stack(
          children: [
            const Positioned.fill(
              child: ChannelBackdrop(
                word: 'FOLDERS',
                subtitle: 'HAKO // COLLECTIONS\nCUSTOM CURATION · LOCAL',
              ),
            ),
            SafeArea(
              top: false,
              bottom: false,
              child: Builder(
                builder: (bodyContext) {
                  final topInset = channelTopInset(bodyContext);
                  final bottomInset = MediaQuery.paddingOf(bodyContext).bottom;
                  return StreamBuilder<List<CollectionSummary>>(
                    stream: repository.database.watchCollectionsWithCount(),
                    builder: (context, snapshot) {
                      final list = snapshot.data;
                      if (list == null) {
                        return Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: const Center(
                            child: CircularProgressIndicator.adaptive(),
                          ),
                        );
                      }
                      if (list.isEmpty) {
                        return Padding(
                          padding: EdgeInsets.only(top: topInset),
                          child: ChannelEmptyCard(
                            code: 'Folders // EMPTY',
                            message:
                                '还没有创建任何收藏夹。\n可以按题材、画师或参考类型分组整理已收藏作品。',
                            action: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: channelAccent,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shadowColor: Colors.transparent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => showCreateCollectionDialog(
                                context,
                                database: repository.database,
                              ),
                              icon: const Icon(Icons.add),
                              label: const Text('新建收藏夹'),
                            ),
                          ),
                        );
                      }

                      return ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          topInset + 12,
                          12,
                          24 + bottomInset,
                        ),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final summary = list[index];
                    final col = summary.collection;
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        color: channelCardColor(theme.brightness),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: channelCardBorder(theme.brightness),
                          width: 0.75,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.28 : 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        onTap: () {
                          final callback = onSelectCollection;
                          if (callback != null) {
                            callback(col.id);
                          } else {
                            Navigator.of(context).pop(col.id);
                          }
                        },
                        leading: Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: channelAccent.withValues(
                              alpha: isDark ? 0.18 : 0.12,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.folder_outlined,
                            color: channelAccent,
                          ),
                        ),
                        title: Text(
                          col.name,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${summary.itemCount} 项作品',
                          style: channelMono(context, size: 11),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: '重命名',
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => showRenameCollectionDialog(
                                context,
                                database: repository.database,
                                collection: col,
                              ),
                            ),
                            IconButton(
                              tooltip: '删除收藏夹',
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () => _confirmDelete(context, col),
                            ),
                            ],
                          ),
                        ),
                      ),
                    );
                    },
                  );
                },
              );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, Collection col) async {
    final ok = await showChannelConfirmDialog(
      context,
      title: '删除收藏夹',
      message: '确定删除收藏夹「${col.name}」吗？\n里面的作品仍会保留在收藏库中，不会被删除。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (ok) {
      await repository.database.deleteCollection(col.id);
    }
  }
}
