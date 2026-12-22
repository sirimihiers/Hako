import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_motion.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../design_system/tokens/hako_radius.dart';
import '../../design_system/tokens/hako_spacing.dart';
import '../../design_system/primitives/hako_pill.dart';
import '../../features/discover/data/content_rules.dart';
import 'channel_avatar.dart';
import 'channel_detail_motion.dart';
import 'media_card_data.dart';
import 'media_source_badge.dart';

/// 图片显示宽高比：太扁或太长按边界截取，避免单张卡片占满整屏。
double clampChannelAspectRatio(double aspectRatio) =>
    aspectRatio.clamp(0.62, 1.55);

/// 频道风格通用卡片：
/// 顶部 `Pic.` / `Vid.` 等宽白条 -> 媒体图（左上角浮头像+作者名、底边柔和羽化到卡片底色）
/// -> 标题/标签摘录 -> 底部青绿来源状态栏。
class ChannelMediaCard extends StatefulWidget {
  const ChannelMediaCard({
    super.key,
    required this.isVideo,
    required this.aspectRatio,
    required this.media,
    required this.authorName,
    required this.sourceLabel,
    required this.onTap,
    this.authorAvatarUrl,
    this.title,
    this.metaRight,
    this.sensitive = false,
    this.badgeLabel,
    this.blurred = false,
    this.revealed,
    this.itemIdentity,
    this.accentFooter = false,
    this.showVideoPlayBadge = false,
    this.motionTag,
    this.onTapWithBlurredMedia,
  });

  /// Preferred entry point for feature adapters. The legacy constructor
  /// remains available for callers that supply their presentation inline.
  ChannelMediaCard.fromData({
    Key? key,
    required MediaCardData data,
    required Widget media,
    required VoidCallback onTap,
    bool? revealed,
    Object? itemIdentity,
    bool showVideoPlayBadge = false,
    Object? motionTag,
    ValueChanged<bool>? onTapWithBlurredMedia,
  }) : this(
          key: key,
          isVideo: data.isVideo,
          aspectRatio: data.aspectRatio,
          media: media,
          authorName: data.authorName,
          sourceLabel: data.sourceLabel,
          onTap: onTap,
          authorAvatarUrl: data.authorAvatarUrl,
          title: data.title,
          metaRight: data.metaRight,
          sensitive: data.sensitive,
          badgeLabel: data.badgeLabel,
          blurred: data.blurred,
          revealed: revealed,
          itemIdentity: itemIdentity,
          accentFooter: data.accentFooter,
          showVideoPlayBadge: showVideoPlayBadge,
          motionTag: motionTag,
          onTapWithBlurredMedia: onTapWithBlurredMedia,
        );

  final bool isVideo;
  final double aspectRatio;
  final Widget media;
  final String authorName;
  final String? authorAvatarUrl;
  final String sourceLabel;
  final String? title;
  final String? metaRight;
  final bool sensitive;
  final String? badgeLabel;
  final bool blurred;

  /// 独立于全局模糊开关的用户主动揭开状态；传入后绝不从旧 `blurred` 推断授权。
  final bool? revealed;

  /// 作品身份标识；同位置切换不同作品时立即取消旧作品的揭开动画并复位模糊状态。
  final Object? itemIdentity;
  final bool accentFooter;
  final bool showVideoPlayBadge;
  final Object? motionTag;
  final VoidCallback onTap;
  final ValueChanged<bool>? onTapWithBlurredMedia;

  @override
  State<ChannelMediaCard> createState() => _ChannelMediaCardState();
}

