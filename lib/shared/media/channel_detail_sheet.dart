import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../design_system/tokens/hako_radius.dart';
import '../../design_system/tokens/hako_spacing.dart';
import '../../design_system/platform/platform_interaction.dart';
import '../../design_system/primitives/hako_button.dart';
import '../../design_system/primitives/hako_panel.dart';
import '../../design_system/primitives/hako_pill.dart';
import 'channel_avatar.dart';
import 'channel_detail_motion.dart';
import 'channel_media_detail.dart';
import 'local_author_follows.dart';
import 'translation_scope.dart';

/// 频道风格详情弹窗：统一的头部 `Pic./Vid.` 标签、可选媒体预览、作者/来源信息、
/// 等宽 Tag 芯片、网址框以及操作按钮。
///
/// 保留原有参数入口；内部构造 [ChannelMediaDetail] 后转交
/// [showChannelMediaDetail]，调用方与 Hero 动效均无需改动。
Future<void> showChannelDetailSheet(
  BuildContext context, {
  required bool isVideo,
  required String authorName,
  required String sourceLabel,
  required String pageUrl,
  String? authorAvatarUrl,
  String? title,
  String? publishedAtText,
  String? savedAtText,
  List<String> tags = const [],
  bool sensitive = false,
  String? ratingBadge,
  Widget? preview,
  bool previewIsPlayer = false,
  Object? imageMotionTag,
  ImageProvider<Object>? imageMotionFrame,
  ImageProvider<Object>? Function()? resolvePopImageFrame,
  Widget Function(Widget frame)? wrapMotionFrame,
  String? footerHint,
  VoidCallback? onOpenFullImage,
  VoidCallback? onPlayVideo,
  ValueChanged<String>? onTapTag,
  Widget? extraActions,
  Widget Function(Widget content)? wrapContent,
  LocalAuthorFollows? localFollows,
}) {
  return showChannelMediaDetail(
    context,
    ChannelMediaDetail(
      isVideo: isVideo,
      authorName: authorName,
      authorAvatarUrl: authorAvatarUrl,
      sourceLabel: sourceLabel,
      pageUrl: pageUrl,
      title: title,
      publishedAtText: publishedAtText,
      savedAtText: savedAtText,
      tags: tags,
      sensitive: sensitive,
      ratingBadge: ratingBadge,
      preview: preview,
      previewIsPlayer: previewIsPlayer,
      motion: imageMotionFrame == null
          ? null
          : ChannelDetailMotionConfig(
              tag: imageMotionTag,
              frame: imageMotionFrame,
              resolvePopFrame: resolvePopImageFrame,
              wrapFrame: wrapMotionFrame,
            ),
      footerHint: footerHint,
      onOpenFullImage: onOpenFullImage,
      onPlayVideo: onPlayVideo,
      onTapTag: onTapTag,
      customActionsWidget: extraActions,
      wrapContent: wrapContent,
      localFollows: localFollows,
    ),
  );
}

