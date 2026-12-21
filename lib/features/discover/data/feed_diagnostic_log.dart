import 'package:flutter/foundation.dart';

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'custom_booru_source.dart';
import 'feed_source.dart';
import 'hanime_feed_failure.dart';
import 'plugins/plugin_feed_source.dart';

enum FeedDiagnosticContext {
  discover('发现'),
  search('搜索');

  const FeedDiagnosticContext(this.label);
  final String label;
}

enum FeedDiagnosticLevel {
  info('INFO'),
  warning('WARNING'),
  error('ERROR');

  const FeedDiagnosticLevel(this.label);
  final String label;
}

@immutable
class FeedDiagnosticEntry {
  const FeedDiagnosticEntry({
    required this.time,
    required this.sourceLabel,
    required this.operation,
    required this.statusLabel,
    required this.elapsedMs,
    this.itemCount,
    this.httpStatus,
    this.isFailure = false,
    FeedDiagnosticLevel? level,
  }) : level = level ??
            (httpStatus == 429
                ? FeedDiagnosticLevel.warning
                : isFailure
                    ? FeedDiagnosticLevel.error
                    : FeedDiagnosticLevel.info);

  final FeedDiagnosticLevel level;
  final DateTime time;
  final String sourceLabel;
  final String operation;
  final String statusLabel;
  final int elapsedMs;
  final int? itemCount;
  final int? httpStatus;
  final bool isFailure;
}

/// A bounded, in-process log; only an explicit user export persists entries.
/// Entries use fixed labels rather than arbitrary keys, error text or URLs.
class FeedDiagnosticLog extends ChangeNotifier {
  FeedDiagnosticLog({this.capacity = 120}) : assert(capacity > 0);

  static final shared = FeedDiagnosticLog();
  final int capacity;
  final List<FeedDiagnosticEntry> _entries = [];

  static final _allowedDiagnosticNames = <String>{
    ...SourceId.values.map((source) => source.label),
    'Pixiv 热门推荐',
    'Pixiv 关注动态',
    'Pixiv 排行榜',
    'Pixiv 标签搜索',
    'Pixiv 画师动态',
    'X 画师动态',
    'Yande.re',
    'Konachan',
    'Safebooru',
    '自定义 Booru',
    '本地来源插件',
  };

  List<FeedDiagnosticEntry> get entries => List.unmodifiable(_entries.reversed);

  void add(FeedDiagnosticEntry entry) {
    if (_entries.length >= capacity) _entries.removeAt(0);
    _entries.add(entry);
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }

  static String sourceName(FeedSource source) {
    if (source is PluginFeedSource || source.key.startsWith('plugin:')) {
      return '本地来源插件';
    }
    if (source is CustomBooruFeedSource) {
      return switch (source.config.host) {
        'yande.re' => 'Yande.re',
        'konachan.net' => 'Konachan',
        'safebooru.org' => 'Safebooru',
        _ => '自定义 Booru',
      };
    }
    final displayName = source.displayName.trim();
    if (displayName != source.id.label &&
        _allowedDiagnosticNames.contains(displayName)) {
      return displayName;
    }
    final key = source.key;
    if (key == 'pixiv:top') return 'Pixiv 热门推荐';
    if (key == 'pixiv:follow_latest') return 'Pixiv 关注动态';
    if (key.startsWith('pixiv:ranking:')) return 'Pixiv 排行榜';
    if (key.startsWith('pixiv:tag_search:')) return 'Pixiv 标签搜索';
    if (key.startsWith('pixiv:artist:')) return 'Pixiv 画师动态';
    if (key.startsWith('x:artist:')) return 'X 画师动态';
    if (key.startsWith('custom:')) return '自定义 Booru';
    return _allowedDiagnosticNames.contains(displayName)
        ? displayName
        : source.id.label;
  }

  static String failureLabel(Object error, {String? fallback}) {
    if (error is FeedSourceException && error.notConfigured) return '未配置来源';
    if (error is HanimeFeedFailure &&
        error.hanimeKind == HanimeFeedFailureKind.verificationRequired) {
      return '站点要求手动验证';
    }
    final http = error is FeedSourceException ? error.httpStatus : null;
    if (http == 403 && error is HanimeFeedFailure) {
      return '${error.phase}访问被拒';
    }
    if (http == 401) return '需要登录或授权已失效';
    if (http == 403) return '站点拒绝访问';
    if (http == 429) return '请求过于频繁';
    if (http != null && http >= 300 && http < 400) return '站点返回重定向';
    if (http != null) return '站点返回错误';
    if (error is HanimeFeedFailure) {
      return switch (error.hanimeKind) {
        HanimeFeedFailureKind.verificationRequired => '站点要求手动验证',
        HanimeFeedFailureKind.accessDenied => '站点拒绝访问或要求验证',
        HanimeFeedFailureKind.rateLimited => '请求过于频繁',
        HanimeFeedFailureKind.timeout => '连接超时',
        HanimeFeedFailureKind.offline => '设备离线',
        HanimeFeedFailureKind.transport => 'TLS/代理/传输失败',
        HanimeFeedFailureKind.connection => '网络连接失败',
        HanimeFeedFailureKind.pageFormat => '响应格式异常',
        HanimeFeedFailureKind.pageUnavailable => '站点暂时无响应',
        HanimeFeedFailureKind.detailsUnavailable => '作品详情暂时不可用',
        HanimeFeedFailureKind.cursorExpired => '分页已过期，请刷新',
      };
    }
    if (error is FeedSourceException) {
      switch (error.kind) {
        case FeedFailureKind.notConfigured:
          return '未配置来源';
        case FeedFailureKind.authExpired:
          return '需要登录或授权已失效';
        case FeedFailureKind.accessDenied:
          return '站点拒绝访问';
        case FeedFailureKind.rateLimited:
          return '请求过于频繁';
        case FeedFailureKind.timeout:
          return '连接超时';
        case FeedFailureKind.network:
          return '网络连接失败';
        case FeedFailureKind.parseError:
          return '响应格式异常';
        case FeedFailureKind.serverError:
          return '站点暂时无响应';
        case FeedFailureKind.detailsUnavailable:
          return '作品详情暂时不可用';
        case FeedFailureKind.cursorExpired:
          return '分页已过期，请刷新';
        case FeedFailureKind.unknown:
          break;
      }
    }
    return fallback ?? '来源读取失败';
  }
}
