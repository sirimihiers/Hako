/// 保存视频失败。[message] 是直接显示给 yuu 看的原因。
class VideoDownloadException implements Exception {
  const VideoDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 下载被取消。不算失败，界面上不提示错误。
class VideoDownloadCancelled implements Exception {
  const VideoDownloadCancelled();

  @override
  String toString() => '已取消保存。';
}

/// 用来取消正在进行的下载。下载器每收到一块数据都会检查一次。
class VideoDownloadCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;
}