/// 以统一数据模型渲染详情弹窗；收藏库与筛选页的新代码走这一入口。
Future<void> showChannelMediaDetail(
  BuildContext context,
  ChannelMediaDetail detail, {
  ValueListenable<ChannelMediaDetail>? detailListenable,
}) {
  final theme = Theme.of(context);
  final cardColor = channelCardColor(theme.brightness);
  final isDark = theme.brightness == Brightness.dark;
  final motion = detail.motion;
  // 横竖屏切换跨 720px 阈值时，保持内联视频播放器与画廊预览不被卸载重建。
  final previewKey = GlobalKey();
  final isCupertino = isCupertinoPlatform(context);
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final motionTag = !isCupertino &&
          !reduceMotion &&
          motion?.frame != null &&
          motion?.tag != null
      ? motion?.tag
      : null;
  final useMotionSheet = !isCupertino &&
      !reduceMotion &&
      (motion != null || detail.useMotionSheet);
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(HakoRadius.sheet)),
  );
  final barrier = Colors.black.withValues(alpha: isDark ? 0.56 : 0.34);

  Widget buildContent(
    BuildContext sheetContext, {
    Widget Function(Widget)? wrapHandle,
  }) {
    final bottomPad = MediaQuery.paddingOf(sheetContext).bottom;
    final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.88;
    final isCupertino = isCupertinoPlatform(sheetContext);
    final wide = MediaQuery.sizeOf(sheetContext).width >= 720;

    Widget renderDetail(
        ChannelMediaDetail detail, DetailTranslation translation) {
      final localAuthor = detail.authorKey != null
          ? stableLocalAuthor(detail.authorKey!)
          : localAuthorFor(
              pageUrl: detail.pageUrl,
              authorName: detail.authorName,
              sourceLabel: detail.sourceLabel,
            );
      final mainActions = detail.actions
          .where((action) => action.role != MediaDetailActionRole.destructive)
          .toList(growable: false);
      final destructiveActions = detail.actions
          .where((action) => action.role == MediaDetailActionRole.destructive)
          .toList(growable: false);
      final activeMotion = detail.motion ?? motion;
      final previewWidget = KeyedSubtree(
        key: previewKey,
        child: Builder(
          builder: (context) {
            final canOpenFullImage =
                !detail.isVideo && detail.onOpenFullImage != null;
            final stageBackdrop = isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF3F5F6);
            Widget mediaBox = ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: detail.isVideo ? null : stageBackdrop,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: canOpenFullImage
                        ? (detail.preview == null ? 120 : 44)
                        : 0,
                    // 图片按可用宽度和原比例完整展示，交给外层滚动；
                    // 视频封面仍沿用固定高度上限。
                    maxHeight: detail.isVideo ? 240 : double.infinity,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(width: double.infinity, child: detail.preview),
                      if (detail.isVideo && !detail.previewIsPlayer)
                        Container(
                          decoration: const BoxDecoration(
                            color: Color(0x73000000),
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(6),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
            if (motionTag != null) {
              mediaBox = Hero(
                tag: motionTag,
                placeholderBuilder: retainChannelHeroFrame,
                createRectTween: (begin, end) =>
                    RectTween(begin: begin, end: end),
                flightShuttleBuilder:
                    (context, animation, direction, fromHero, toHero) {
                  if (direction == HeroFlightDirection.pop &&
                      activeMotion?.allowPopFlight?.call() == false) {
                    return const SizedBox.shrink();
                  }
                  final popFrame = direction == HeroFlightDirection.pop
                      ? activeMotion?.resolvePopFrame?.call()
                      : null;
                  final frame = ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image(
                      image: popFrame ?? activeMotion!.frame!,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  );
                  return activeMotion?.wrapFrame?.call(frame) ?? frame;
                },
                child: mediaBox,
              );
            }
            if (canOpenFullImage) {
              mediaBox = Semantics(
                button: true,
                label: '查看大图',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: detail.onOpenFullImage,
                  child: mediaBox,
                ),
              );
            }
            return mediaBox;
          },
        ),
      );
      final content = SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              (wrapHandle ?? _identityDetailHeader)(Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: double.infinity,
                    child: ChannelSheetHandle(),
                  ),
                  // 顶部固定标识条与关闭按钮，防止长内容滚出视线或顶进状态栏。
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                    child: Row(
                      children: [
                        Text(
                          detail.isVideo ? 'Vid.' : 'Pic.',
                          style: channelMono(
                            sheetContext,
                            size: 12,
                            fontWeight: FontWeight.w700,
                            color: channelAccent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '// ${detail.sourceLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: channelMono(sheetContext, size: 11),
                          ),
                        ),
                        if (detail.sensitive || detail.ratingBadge != null) ...[
                          ChannelPillBadge(label: detail.ratingBadge ?? '敏感'),
                          const SizedBox(width: 4),
                        ],
                        IconButton(
                          tooltip: '关闭',
                          visualDensity: VisualDensity.standard,
                          style: IconButton.styleFrom(
                            backgroundColor: isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : const Color(0xFFF0F2F4),
                            foregroundColor: theme.colorScheme.onSurfaceVariant,
                            splashFactory:
                                isCupertino ? NoSplash.splashFactory : null,
                            padding: const EdgeInsets.all(6),
                            minimumSize: const Size(44, 44),
                          ),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                      ],
                    ),
                  ),
                ],
              )),
              Flexible(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (wide && detail.preview != null)
                      Expanded(
                          child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 10, 20),
                        child: Center(
                            child: SingleChildScrollView(child: previewWidget)),
                      )),
                    Expanded(
                        child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomPad),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!wide && detail.preview != null) ...[
                            previewWidget,
                            const SizedBox(height: 14),
                          ],
                          if (detail.title != null &&
                              detail.title!.isNotEmpty) ...[
                            SelectionArea(
                              child: Text(
                                translation.title ?? detail.title!,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          // 作者与来源元信息卡片
                          Container(
                            width: double.infinity,
                            key: const ValueKey('detail-byline'),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : const Color(0xFFF3F5F6),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: channelCardBorder(theme.brightness),
                                width: HakoSpacing.hairline,
                              ),
                            ),
                            child: _AuthorByline(
                                detail: detail, author: localAuthor),
                          ),
                          if (detail.isVideo && detail.onPlayVideo != null) ...[
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: channelAccent,
                                  foregroundColor:
                                      channelBackground(Brightness.dark),
                                  elevation: 0,
                                  shadowColor: Colors.transparent,
                                  splashFactory: isCupertino
                                      ? NoSplash.splashFactory
                                      : null,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () {
                                  Navigator.of(sheetContext).pop();
                                  detail.onPlayVideo!();
                                },
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('播放'),
                              ),
                            ),
                          ],
                          if (mainActions.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _MediaDetailActionList(actions: mainActions),
                          ],
                          if (detail.savedAtText == null &&
                              detail.customActionsWidget != null) ...[
                            const SizedBox(height: 12),
                            detail.customActionsWidget!,
                          ],
                          if (detail.description?.trim().isNotEmpty ==
                              true) ...[
                            const SizedBox(height: 12),
                            SelectableText(
                                translation.description ?? detail.description!),
                          ],
                          if (translation.controls case final controls?) ...[
                            const SizedBox(height: 12),
                            controls,
                          ],
                          if (detail.tags.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final (index, tag) in detail.tags.indexed)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: detail.onTapTag == null
                                        ? null
                                        : () {
                                            Navigator.of(sheetContext).pop();
                                            detail.onTapTag!(tag);
                                          },
                                    child: ConstrainedBox(
                                      constraints: detail.onTapTag == null
                                          ? const BoxConstraints()
                                          : const BoxConstraints(
                                              minHeight: 44, minWidth: 44),
                                      child: Align(
                                        widthFactor: 1,
                                        heightFactor: 1,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: channelAccent.withValues(
                                              alpha: isDark ? 0.16 : 0.10,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                                HakoRadius.pill),
                                          ),
                                          child: Text(
                                            '#${translation.tags[index]}',
                                            style: channelMono(
                                              sheetContext,
                                              size: detail.onTapTag == null
                                                  ? 11
                                                  : 13,
                                              color: isDark
                                                  ? HakoColors.accentLight
                                                  : _detailAccentOnLight,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          for (final link in [
                            if (detail.pageUrl.isNotEmpty)
                              (origin: false, url: detail.pageUrl),
                            if (detail.originSourceUrl?.trim().isNotEmpty ==
                                    true &&
                                detail.originSourceUrl != detail.pageUrl)
                              (origin: true, url: detail.originSourceUrl!),
                          ]) ...[
                            const SizedBox(height: 12),
                            _DetailLink(
                              key: ValueKey(link),
                              url: link.url,
                              origin: link.origin,
                            ),
                          ],
                          // Saved entries bundle removal with their local actions.
                          // Keep that group below the metadata, away from the image.
                          if (detail.savedAtText != null &&
                              detail.customActionsWidget != null) ...[
                            const SizedBox(height: 12),
                            detail.customActionsWidget!,
                          ],
                          if (destructiveActions.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _MediaDetailActionList(actions: destructiveActions),
                          ],
                          if (detail.footerHint != null &&
                              detail.footerHint!.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              detail.footerHint!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    )),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      return detail.wrapContent?.call(content) ?? content;
    }

    Widget buildFor(ChannelMediaDetail detail) => DetailTranslationScope(
          workId: detail.pageUrl,
          title: detail.rawTitle ?? detail.title,
          description: detail.description,
          tags: detail.tags,
          builder: (_, translation) => renderDetail(detail, translation),
        );

    if (detailListenable == null) {
      return buildFor(detail);
    }
    return ValueListenableBuilder<ChannelMediaDetail>(
      valueListenable: detailListenable,
      builder: (_, currentDetail, __) => buildFor(currentDetail),
    );
  }

  if (useMotionSheet) {
    return showChannelImageMotionSheet(
      context,
      color: cardColor,
      barrier: barrier,
      shape: shape,
      builder: (context, wrapHandle) =>
          buildContent(context, wrapHandle: wrapHandle),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    constraints: MediaQuery.sizeOf(context).width >= 720
        ? const BoxConstraints(maxWidth: 860)
        : null,
    useSafeArea: true,
    backgroundColor: cardColor,
    elevation: 0,
    barrierColor: barrier,
    clipBehavior: Clip.antiAlias,
    showDragHandle: false,
    shape: shape,
    sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
    builder: buildContent,
  );
}

