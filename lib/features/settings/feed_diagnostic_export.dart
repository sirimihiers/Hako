import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../discover/data/feed_diagnostic_log.dart';
import '../discover/model/feed_item.dart';

bool get canSaveFeedDiagnosticLog => Platform.isAndroid;

Future<bool> saveFeedDiagnosticLog(String text) async {
  final bytes = Uint8List.fromList(utf8.encode(text));
  return await const MethodChannel('hako/backup_document').invokeMethod<bool>(
        'exportDiagnosticLog',
        {'bytes': bytes},
      ) ??
      false;
}

Future<bool> copyFeedDiagnosticLog(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  return true;
}

final _sources = <String>{
  ...SourceId.values.map((source) => source.label),
  'Pixiv 热门推荐',
  'Pixiv 关注动态',
  'Pixiv 排行榜',
  'Pixiv 标签搜索',
  'Pixiv 画师动态',
  'Pixiv 原图',
  'X 画师动态',
  'Yande.re',
  'Konachan',
  'Safebooru',
  '自定义 Booru',
  '本地来源插件',
};
const _statuses = {
  '已取得结果',
  '仅获得部分结果',
  '站点返回空列表',
  '有候选，但本页没有可展示作品',
  '本页没有返回可用作品',
  '本页作品被内容分级或屏蔽规则过滤',
  '未配置来源',
  '需要登录或授权已失效',
  '站点拒绝访问',
  '列表访问被拒',
  '作品详情访问被拒',
  '媒体流访问被拒',
  '暂未起播',
  '未取得可播放地址',
  '播放失败',
  '等待首帧超时',
  '请求过于频繁',
  '站点返回重定向',
  '站点返回错误',
  '站点要求手动验证',
  '站点拒绝访问或要求验证',
  '连接超时',
  '网络连接失败',
  '响应格式异常',
  '站点暂时无响应',
  '作品详情暂时不可用',
  '分页已过期，请刷新',
  '来源读取失败',
};

final _operations = <String>{
  '播放 · 作品详情',
  '播放 · 媒体流',
  '播放 · 首帧',
  for (final context in FeedDiagnosticContext.values)
    for (final request in ['第一页', '下一页', '重试', '解析原图'])
      '${context.label} · $request',
};

/// 导出用时间戳：本地时间 + 显式时区偏移（如 `2026-12-13 20:31:07+08:00`），
/// 与日志页面显示的时间保持一致，跨时区排查时也不会误读。
String formatFeedDiagnosticTimestamp(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final offset = local.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final sign = offset.isNegative ? '-' : '+';
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}'
      '$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
}

/// Defense in depth: no arbitrary text reaches export even if a caller later
/// starts populating these UI fields with customizable or remote strings.
String formatFeedDiagnosticExport(List<FeedDiagnosticEntry> entries) {
  final result = StringBuffer('Hako 订阅源日志 · ${entries.length} 条\n');
  for (final entry in entries) {
    final fields = <String>[
      formatFeedDiagnosticTimestamp(entry.time),
      entry.level.label,
      _sources.contains(entry.sourceLabel) ? entry.sourceLabel : '未知来源',
      _operations.contains(entry.operation) ? entry.operation : '读取列表',
      _statuses.contains(entry.statusLabel) ? entry.statusLabel : '未知结果',
      if (entry.elapsedMs >= 0) '${entry.elapsedMs} ms',
      if (entry.httpStatus case final status?
          when status >= 100 && status <= 599)
        'HTTP $status',
      if (entry.itemCount case final count? when count >= 0) '返回 $count 条',
    ];
    result.writeln(fields.join(' | '));
  }
  return result.toString();
}
