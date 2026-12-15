import 'package:material_ui/material_ui.dart';

import '../local_media_exporter.dart';

/// A collection entry lives inside Hako; export writes a separate system file.
abstract final class MediaActionCopy {
  static const collectImage = '收藏图片';
  static const collectVideo = '收藏视频';
  static const collecting = '收藏中…';
  static const collected = '已收藏';
  static const addedToLibrary = '已加入收藏库。';

  /// Native and HTTP exception text can include URLs, credentials or paths.
  /// Only exact, known user-actionable conditions cross the UI boundary.
  static String exportFailure(Object failure) {
    if (failure is LocalMediaExportException) {
      switch (failure.message) {
        case '没有相册写入权限':
          return '导出失败：没有相册写入权限';
        case '磁盘空间不足':
          return '导出失败：磁盘空间不足';
        case '本地文件不存在，无法导出。':
          return '本地文件不存在，无法导出。';
        case '图片超过 40 MB，已取消导出。':
          return '图片超过 40 MB，已取消导出。';
        case '当前平台暂不支持相册导出。':
          return '当前平台暂不支持相册导出。';
        case '无法定位系统下载目录。':
          return '无法定位系统下载目录。';
      }
    }
    return '导出失败，请重试。';
  }

  static String exportLabel(BuildContext context) =>
      switch (Theme.of(context).platform) {
        TargetPlatform.android || TargetPlatform.iOS => '保存到相册',
        _ => '导出到本地',
      };
}