Widget _identityDetailHeader(Widget header) => header;

// Small text on a tinted light pill needs more contrast than the accent fill.
final _detailAccentOnLight = Color.lerp(
  HakoColors.accentDark,
  channelBackground(Brightness.dark),
  0.32,
)!;

class _DetailLink extends StatefulWidget {
  const _DetailLink({super.key, required this.url, required this.origin});

  final String url;
  final bool origin;

  @override
  State<_DetailLink> createState() => _DetailLinkState();
}

class _DetailLinkState extends State<_DetailLink> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final host = Uri.tryParse(widget.url)?.host ?? '';
    final collapsible = widget.url.length > 38 && host.isNotEmpty;
    final style = channelMono(context, size: 11);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.origin && !collapsible) ...[
          Text('原出处', style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
        ],
        Material(
          color: dark
              ? Colors.white.withValues(alpha: 0.04)
              : const Color(0xFFF6F7F8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: channelCardBorder(theme.brightness)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (collapsible)
                Semantics(
                  button: true,
                  expanded: _expanded,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.origin ? '原出处' : '作品链接',
                                style: theme.textTheme.labelMedium,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: Text(host,
                                  style: style,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                            const SizedBox(width: 6),
                            Text(_expanded ? '收起' : '展开',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: dark
                                      ? HakoColors.accentLight
                                      : _detailAccentOnLight,
                                )),
                            Icon(
                                _expanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (!collapsible || _expanded)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: SelectableText(widget.url, style: style),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 按动作角色渲染统一动作区：primary 实心强调、secondary 轻量、destructive 危险色。
class _MediaDetailActionList extends StatelessWidget {
  const _MediaDetailActionList({required this.actions});

  final List<MediaDetailAction> actions;

  @override
  Widget build(BuildContext context) {
    final isCupertino = isCupertinoPlatform(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: switch (actions[i].role) {
              MediaDetailActionRole.primary => FilledButton.icon(
                  key: ValueKey('media-detail-action-${actions[i].id}'),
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
                  onPressed: actions[i].onPressed,
                  icon: actions[i].icon == null
                      ? const SizedBox.shrink()
                      : Icon(actions[i].icon, size: 18),
                  label: Text(actions[i].label),
                ),
              MediaDetailActionRole.secondary => OutlinedButton.icon(
                  key: ValueKey('media-detail-action-${actions[i].id}'),
                  style: channelSecondaryButtonStyle(context, accent: true),
                  onPressed: actions[i].onPressed,
                  icon: Icon(actions[i].icon ?? Icons.chevron_right, size: 18),
                  label: Text(actions[i].label),
                ),
              MediaDetailActionRole.destructive => OutlinedButton.icon(
                  key: ValueKey('media-detail-action-${actions[i].id}'),
                  style:
                      channelSecondaryButtonStyle(context, destructive: true),
                  onPressed: actions[i].onPressed,
                  icon: Icon(actions[i].icon ?? Icons.delete_outline, size: 18),
                  label: Text(actions[i].label),
                ),
            },
          ),
        ],
      ],
    );
  }
}

class _AuthorByline extends StatelessWidget {
  const _AuthorByline({required this.detail, required this.author});

  final ChannelMediaDetail detail;
  final LocalAuthor? author;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = detail.publishedAtText?.trim();
    final open = detail.onOpenAuthor;
    final identity = Row(children: [
      if (detail.authorName.trim().isNotEmpty &&
          detail.authorAvatarUrl?.trim().isNotEmpty == true)
        ChannelAvatar.byline(url: detail.authorAvatarUrl!, size: 36, gap: 10),
      Expanded(
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (detail.authorName.trim().isNotEmpty) ...[
            Text(
                detail.isCircle
                    ? '社团 · ${detail.authorName}'
                    : detail.authorName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
          ],
          Text(
              date == null || date.isEmpty
                  ? detail.sourceLabel
                  : '${detail.sourceLabel} · $date',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          if (detail.authorStatus case final status?) status,
          if (detail.savedAtText != null) ...[
            const SizedBox(height: 2),
            Text('保存于：${detail.savedAtText}',
                style: channelMono(context, size: 11)),
          ],
        ],
      )),
      if (open != null) const Icon(Icons.chevron_right, size: 18),
    ]);
    final info = open == null
        ? SelectionArea(child: identity)
        : Semantics(
            button: true,
            label: '查看作者作品',
            child: InkWell(
              key: const ValueKey('detail-open-author'),
              onTap: open,
              splashFactory:
                  isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
              child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: identity),
            ));
    if (author == null) return info;
    final mark = _LocalFollowButton(
      key: ValueKey(author),
      author: author!,
      stable: detail.authorKey != null,
      store: detail.localFollows ?? LocalAuthorFollows.shared,
    );
    return LayoutBuilder(builder: (context, constraints) {
      if (detail.authorKey != null &&
          (constraints.maxWidth < 280 ||
              MediaQuery.textScalerOf(context).scale(14) > 18)) {
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [info, mark]);
      }
      return Row(
          children: [Expanded(child: info), const SizedBox(width: 6), mark]);
    });
  }
}

