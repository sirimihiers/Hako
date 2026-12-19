import 'package:material_ui/material_ui.dart';

import 'local_author_follows.dart';

/// 详情动作的语气：主操作、次级操作与危险操作。
enum MediaDetailActionRole { primary, secondary, destructive }

/// 详情弹窗底部的一枚动作按钮。
///
/// [id] 只用于稳定的测试/埋点键；[onPressed] 为 `null` 时按钮禁用。
class MediaDetailAction {
  const MediaDetailAction({
    required this.id,
    required this.label,
    required this.onPressed,
    this.icon,
    this.role = MediaDetailActionRole.secondary,
  });

  final String id;
  final String label;
  final IconData? icon;
  final MediaDetailActionRole role;
  final VoidCallback? onPressed;
}

/// 图片展开/回落的共享元素动效配置；为 `null` 时按普通弹窗展示。
class ChannelDetailMotionConfig {
  const ChannelDetailMotionConfig({
    this.tag,
    this.frame,
    this.resolvePopFrame,
    this.allowPopFlight,
    this.wrapFrame,
  });

  /// `Hero` 标签，通常来自列表卡片的缩略图。
  final Object? tag;

  /// 飞行前默认帧，通常是网格里的缩略图。
  final ImageProvider<Object>? frame;

  /// 回落时尽量换成详情里已经解码的高清帧。
  final ImageProvider<Object>? Function()? resolvePopFrame;

  /// 详情状态不再代表静态封面时，阻止旧封面遮挡退场。
  final bool Function()? allowPopFlight;

  /// 包裹飞行帧，用于叠加访问守卫等装饰。
  final Widget Function(Widget frame)? wrapFrame;
}

/// 统一媒体详情描述：图片/视频通用的一段元信息与操作集合。
///
/// 仅描述展示数据，不依赖任何功能模块；收藏库、筛选页与发现页分别构造后
/// 交给 `showChannelMediaDetail` 渲染。
class ChannelMediaDetail {
  const ChannelMediaDetail({
    required this.isVideo,
    required this.authorName,
    required this.sourceLabel,
    required this.pageUrl,
    this.authorAvatarUrl,
    this.isCircle = false,
    this.originSourceUrl,
    this.title,
    this.rawTitle,
    this.description,
    this.authorKey,
    this.onOpenAuthor,
    this.authorStatus,
    this.publishedAtText,
    this.savedAtText,
    this.tags = const [],
    this.sensitive = false,
    this.ratingBadge,
    this.preview,
    this.previewIsPlayer = false,
    this.motion,
    this.useMotionSheet = false,
    this.footerHint,
    this.onOpenFullImage,
    this.onPlayVideo,
    this.onTapTag,
    this.actions = const [],
    this.customActionsWidget,
    this.wrapContent,
    this.localFollows,
  });

  final bool isVideo;
  final String authorName;
  final bool isCircle;
  final String? authorAvatarUrl;
  final String sourceLabel;
  final String pageUrl;

  /// 独立展示的外部原作地址，不作为作品页或媒体请求地址。
  final String? originSourceUrl;
  final String? title;
  final String? rawTitle;
  final String? description;

  /// 适配器确认的稳定标识。站内关系由页面按需加载，与本地标记独立。
  final String? authorKey;
  final VoidCallback? onOpenAuthor;
  final Widget? authorStatus;

  /// 已核验的源站发布日期文案，通常为 `YYYY-MM-DD`。
  final String? publishedAtText;
  final String? savedAtText;
  final List<String> tags;
  final bool sensitive;
  final String? ratingBadge;

  /// 顶部预览：图片、视频封面或内联播放器。
  final Widget? preview;

  /// [preview] 是否已经是可播放的内联播放器（不再叠加播放角标）。
  final bool previewIsPlayer;

  /// 仅图片详情生效的共享元素动效。
  final ChannelDetailMotionConfig? motion;

  /// 瀑布流入口在没有已解码帧时仍使用统一淡入详情容器。
  final bool useMotionSheet;

  final String? footerHint;
  final VoidCallback? onOpenFullImage;
  final VoidCallback? onPlayVideo;
  final ValueChanged<String>? onTapTag;

  /// 由数据模型描述的动作按钮，按顺序渲染在主操作区。
  final List<MediaDetailAction> actions;

  /// 自定义动作区（历史调用方保留完全自由布局）。
  final Widget? customActionsWidget;

  /// 包裹整个详情内容，用于访问守卫。
  final Widget Function(Widget content)? wrapContent;

  /// 作者行右侧的本地关注按钮数据源。
  final LocalAuthorFollows? localFollows;
}
