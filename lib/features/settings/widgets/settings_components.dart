import 'package:material_ui/material_ui.dart';

import '../../../design_system/backgrounds/channel_backdrop.dart';
import '../../../design_system/platform/platform_interaction.dart';
import '../../../design_system/primitives/hako_button.dart';
import '../../../design_system/tokens/hako_colors.dart';
import '../../../design_system/tokens/hako_interaction.dart';
import '../../../design_system/tokens/hako_typography.dart';
import '../../../shared/channel/glass_top_bar.dart';

class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.code,
    required this.title,
    required this.children,
  });

  final String code;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: channelCardColor(theme.brightness),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: channelCardBorder(theme.brightness),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.09),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
              child: Row(
                children: [
                  Text(
                    code,
                    style: channelMono(
                      context,
                      size: 11,
                      fontWeight: FontWeight.w700,
                      color: channelAccent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      title,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ...children,
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.reading,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? reading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final body = _SettingsLine(
      icon: icon,
      title: title,
      subtitle: subtitle,
      reading: reading,
      trailing: trailing,
      danger: danger,
      readOnly: false,
    );
    if (!enabled) {
      return Semantics(
        enabled: false,
        child: ExcludeFocus(
            child: IgnorePointer(
                child: Opacity(
                    opacity: HakoInteraction.disabledOpacity, child: body))),
      );
    }
    // A row with its own action pill is not a second, invisible button.
    if (onTap == null) return body;
    return InkWell(
      onTap: onTap,
      splashFactory:
          isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
      child: body,
    );
  }
}

/// A status or measurement. No tap target, disclosure arrow or button role.
class SettingsReadout extends StatelessWidget {
  const SettingsReadout({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.reading,
    this.danger = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? reading;
  final bool danger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => _SettingsLine(
        icon: icon,
        title: title,
        subtitle: subtitle,
        reading: reading,
        trailing: trailing,
        danger: danger,
        readOnly: true,
      );
}

/// Same glyph grid for navigation, toggles, readings and inline actions.
/// A wide reading/action pair stacks below the label in accessibility layouts.
class _SettingsLine extends StatelessWidget {
  const _SettingsLine({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.reading,
    required this.trailing,
    required this.danger,
    required this.readOnly,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? reading;
  final Widget? trailing;
  final bool danger;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = theme.colorScheme.onSurfaceVariant;
    final color = danger
        ? channelDanger
        : readOnly
            ? muted
            : dark
                ? HakoColors.accentLight
                : HakoColors.accentTextOnLight;
    final glyph = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: readOnly
            ? theme.colorScheme.onSurface.withValues(alpha: dark ? 0.075 : 0.04)
            : (danger ? channelDanger : channelAccent)
                .withValues(alpha: dark ? 0.16 : 0.11),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: HakoInteraction.actionIcon, color: color),
    );
    final label = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: readOnly ? FontWeight.w500 : FontWeight.w600,
            )),
        if (subtitle?.trim().isNotEmpty == true) ...[
          const SizedBox(height: 2),
          Text(subtitle!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: muted, height: 1.35)),
        ],
      ],
    );
    final hasReading = reading?.isNotEmpty == true;
    final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
    final value = hasReading
        ? Text(
            reading!,
            textAlign: TextAlign.end,
            style: channelMono(context, size: 12),
          )
        : null;
    return ConstrainedBox(
      constraints:
          const BoxConstraints(minHeight: HakoInteraction.minTapTarget),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: trailing == null || trailing is Icon ? 10 : 5),
        child: Row(children: [
          glyph,
          const SizedBox(width: 12),
          Expanded(child: LayoutBuilder(builder: (context, box) {
            final action = trailing;
            final stackEnd = (value != null &&
                    box.maxWidth < (trailing == null ? 180 : 265) * scale) ||
                (action is SettingsActionPair &&
                    box.maxWidth < (184 + action.labelLength * 13) * scale) ||
                (action is SettingsAction &&
                    box.maxWidth < (124 + action.label.length * 13) * scale &&
                    action.label.length > 3);
            final end = [
              if (value != null)
                if (stackEnd)
                  Flexible(child: value)
                else
                  SizedBox(width: 88 * scale, child: value),
              if (trailing != null) ...[
                if (!stackEnd || value != null) const SizedBox(width: 8),
                if (stackEnd && value == null)
                  Flexible(child: trailing!)
                else
                  trailing!,
              ],
            ];
            if (stackEnd) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    label,
                    const SizedBox(height: 4),
                    Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: end),
                  ]);
            }
            return Row(children: [
              Expanded(child: label),
              if (value != null) const SizedBox(width: 8),
              ...end,
            ]);
          })),
        ]),
      ),
    );
  }
}

