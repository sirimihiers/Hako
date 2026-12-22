import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import '../../shared/onboarding_preference.dart';

/// First-run choices for the two content protections Hako already supports.
///
/// The page intentionally keeps the copy short: the option labels explain the
/// behavior, while the detailed controls remain available from Settings later.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.preference,
    this.onApplyChoices,
  });

  final OnboardingPreference preference;

  /// Applies existing runtime preferences before this page marks onboarding
  /// complete. Keeping this callback outside the page avoids duplicating the
  /// content-rule persistence implementation here.
  final Future<void> Function(bool hideAdult, bool maskSensitive)?
      onApplyChoices;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late bool _hideAdult = widget.preference.hideAdult;
  late bool _maskSensitive = widget.preference.maskSensitive;
  bool _saving = false;

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onApplyChoices?.call(_hideAdult, _maskSensitive);
      await widget.preference.complete(
        hideAdult: _hideAdult,
        maskSensitive: _maskSensitive,
      );
    } on Exception {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('保存设置失败，请稍后重试。')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final cardColor = channelCardColor(theme.brightness);
    final borderColor = channelCardBorder(theme.brightness);

    return Scaffold(
      backgroundColor: channelBackground(theme.brightness),
      body: Stack(
        children: [
          const Positioned.fill(
            child: ChannelBackdrop(
              word: 'START',
              subtitle: 'HAKO // QUICK SETUP',
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: cardColor,
                      borderRadius: BorderRadius.circular(HakoRadius.card),
                      border: Border.all(color: borderColor, width: 0.75),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? 0.28 : 0.10,
                          ),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '欢迎使用 Hako',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '先选好你的默认浏览方式。之后可在设置中调整。',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 22),
                          _OptionRow(
                            icon: Icons.visibility_off_outlined,
                            title: '默认隐藏成人内容',
                            value: _hideAdult,
                            onChanged: (value) =>
                                setState(() => _hideAdult = value),
                          ),
                          const SizedBox(height: 8),
                          _OptionRow(
                            icon: Icons.blur_on_outlined,
                            title: '默认遮罩敏感内容',
                            value: _maskSensitive,
                            onChanged: (value) =>
                                setState(() => _maskSensitive = value),
                          ),
                          const SizedBox(height: 22),
                          FilledButton(
                            onPressed: _saving ? null : _finish,
                            style: FilledButton.styleFrom(
                              backgroundColor: channelAccent,
                              foregroundColor: HakoColors.onAccent,
                              disabledBackgroundColor:
                                  channelAccent.withValues(alpha: 0.45),
                              disabledForegroundColor:
                                  HakoColors.onAccent.withValues(alpha: 0.72),
                              elevation: 0,
                              minimumSize: const Size.fromHeight(48),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(HakoRadius.control),
                              ),
                            ),
                            child: Text(_saving ? '保存中…' : '开始使用'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.06 : 0.035,
        ),
        borderRadius: BorderRadius.circular(HakoRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 22, color: channelAccent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}
