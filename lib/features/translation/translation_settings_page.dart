import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/title_display_preference.dart';
import '../settings/widgets/settings_components.dart';
import 'translation_service.dart';

class TranslationSettingsPage extends StatefulWidget {
  const TranslationSettingsPage({
    super.key,
    required this.settings,
    required this.titles,
    required this.chooseTitle,
  });

  final TranslationSettings settings;
  final TitleDisplayPreference titles;
  final VoidCallback chooseTitle;

  @override
  State<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState extends State<TranslationSettingsPage> {
  bool _saving = false;

  Future<void> _save(Uri? endpoint, bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.settings.configure(endpoint: endpoint, enabled: enabled);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('翻译设置未保存，请重试。')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editEndpoint() async {
    var address = widget.settings.endpoint?.toString() ?? '';
    String? error;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, refresh) {
          void save() {
            final input = address.trim();
            if (input.isNotEmpty &&
                !validTranslationEndpoint(Uri.tryParse(input))) {
              refresh(() => error = '请输入不含账号、参数或片段的 HTTPS 地址');
              return;
            }
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.of(dialog).pop(input);
          }

          return AlertDialog.adaptive(
            scrollable: true,
            surfaceTintColor: Colors.transparent,
            title: const Text('服务地址'),
            content: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  TextFormField(
                    initialValue: address,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (value) => address = value,
                    onFieldSubmitted: (_) => save(),
                    decoration: InputDecoration(
                      labelText: 'HTTPS 地址',
                      hintText: 'https://…/translate',
                      errorText: error,
                      errorMaxLines: 4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                      '请填写自有 LibreTranslate 兼容接口的完整地址。更改地址后须重新开启翻译，留空可清除。'),
                ],
              ),
            ),
            actions: [
              buildAdaptiveDialogAction(dialog,
                  label: '取消', onPressed: () => Navigator.of(dialog).pop()),
              buildAdaptiveDialogAction(dialog,
                  label: '保存', isDefault: true, onPressed: save),
            ],
          );
        },
      ),
    );
    if (!mounted || choice == null) return;
    final endpoint = choice.isEmpty ? null : Uri.parse(choice);
    if (endpoint != widget.settings.endpoint) await _save(endpoint, false);
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return SettingsSubpage(
      title: '作品显示与翻译',
      word: 'TEXT',
      subtitle: 'WORK DETAILS',
      slivers: [
        SliverToBoxAdapter(
          child: SettingsCard(
            code: 'Title.',
            title: 'Hanime1',
            children: [
              ListenableBuilder(
                listenable: widget.titles,
                builder: (context, _) => SettingsRow(
                  icon: Icons.title_outlined,
                  title: '作品标题显示模板',
                  subtitle: widget.titles.template.label,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: widget.chooseTitle,
                ),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
        SliverToBoxAdapter(
          child: ListenableBuilder(
            listenable: settings,
            builder: (context, _) => SettingsCard(
              code: 'Translate.',
              title: '全部来源',
              children: settingsDividedRows([
                SettingsRow(
                  icon: Icons.link,
                  title: '翻译服务地址',
                  subtitle: settings.endpoint == null ? '未配置' : '已配置',
                  enabled: !_saving,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _editEndpoint,
                ),
                SettingsSwitchRow(
                  icon: Icons.translate,
                  title: '按需翻译',
                  subtitle: settings.endpoint == null
                      ? '请先设置地址'
                      : '在详情中选择要翻译的内容和目标语言',
                  value: settings.enabled,
                  onChanged: settings.endpoint == null || _saving
                      ? null
                      : (enabled) => _save(settings.endpoint, enabled),
                ),
              ]),
            ),
          ),
        ),
        const SliverToBoxAdapter(
          child: SettingsNote(
              '仅在你点选翻译后发送所选原文，不附带账号、Cookie 或作品链接。译文只在内存中保留，无痕浏览时不缓存。'),
        ),
      ],
    );
  }
}
