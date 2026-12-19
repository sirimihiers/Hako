import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 详情只提交用户选中的文字。传输、服务地址及缓存均由应用层处理。
abstract class DetailTranslationController extends ChangeNotifier {
  bool get enabled;
  int get revision;
  Future<List<String>> translate(List<String> texts, String target);
}

class DetailTranslationHost
    extends InheritedNotifier<DetailTranslationController> {
  const DetailTranslationHost({
    super.key,
    required DetailTranslationController controller,
    required super.child,
  }) : super(notifier: controller);

  static DetailTranslationController? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DetailTranslationHost>()
      ?.notifier;
}

/// 只替换展示文字；调用方用原标签和同一索引处理点击。
class DetailTranslation {
  const DetailTranslation({
    required this.tags,
    this.title,
    this.description,
    this.controls,
  });

  final String? title;
  final String? description;
  final List<String> tags;
  final Widget? controls;
}

class DetailTranslationScope extends StatelessWidget {
  const DetailTranslationScope({
    super.key,
    required this.workId,
    this.title,
    this.description,
    required this.tags,
    required this.builder,
  });

  final String workId;
  final String? title;
  final String? description;
  final List<String> tags;
  final Widget Function(BuildContext, DetailTranslation) builder;

  @override
  Widget build(BuildContext context) {
    final controller = DetailTranslationHost.of(context);
    final fields = {
      if (title?.trim().isNotEmpty == true) '标题': [title!],
      if (description?.trim().isNotEmpty == true) '简介': [description!],
      if (tags.isNotEmpty) '标签': tags,
    };
    if (controller == null || !controller.enabled || fields.isEmpty) {
      return builder(context, DetailTranslation(tags: tags));
    }
    return _TranslatedDetail(
      key: ValueKey((controller, controller.revision)),
      workId: workId,
      controller: controller,
      fields: fields,
      builder: builder,
    );
  }
}

class _TranslatedDetail extends StatefulWidget {
  const _TranslatedDetail({
    super.key,
    required this.controller,
    required this.workId,
    required this.fields,
    required this.builder,
  });

  final DetailTranslationController controller;
  final String workId;
  final Map<String, List<String>> fields;
  final Widget Function(BuildContext, DetailTranslation) builder;

  @override
  State<_TranslatedDetail> createState() => _TranslatedDetailState();
}

class _TranslatedDetailState extends State<_TranslatedDetail> {
  static const _languages = {
    'zh': '中文',
    'en': '英语',
    'ja': '日语',
    'ko': '韩语',
    'fr': '法语',
    'de': '德语',
    'es': '西班牙语',
  };
  final _results = <String, List<String>>{};
  final _busy = <String>{};
  final _errors = <String>{};
  var _target = 'zh';
  var _original = false;
  var _generation = 0;

  @override
  void didUpdateWidget(_TranslatedDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 详情可能在查询流后懒更新，原文改变即作废旧译文与未完成请求。
    if (oldWidget.workId != widget.workId ||
        oldWidget.fields.length != widget.fields.length ||
        widget.fields.entries.any(
          (entry) => !listEquals(entry.value, oldWidget.fields[entry.key]),
        )) {
      _reset();
    }
  }

  void _reset() {
    _generation++;
    _results.clear();
    _busy.clear();
    _errors.clear();
    _original = false;
  }

  Future<void> _translate(String field) async {
    final texts = widget.fields[field];
    if (!mounted || texts == null || _busy.contains(field)) return;
    final generation = _generation;
    setState(() {
      _original = false;
      _busy.add(field);
      _errors.remove(field);
    });
    try {
      final translated = await widget.controller.translate(texts, _target);
      if (!mounted || generation != _generation) return;
      setState(() {
        _results[field] = translated;
        _busy.remove(field);
      });
    } on Exception {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy.remove(field);
        _errors.add(field);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controls = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        PopupMenuButton<String>(
          tooltip: '选择翻译内容',
          onSelected: (value) {
            if (!mounted) return;
            for (final field in widget.fields.keys) {
              if (value == '全部' || field == value) _translate(field);
            }
          },
          itemBuilder: (_) => [
            if (widget.fields.length > 1)
              const PopupMenuItem(value: '全部', child: Text('翻译全部')),
            for (final field in widget.fields.keys)
              PopupMenuItem(
                value: field,
                enabled: !_busy.contains(field),
                child: Text('翻译$field'),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.translate, size: 18),
                const SizedBox(width: 6),
                Text(_busy.isEmpty ? '翻译' : '翻译中…'),
              ],
            ),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: '选择目标语言',
          initialValue: _target,
          onSelected: (next) {
            if (next == _target) return;
            setState(() {
              _reset();
              _target = next;
            });
          },
          itemBuilder: (_) => [
            for (final language in _languages.entries)
              CheckedPopupMenuItem(
                value: language.key,
                checked: language.key == _target,
                child: Text(language.value),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_languages[_target]!),
                const Icon(Icons.arrow_drop_down, size: 18),
              ],
            ),
          ),
        ),
        if (_results.isNotEmpty)
          TextButton(
            onPressed: () => setState(() => _original = !_original),
            child: Text(_original ? '查看译文' : '查看原文'),
          ),
        for (final field in _errors)
          TextButton(
            onPressed: () => _translate(field),
            child: Text('$field翻译失败，重试'),
          ),
      ],
    );
    return widget.builder(
      context,
      DetailTranslation(
        controls: controls,
        title: _original ? null : _results['标题']?.single,
        description: _original ? null : _results['简介']?.single,
        tags: (!_original ? _results['标签'] : null) ??
            widget.fields['标签'] ??
            const [],
      ),
    );
  }
}
