import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../feed_controller.dart';
import '../feed_source_failures.dart';
import '../sources_store.dart';

/// 发现页顶部激活的精细筛选条件摘要条。
class DiscoverCriteriaBanner extends StatelessWidget {
  const DiscoverCriteriaBanner({
    super.key,
    required this.summaries,
    required this.onClear,
  });

  final List<String> summaries;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accentText = HakoColors.accentText(theme.brightness);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            channelAccent.withValues(alpha: isDark ? 0.16 : 0.10),
            channelCardColor(theme.brightness),
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: channelAccent.withValues(alpha: isDark ? 0.42 : 0.32),
            width: 0.75,
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.tune, size: 15, color: accentText),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '精细筛选：${summaries.join(' · ')}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: channelMono(
                  context,
                  size: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size.square(HakoInteraction.minTapTarget),
                padding: const EdgeInsets.symmetric(horizontal: 4),
              ),
              onPressed: onClear,
              child: Text(
                '清空精细筛选',
                style: channelMono(
                  context,
                  size: 11,
                  fontWeight: FontWeight.w700,
                  color: accentText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 发现页在无启用来源或全部来源均待配置时的空状态卡片。
class DiscoverEmptyState extends StatelessWidget {
  const DiscoverEmptyState({
    super.key,
    required this.controller,
    this.prefs,
    this.onOpenBrowser,
    this.onOpenPixivLogin,
    this.onOpenSources,
  });

  final FeedController controller;
  final SourcesPreferences? prefs;
  final VoidCallback? onOpenBrowser;
  final VoidCallback? onOpenPixivLogin;
  final VoidCallback? onOpenSources;

  @override
  Widget build(BuildContext context) {
    final noSources = controller.sources.isEmpty;
    final String message;
    if (noSources) {
      message =
          '发现页暂时没有启用的来源。\n可开启 Sakugabooru / Danbooru 看二次元视频与插画，或打开内置网页抓取保存。';
    } else {
      message = '来源还没有配置。\n在「设置 → 发现页订阅源」里开启站点或添加画师与标签。';
    }

    return ChannelEmptyCard(
      code: 'Channel // STANDBY',
      message: message,
      action: noSources
          ? Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (onOpenSources != null)
                  FilledButton(
                    onPressed: onOpenSources,
                    child: const Text('配置订阅源'),
                  ),
                FilledButton.tonal(
                  style: channelTonalButtonStyle(context),
                  onPressed: onOpenBrowser,
                  child: const Text('打开网页'),
                ),
              ],
            )
          : Column(
              children: [
                FeedSourceFailures(
                  embedded: true,
                  controller: controller,
                  prefs: prefs,
                  onOpenPixivLogin: onOpenPixivLogin,
                ),
                if (onOpenSources != null)
                  FilledButton.tonal(
                    style: channelTonalButtonStyle(context),
                    onPressed: onOpenSources,
                    child: const Text('配置订阅源'),
                  ),
              ],
            ),
    );
  }
}
