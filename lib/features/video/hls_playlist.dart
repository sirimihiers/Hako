import 'video_download_exception.dart';

/// HLS 播放列表。保存视频只需要两种：主列表（挑一档画质）和媒体列表（分片清单）。
sealed class HlsPlaylist {
  const HlsPlaylist();
}

class HlsVariant {
  const HlsVariant(
      {required this.url, required this.bandwidth, this.width, this.height});

  final int? width;
  final int? height;

  final Uri url;

  /// 带宽，越大画质越高。列表里没写时记为 0。
  final int bandwidth;
}

class HlsMasterPlaylist extends HlsPlaylist {
  const HlsMasterPlaylist(this.variants);

  final List<HlsVariant> variants;

  /// 画质最高的一档（带宽最大；一样大时取列表里靠前的）。
  HlsVariant get best {
    var best = variants.first;
    for (final variant in variants) {
      if (variant.bandwidth > best.bandwidth) best = variant;
    }
    return best;
  }
}

class HlsMediaPlaylist extends HlsPlaylist {
  const HlsMediaPlaylist(this.segments);

  /// 按播放顺序排列的分片地址，已经按列表地址补全。
  final List<Uri> segments;
}

/// 解析 HLS 播放列表文本，[baseUrl] 是这份列表自己的地址，用来补全相对地址。
///
/// 只支持能直接拼接成一个文件的点播列表：普通分片、没有加密、不按字节范围切分、
/// 音频没有拆成单独的轨道。遇到别的情况抛 [VideoDownloadException]，说明原因，
/// 不会悄悄跳过，否则存下来的视频会缺内容。
HlsPlaylist parseHlsPlaylist(String text, Uri baseUrl) {
  final lines = [
    for (final line in text.split(RegExp(r'\r?\n')))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty || lines.first != '#EXTM3U') {
    throw const VideoDownloadException(
      '这不是有效的 HLS 播放列表。',
      reason: VideoDownloadFailureReason.formatChanged,
    );
  }
  if (lines.any((line) =>
      line.startsWith('#EXT-X-SESSION-KEY:') ||
      (line.startsWith('#EXT-X-KEY:') && line != '#EXT-X-KEY:METHOD=NONE'))) {
    throw const VideoDownloadException(
      '这个视频是加密的，暂不支持保存。',
      reason: VideoDownloadFailureReason.formatChanged,
    );
  }
  if (lines.any((line) => line.startsWith('#EXT-X-STREAM-INF'))) {
    return _parseMaster(lines, baseUrl);
  }
  if (lines.any((line) => line.startsWith('#EXTINF'))) {
    return _parseMedia(lines, baseUrl);
  }
  throw const VideoDownloadException(
    '这不是有效的 HLS 播放列表。',
    reason: VideoDownloadFailureReason.formatChanged,
  );
}

final _resolution =
    RegExp(r'[:,]RESOLUTION=([1-9]\d{0,4})x([1-9]\d{0,4})(?:,|$)');
final _bandwidth = RegExp(r'[:,]BANDWIDTH=(\d+)');

HlsMasterPlaylist _parseMaster(List<String> lines, Uri baseUrl) {
  final variants = <HlsVariant>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('#EXT-X-MEDIA:') &&
        line.contains('TYPE=AUDIO') &&
        line.contains('URI=')) {
      throw const VideoDownloadException(
        '这个视频的音频是单独的轨道，暂不支持保存。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    if (i + 1 >= lines.length || lines[i + 1].startsWith('#')) {
      throw const VideoDownloadException(
        'HLS 播放列表格式不对：缺少画质的地址。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
    final bandwidth = _bandwidth.firstMatch(line)?.group(1);
    final resolution = _resolution.firstMatch(line);
    variants.add(
      HlsVariant(
        url: baseUrl.resolve(lines[i + 1]),
        width: int.tryParse(resolution?.group(1) ?? ''),
        height: int.tryParse(resolution?.group(2) ?? ''),
        bandwidth: int.tryParse(bandwidth ?? '') ?? 0,
      ),
    );
  }
  if (variants.isEmpty) {
    throw const VideoDownloadException(
      'HLS 播放列表里没有可用的画质。',
      reason: VideoDownloadFailureReason.formatChanged,
    );
  }
  return HlsMasterPlaylist(variants);
}

HlsMediaPlaylist _parseMedia(List<String> lines, Uri baseUrl) {
  final segments = <Uri>[];
  var ended = false;
  for (final line in lines) {
    if (line.startsWith('#EXT-X-MAP:')) {
      throw const VideoDownloadException(
        '这个视频是分段 mp4 格式，暂不支持保存。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
    if (line.startsWith('#EXT-X-BYTERANGE:')) {
      throw const VideoDownloadException(
        '这个视频的分片按字节范围切分，暂不支持保存。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
    if (line == '#EXT-X-ENDLIST') ended = true;
    if (!line.startsWith('#')) segments.add(baseUrl.resolve(line));
  }
  if (!ended) {
    throw const VideoDownloadException(
      '这是直播流，不能保存。',
      reason: VideoDownloadFailureReason.formatChanged,
    );
  }
  if (segments.isEmpty) {
    throw const VideoDownloadException(
      'HLS 播放列表里没有视频分片。',
      reason: VideoDownloadFailureReason.formatChanged,
    );
  }
  return HlsMediaPlaylist(segments);
}
