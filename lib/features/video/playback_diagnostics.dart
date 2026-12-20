import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../discover/data/feed_diagnostic_log.dart';
import '../discover/data/hanime_feed_failure.dart';
import '../discover/model/feed_item.dart';

enum PlaybackStage {
  details('作品详情'),
  media('媒体流'),
  frame('首帧');

  const PlaybackStage(this.label);
  final String label;
}

/// Only keep a status code reported as HTTP by the player. A URL, filename
/// or decoder error containing the digits 403 is not evidence of a refusal.
final _httpFailure = RegExp(
  r'(?:^|\s)HTTP(?:/\d(?:\.\d)?| (?:error|status(?: code)?|response code))?[: ]+(403|429)\b',
  caseSensitive: false,
);

class PlaybackDiagnostics {
  PlaybackDiagnostics(this.source, this.stage);
  final SourceId source;
  PlaybackStage stage;
  final _clock = Stopwatch()..start();
  int? _mediaStatus;

  void _inspect(String text) {
    final code = _httpFailure.firstMatch(text)?.group(1);
    if (code != null) _mediaStatus = int.parse(code);
  }

  final _listeners = <StreamSubscription<dynamic>>[];

  void observe(Player player) {
    _listeners.add(player.stream.error.listen(_inspect));
    _listeners.add(player.stream.log.listen((log) => _inspect(log.text)));
  }

  void close() {
    for (final sub in _listeners) {
      unawaited(sub.cancel());
    }
    _listeners.clear();
  }

  PlaybackIssue failure(Object? error, {bool missingStream = false}) {
    close();
    final detail = error is HanimeFeedFailure ? error.atDetails() : null;
    final verificationRequired = detail != null &&
        detail.hanimeKind == HanimeFeedFailureKind.verificationRequired;
    if (stage != PlaybackStage.details && error != null) {
      _inspect(error.toString());
    }
    final mediaDenied = _mediaStatus == 403;
    final rateLimited = _mediaStatus == 429 ||
        detail?.hanimeKind == HanimeFeedFailureKind.rateLimited;
    final detailDenied = detail != null &&
        (verificationRequired ||
            detail.hanimeKind == HanimeFeedFailureKind.accessDenied);
    final denied = mediaDenied || detailDenied;
    final timedOut = error is TimeoutException ||
        detail?.hanimeKind == HanimeFeedFailureKind.timeout;
    final status = verificationRequired
        ? '站点要求手动验证'
        : rateLimited
            ? '请求过于频繁'
            : mediaDenied
                ? '媒体流访问被拒'
                : detail != null
                    ? FeedDiagnosticLog.failureLabel(detail)
                    : missingStream
                        ? '未取得可播放地址'
                        : timedOut && stage == PlaybackStage.frame
                            ? '等待首帧超时'
                            : timedOut
                                ? '连接超时'
                                : '暂未起播';
    FeedDiagnosticLog.shared.add(FeedDiagnosticEntry(
      time: DateTime.now(),
      sourceLabel: source.label,
      operation:
          '播放 · ${_mediaStatus != null ? PlaybackStage.media.label : stage.label}',
      statusLabel: status,
      elapsedMs: _clock.elapsedMilliseconds,
      httpStatus: _mediaStatus ?? detail?.httpStatus,
      isFailure: true,
    ));
    if (verificationRequired) {
      return const PlaybackIssue(
        '站点需要你手动完成验证',
        denied: true,
        timedOut: false,
        verificationRequired: true,
      );
    }
    return PlaybackIssue(
      detail?.displayMessage ??
          (rateLimited
              ? '请求过于频繁，请稍后重试。'
              : mediaDenied
                  ? '媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。'
                  : missingStream
                      ? '无法解析视频地址。'
                      : timedOut && stage == PlaybackStage.details
                          ? '作品详情读取超时，请重试。'
                          : timedOut && stage == PlaybackStage.media
                              ? '媒体流连接超时，请重试。'
                              : timedOut && stage == PlaybackStage.frame
                                  ? '等待首帧超时，视频暂未起播。'
                                  : '视频暂未起播，请重试。'),
      rateLimited: rateLimited,
      denied: denied,
      timedOut: timedOut,
    );
  }
}

class PlaybackIssue {
  const PlaybackIssue(
    this.message, {
    required this.denied,
    required this.timedOut,
    this.verificationRequired = false,
    this.rateLimited = false,
  });
  final String message;
  final bool denied;
  final bool timedOut;
  final bool verificationRequired;
  final bool rateLimited;
}

class PlaybackAccessRevokedException implements Exception {
  const PlaybackAccessRevokedException();
}
