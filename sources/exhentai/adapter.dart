import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/html/html_rules.dart';
import 'package:hako/features/discover/data/plugins/normalize/plugin_row.dart';

/// A gallery's visible stars are votes, not its content rating. Never treat a
/// cover or a viewer link as the original image. Keep only the numeric ID.
RuleResult parse(PluginResponse response) {
  final doc = parsePluginDocument(response);
  final id = RegExp(r'^/g/([1-9][0-9]{0,17})/[a-f0-9]{10}/?$')
      .firstMatch(response.uri.path)
      ?.group(1);
  final title = pluginText(doc.querySelector('#gn')?.text);
  final category = pluginText(doc.querySelector('#gdc')?.text);
  final tags = pluginTags([
    for (final tag in doc.querySelectorAll('#taglist a[id^="ta_"]'))
      tag.text.trim().split(':').last.trim(),
  ]);
  if (id == null || title == null || category == null || tags == null) {
    throw const PluginDocumentError('画廊 ID、标题、分类或标签缺失。');
  }
  if (!{'Doujinshi', 'Manga', 'Artist CG', 'Game CG', 'Non-H'}
      .contains(category)) {
    return const RuleResult([]);
  }
  return RuleResult([
    PluginRow({
      'id': id,
      'kind': 'image',
      'title': title,
      'tags': tags,
      'rating': category == 'Non-H' ? 'sensitive' : 'adult',
      'category': category,
    }),
  ]);
}