class _LocalFollowButton extends StatefulWidget {
  const _LocalFollowButton(
      {super.key,
      required this.author,
      required this.store,
      required this.stable});

  final bool stable;

  final LocalAuthor author;
  final LocalAuthorFollows store;

  @override
  State<_LocalFollowButton> createState() => _LocalFollowButtonState();
}

class _LocalFollowButtonState extends State<_LocalFollowButton> {
  bool _following = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.store.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _following = await widget.store.contains(widget.author);
    } on Exception {
      // Keep the button usable to retry a transient local filesystem problem.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle() async {
    final next = !_following;
    setState(() => _loading = true);
    try {
      await widget.store.setFollowing(widget.author, next);
      if (mounted) setState(() => _following = next);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('本地关注更新失败，请重试。')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.stable ? 124 : 94),
        child: Tooltip(
          message: _following ? '取消本地标记' : '仅在本机标记',
          child: SizedBox(
            height: 44,
            child: TextButton(
              key: const ValueKey('detail-follow-target'),
              onPressed: _loading ? null : _toggle,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(62, 44),
                foregroundColor: Theme.of(context).brightness == Brightness.dark
                    ? HakoColors.accentLight
                    : _detailAccentOnLight,
                splashFactory: isCupertinoPlatform(context)
                    ? NoSplash.splashFactory
                    : null,
              ),
              child: Container(
                key: const ValueKey('detail-follow-pill'),
                height: 32,
                constraints: const BoxConstraints(minWidth: 62),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: ShapeDecoration(
                    color: channelAccent.withValues(
                        alpha: _following ? 0.06 : 0.14),
                    shape: StadiumBorder(
                        side: BorderSide(
                            color: channelAccent.withValues(alpha: 0.38),
                            width: HakoSpacing.hairline))),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: widget.stable
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(_following ? Icons.check : Icons.add, size: 16),
                          const SizedBox(width: 3),
                          Text(_following ? '已标记' : '本地标记'),
                        ])
                      : Text(_following ? '已关注' : '关注'),
                ),
              ),
            ),
          ),
        ),
      );
}
