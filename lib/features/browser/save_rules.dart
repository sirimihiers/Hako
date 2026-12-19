import '../discover/data/content_rules.dart';
import '../video/video_link.dart';
import 'page_scan.dart';

/// 宽和高都小于这个值的图片视为图标或头像，不列为候选。
const minImageSide = 200;

/// 保存判断结果：要么可以保存（列出候选图片与视频），要么不能保存（给出原因）。
sealed class SaveDecision {
  const SaveDecision();
}

class SaveAllowed extends SaveDecision {
  const SaveAllowed(this.candidates, {this.videos = const []});

  final List<ImageCandidate> candidates;
  final List<VideoCandidate> videos;
}

class SaveBlocked extends SaveDecision {
  const SaveBlocked(this.reason);

  /// 显示给 yuu 看的原因。
  final String reason;
}

/// 检查网页是否允许保存，供扫描界面与下载器共同执行。
SaveBlocked? pageSaveRestriction(
  PageScan scan, {
  CustomBlockedTagsStore? customBlockedTagsStore,
}) {
  if (isStreamingOnlySite(scan.pageUrl)) {
    return const SaveBlocked(streamingOnlyMessage);
  }
  if (!scan.tags.any((tag) => tag.trim().isNotEmpty)) {
    return const SaveBlocked('读不到这个页面的标签，无法检查黑名单，所以不能保存。');
  }
  if (scan.tags.any(ContentRules.isBlockedTag) ||
      (customBlockedTagsStore != null &&
          scan.tags.any(customBlockedTagsStore.blocksTag))) {
    return const SaveBlocked('这个页面的标签命中了黑名单，不能保存。');
  }
  if (customBlockedTagsStore?.loaded == false) {
    return const SaveBlocked('正在加载屏蔽标签，请稍后重试。');
  }
  return null;
}

/// 按网页规则筛选可保存的图片和视频。
SaveDecision decideSave(
  PageScan scan, {
  CustomBlockedTagsStore? customBlockedTagsStore,
}) {
  final restriction = pageSaveRestriction(
    scan,
    customBlockedTagsStore: customBlockedTagsStore,
  );
  if (restriction != null) return restriction;
  final candidates = scan.images
      .where(
          (image) => !isStreamingOnlySite(image.url) && _isLargeEnough(image))
      .toList();
  final videos =
      scan.videos.where((video) => !isStreamingOnlySite(video.url)).toList();
  if (candidates.isEmpty && videos.isEmpty) {
    return const SaveBlocked('页面上没有找到足够大的图片或可保存的视频。');
  }
  return SaveAllowed(candidates, videos: videos);
}

bool _isLargeEnough(ImageCandidate image) {
  final width = image.width;
  final height = image.height;
  if (width == null || height == null) return true;
  return width >= minImageSide || height >= minImageSide;
}