class _ChannelMediaCardState extends State<ChannelMediaCard>
    with SingleTickerProviderStateMixin {
  static const double _blurSigma = 16;

  late bool _builtWhileBlurDisabled;
  bool _lastBlurred = false;
  bool _revealActive = false;
  bool _reduceMotion = false;
  late final AnimationController _revealController;

  @override
  void initState() {
    super.initState();
    _builtWhileBlurDisabled = !sensitiveBlurEnabled.value;
    _lastBlurred = _effectiveBlurred;
    _revealController = AnimationController(
      vsync: this,
      duration: HakoMotion.standard,
    )
      ..addListener(_onRevealTick)
      ..addStatusListener(_onRevealStatus);
    sensitiveBlurEnabled.addListener(_onBlurSettingChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(covariant ChannelMediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final identityChanged = oldWidget.itemIdentity != widget.itemIdentity;
    if (identityChanged) {
      _revealController.stop();
      _revealActive = false;
      _builtWhileBlurDisabled = !sensitiveBlurEnabled.value;
      _lastBlurred = _effectiveBlurred;
      return;
    }
    if (widget.revealed == null) {
      if (!sensitiveBlurEnabled.value) {
        _builtWhileBlurDisabled = true;
      } else if (oldWidget.blurred != widget.blurred) {
        _builtWhileBlurDisabled = false;
      }
    }
    _syncBlurState(rebuild: false, fromGlobalToggle: false);
  }

  @override
  void dispose() {
    sensitiveBlurEnabled.removeListener(_onBlurSettingChanged);
    _revealController.dispose();
    super.dispose();
  }

  bool get _isSensitiveCard =>
      widget.blurred ||
      widget.sensitive ||
      widget.badgeLabel == '敏感' ||
      widget.badgeLabel == 'NSFW';

  bool get _effectiveBlurred {
    final blurEnabled = sensitiveBlurEnabled.value;
    if (!blurEnabled) return false;
    final explicitRevealed = widget.revealed;
    if (explicitRevealed != null) {
      return _isSensitiveCard && !explicitRevealed;
    }
    return widget.blurred || (_builtWhileBlurDisabled && _isSensitiveCard);
  }

  void _onBlurSettingChanged() =>
      _syncBlurState(rebuild: true, fromGlobalToggle: true);

  void _onRevealTick() {
    if (mounted) setState(() {});
  }

  void _onRevealStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _revealActive) {
      if (mounted) {
        setState(() => _revealActive = false);
      } else {
        _revealActive = false;
      }
    }
  }

  void _syncBlurState({
    bool rebuild = true,
    required bool fromGlobalToggle,
  }) {
    final next = _effectiveBlurred;
    if (next == _lastBlurred) return;
    final wasBlurred = _lastBlurred;
    _lastBlurred = next;
    if (wasBlurred && !next) {
      if (!fromGlobalToggle) HakoMotion.lightImpact();
      if (_reduceMotion || fromGlobalToggle) {
        _revealController.stop();
        _revealActive = false;
      } else {
        _revealActive = true;
        _revealController.forward(from: 0);
      }
    } else if (next) {
      _revealController.stop();
      _revealActive = false;
    }
    if (rebuild && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardColor = channelCardColor(theme.brightness);
    final borderColor = channelCardBorder(theme.brightness);
    final isDark = theme.brightness == Brightness.dark;

    final effectiveBlurred = _effectiveBlurred;
    Widget renderedMedia = widget.media;
    if (effectiveBlurred) {
      renderedMedia = ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: _blurSigma,
            sigmaY: _blurSigma,
          ),
          child: ExcludeSemantics(
            child: IgnorePointer(child: renderedMedia),
          ),
        ),
      );
    } else if (_revealActive) {
      final revealed = HakoMotion.enterCurve.transform(_revealController.value);
      final sigma = _blurSigma * (1 - revealed);
      renderedMedia = Stack(
        fit: StackFit.expand,
        children: [
          renderedMedia,
          if (sigma > 0.01)
            ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: const SizedBox.expand(),
              ),
            ),
        ],
      );
    }
    if (widget.motionTag != null && !effectiveBlurred) {
      renderedMedia = Hero(
        tag: widget.motionTag!,
        placeholderBuilder: retainChannelHeroFrame,
        createRectTween: (begin, end) => RectTween(begin: begin, end: end),
        child: renderedMedia,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(HakoRadius.mediaCard),
        border: Border.all(color: borderColor, width: HakoSpacing.hairline),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(HakoRadius.mediaCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            final onTapWithBlurredMedia = widget.onTapWithBlurredMedia;
            if (onTapWithBlurredMedia == null) {
              widget.onTap();
            } else {
              onTapWithBlurredMedia(effectiveBlurred);
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部等宽频道标头
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                child: Row(
                  children: [
                    Text(
                      widget.isVideo ? 'Vid.' : 'Pic.',
                      style: channelMono(
                        context,
                        size: 11,
                        color: theme.colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.75),
                      ),
                    ),
                    // 保留类型字号，仅在窄卡片上按需收小日期、页数或时长。
                    if (widget.metaRight != null &&
                        widget.metaRight!.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(
                            widget.metaRight!,
                            style: channelMono(
                              context,
                              size: 10,
                              color: theme.colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // 媒体区：左上浮头像与作者名、底边羽化衔接卡片白底
              AspectRatio(
                aspectRatio: clampChannelAspectRatio(widget.aspectRatio),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    renderedMedia,
                    // 顶部暗角护字，保证左上角头像和白色作者名清晰可读
                    if (widget.authorName.trim().isNotEmpty)
                      const Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 58,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x99000000),
                                  Color(0x00000000),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    // 底部平滑羽化到卡片底色
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 36,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                cardColor.withValues(alpha: 0.0),
                                cardColor.withValues(alpha: 0.75),
                                cardColor,
                              ],
                              stops: const [0.0, 0.72, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 左上角作者头像与代号
                    if (widget.authorName.trim().isNotEmpty)
                      Positioned(
                        left: 10,
                        right: (widget.sensitive || widget.badgeLabel != null)
                            ? 62
                            : 10,
                        top: 9,
                        child: Row(
                          children: [
                            if (widget.authorAvatarUrl?.trim().isNotEmpty ==
                                true)
                              ChannelAvatar.byline(
                                url: widget.authorAvatarUrl!,
                                size: 26,
                                gap: 7,
                                bordered: true,
                              ),
                            Expanded(
                              child: Text(
                                widget.authorName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  shadows: [
                                    Shadow(
                                      color: Color(0x99000000),
                                      blurRadius: 6,
                                      offset: Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    // 右上角敏感 / NSFW 标签（不受模糊开关关闭影响）
                    if (widget.badgeLabel != null || widget.sensitive)
                      Positioned(
                        right: 8,
                        top: 9,
                        child: ChannelPillBadge(
                          label: widget.badgeLabel ?? '敏感',
                          highlight: widget.badgeLabel == 'NSFW',
                        ),
                      ),
                    // 右下角视频播放图标
                    if (widget.isVideo && widget.showVideoPlayBadge)
                      Positioned(
                        right: 8,
                        bottom: 12,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Color(0x66000000),
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(2),
                          child: const Icon(
                            Icons.play_circle_fill,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // 标题 / 正文 + 底部状态栏
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.title != null && widget.title!.isNotEmpty) ...[
                      Text(
                        widget.title!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        MediaSourceBadge(
                          color: widget.accentFooter
                              ? HakoColors.accentText(theme.brightness)
                              : null,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '${widget.sourceLabel}.',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: channelMono(
                              context,
                              size: 11,
                              fontWeight: FontWeight.w600,
                              color: widget.accentFooter
                                  ? HakoColors.accentText(theme.brightness)
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
