import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../features/discover/model/feed_item.dart';

/// 作品展示标题的可配置模板；切换后无需重新联网即可重排现有标题。
enum TitleDisplayTemplate {
  cleanChineseFirst(
      'clean_chinese_first', '简洁标题（中文优先）', '优先显示站方中文标题，去掉已确认的署名和站名'),
  authorPrefix('author_prefix', '作者 + 标题', '在简洁标题前显示作者或社团名'),
  sourceSuffix('source_suffix', '标题 + 来源', '在简洁标题后显示来源名称'),
  rawOriginal('raw_original', '站方原标题', '按源站返回的原始标题展示');

  const TitleDisplayTemplate(this.storageKey, this.label, this.description);

  final String storageKey;
  final String label;
  final String description;

  static TitleDisplayTemplate fromStorageKey(Object? raw) {
    final value = raw?.toString().trim();
    for (final template in values) {
      if (template.storageKey == value || template.name == value) {
        return template;
      }
    }
    return TitleDisplayTemplate.cleanChineseFirst;
  }
}

final _hanimeSiteSuffix = RegExp(
  r'\s*[-–—|｜/／]\s*Hanime1(?:\.me)?\s*$',
  caseSensitive: false,
);
final _credit = RegExp(r'^(?:\[([^\]]+)\]|［([^］]+)］)\s*');
final _protectedMarker = RegExp(
  r'^(?:OVA|OAD|ONA|TV|HD|FHD|RAW|[0-9]+[pPkK]|EP\.?\s*\d+|第.+[话話集]|.*(?:字幕|漢化|汉化|修正|特別篇|特别篇|版本).*)$',
  caseSensitive: false,
);

/// 仅移除与站方独立署名相同的前缀。分隔符、汉字或画质本身都不是翻译证据。
String cleanWorkTitle(String raw, {required String? authorName}) {
  final original = raw.trim();
  var text = original.replaceFirst(_hanimeSiteSuffix, '').trim();
  final prefix = _credit.firstMatch(text);
  if (prefix != null) {
    final name = (prefix[1] ?? prefix[2]!).trim();
    if (name == authorName?.trim() && !_protectedMarker.hasMatch(name)) {
      text = text.substring(prefix.end).trim();
    }
  }
  return text.isEmpty ? original : text;
}

/// 按所选模板格式化作品展示标题；若传入元信息全部为空则返回 `null`。
String? formatWorkTitle({
  String? title,
  String? rawTitle,
  String? localizedTitle,
  String? authorName,
  String? sourceLabel,
  SourceId? source,
  TitleDisplayTemplate template = TitleDisplayTemplate.cleanChineseFirst,
}) {
  final trimmedRaw = rawTitle?.trim() ?? '';
  final trimmedTitle = title?.trim() ?? '';
  final trimmedLocalized = localizedTitle?.trim() ?? '';

  if (source != SourceId.hanime && source != SourceId.hanimeBookmarks) {
    return trimmedTitle.isEmpty ? null : trimmedTitle;
  }
  if (template == TitleDisplayTemplate.rawOriginal) {
    final value = trimmedRaw.isNotEmpty
        ? trimmedRaw
        : (trimmedTitle.isNotEmpty ? trimmedTitle : trimmedLocalized);
    return value.isEmpty ? null : value;
  }

  final baseSource = trimmedLocalized.isNotEmpty
      ? trimmedLocalized
      : (trimmedTitle.isNotEmpty ? trimmedTitle : trimmedRaw);
  if (baseSource.isEmpty) return null;

  var clean = cleanWorkTitle(baseSource, authorName: authorName);
  if (clean.isEmpty) {
    clean = trimmedRaw.isNotEmpty ? trimmedRaw : trimmedTitle;
  }
  if (clean.isEmpty) return null;

  return switch (template) {
    TitleDisplayTemplate.cleanChineseFirst ||
    TitleDisplayTemplate.rawOriginal =>
      clean,
    TitleDisplayTemplate.authorPrefix => _withAuthorPrefix(clean, authorName),
    TitleDisplayTemplate.sourceSuffix => _withSourceSuffix(clean, sourceLabel),
  };
}

String _withAuthorPrefix(String title, String? authorName) {
  final author = authorName?.trim() ?? '';
  if (author.isEmpty ||
      author == '匿名' ||
      author == '未知画师' ||
      author == '未知作者' ||
      title.startsWith(author)) {
    return title;
  }
  return '$author · $title';
}

String _withSourceSuffix(String title, String? sourceLabel) {
  final source = sourceLabel?.trim() ?? '';
  if (source.isEmpty || title.endsWith('· $source')) {
    return title;
  }
  return '$title · $source';
}

String? formatFeedItemTitle(
  FeedItem item, {
  TitleDisplayTemplate template = TitleDisplayTemplate.cleanChineseFirst,
}) =>
    formatWorkTitle(
      title: item.title,
      rawTitle: item.rawTitle,
      localizedTitle: item.localizedTitle,
      authorName: item.authorName.trim().isEmpty ? null : item.authorName,
      sourceLabel: item.displaySourceLabel,
      source: item.source,
      template: template,
    );

/// 本机标题展示模板偏好；持久化于应用支持目录，切换后立即通知界面刷新。
class TitleDisplayPreference extends ChangeNotifier {
  TitleDisplayPreference({this.resolveFile});

  static const fileName = 'title_display_prefs.json';
  static final shared = TitleDisplayPreference(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, fileName));
  });

  final Future<File> Function()? resolveFile;
  TitleDisplayTemplate _template = TitleDisplayTemplate.cleanChineseFirst;
  TitleDisplayTemplate get template => _template;
  Future<void> _pending = Future.value();

  Future<void> load() => _queue(() async {
        final resolve = resolveFile;
        if (resolve == null) return;
        var loaded = TitleDisplayTemplate.cleanChineseFirst;
        try {
          final file = await resolve();
          if (await file.exists()) {
            final data = jsonDecode(await file.readAsString());
            if (data case {'template': final Object? key}) {
              loaded = TitleDisplayTemplate.fromStorageKey(key);
            }
          }
        } on Exception {
          // 偏好读取异常时回退默认模板，不阻塞应用启动。
        }
        _apply(loaded);
      });

  Future<void> setTemplate(TitleDisplayTemplate template) => _queue(() async {
        if (template == _template) return;
        final resolve = resolveFile;
        if (resolve != null) {
          final file = await resolve();
          await file.parent.create(recursive: true);
          final temporary = File('${file.path}.tmp');
          await temporary.writeAsString(
            jsonEncode({'template': template.storageKey}),
            flush: true,
          );
          await temporary.rename(file.path);
        }
        _apply(template);
      });

  Future<void> _queue(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  void _apply(TitleDisplayTemplate template) {
    if (_template == template) return;
    _template = template;
    notifyListeners();
  }
}