/// Two independent actions, never one tap target on the parent row.
/// In tight layouts the pair moves below its title, then wraps if needed.
class SettingsActionPair extends StatelessWidget {
  const SettingsActionPair({
    super.key,
    required this.first,
    required this.second,
  });

  final SettingsAction first;
  final SettingsAction second;

  int get labelLength => first.label.length + second.label.length;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 4,
        children: [first, second],
      );
}

/// 32pt visual capsule with a separate, padded Material touch target.
class SettingsAction extends StatelessWidget {
  const SettingsAction({
    super.key,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.danger = false,
  });
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final bool danger;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: OutlinedButton(
          onPressed: onPressed,
          style: channelSecondaryButtonStyle(context,
                  accent: selected, destructive: danger)
              .copyWith(
            minimumSize: const WidgetStatePropertyAll(Size(60, 32)),
            textStyle: WidgetStatePropertyAll(Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(fontWeight: FontWeight.w600)),
            padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 12)),
            shape: const WidgetStatePropertyAll(StadiumBorder()),
            tapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
          ),
          child: Text(label, textAlign: TextAlign.center),
        ),
      );
}

class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      child: Text(text,
          style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant, height: 1.4)),
    );
  }
}

class SettingsRowDivider extends StatelessWidget {
  const SettingsRowDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      indent: 60,
      endIndent: 14,
      color: channelCardBorder(Theme.of(context).brightness),
    );
  }
}

/// A setting switch with the same label spacing and glyph container as a row.
class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: SettingsRow(
          icon: icon,
          title: title,
          subtitle: subtitle,
          enabled: onChanged != null,
          onTap: onChanged == null ? null : () => onChanged!(!value),
          trailing: Switch.adaptive(value: value, onChanged: onChanged),
        ),
      );
}

/// Groups a list of settings rows with the same inset divider as the main page.
List<Widget> settingsDividedRows(List<Widget> rows) => [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const SettingsRowDivider(),
        rows[i],
      ],
    ];

void scrollSettingsToTop(BuildContext context, ScrollController scroll) {
  if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
  final top = scroll.position.minScrollExtent;
  if (scroll.offset <= top) return;
  if (MediaQuery.disableAnimationsOf(context)) {
    scroll.jumpTo(top);
  } else {
    scroll.animateTo(top,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic);
  }
}

/// Standard channel shell for settings subpages; no extra large title.
class SettingsSubpage extends StatefulWidget {
  const SettingsSubpage({
    super.key,
    required this.title,
    required this.word,
    required this.subtitle,
    required this.slivers,
    this.actions = const [],
  });

  final String title;
  final String word;
  final String subtitle;
  final List<Widget> slivers;
  final List<Widget> actions;

  @override
  State<SettingsSubpage> createState() => _SettingsSubpageState();
}

class _SettingsSubpageState extends State<SettingsSubpage> {
  final _scroll = NotifyingScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: channelBackground(theme.brightness),
      ),
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: glassAwareAppBar(
          context,
          level: ChannelBarLevel.secondary,
          onDoubleTap: () => scrollSettingsToTop(context, _scroll),
          title:
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: widget.actions,
        ),
        body: Stack(
          children: [
            Positioned.fill(
              child: ChannelBackdrop(
                word: widget.word,
                subtitle: widget.subtitle,
              ),
            ),
            SafeArea(
              top: false,
              bottom: false,
              child: Builder(
                  builder: (bodyContext) => TopScrollEdge(
                        controller: _scroll,
                        showAfter: 0,
                        child: CustomScrollView(
                          controller: _scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                12,
                                channelTopInset(bodyContext) + 12,
                                12,
                                24 + MediaQuery.paddingOf(bodyContext).bottom,
                              ),
                              sliver:
                                  SliverMainAxisGroup(slivers: widget.slivers),
                            ),
                          ],
                        ),
                      )),
            ),
          ],
        ),
      ),
    );
  }
}
