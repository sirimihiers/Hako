import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import 'data/feed_source.dart';
import 'data/hanime_feed_failure.dart';
import 'feed_controller.dart';
import 'model/source_capabilities.dart';
import 'source_filter.dart';
import 'sources_store.dart';

/// 每个失败来源有自己的状态与重试按钮，且不展示原始异常。
class FeedSourceFailures extends StatelessWidget {
  const FeedSourceFailures({
    super.key,
    required this.controller,
    this.prefs,
    this.onOpenPixivLogin,
    this.embedded = false,
    this.summarize = false,
  });

  final FeedController controller;
  final SourcesPreferences? prefs;
  final bool embedded;

  /// 仅发现页合并多个报错。单源、搜索结果和未配置引导保持直接恢复入口。
  final bool summarize;

  /// 支持内置登录恢复的来源失效或受限时，界面额外给出的「去登录」入口；不传则只显示状态。
  final VoidCallback? onOpenPixivLogin;

  @override
  Widget build(BuildContext context) {
    final errors = controller.errors;
    final sources = controller.sources
        .where((source) => errors.containsKey(source.key))
        .toList();
    if (sources.isEmpty) return const SizedBox.shrink();
    final options = collectDiscoverSourceOptions(
      prefs: prefs,
      activeSources: sources,
    );
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final grouped = summarize && errors.length > 1;
    Widget details(bool batchBusy) => Column(
          children: [
            for (var i = 0; i < sources.length; i++) ...[
              if (i > 0 || grouped)
                Divider(
                  height: 1,
                  thickness: 0.75,
                  color: channelCardBorder(brightness),
                ),
              _failureRow(context, sources[i], options, errors[sources[i].key]!,
                  batchBusy: batchBusy),
            ],
          ],
        );

    return Container(
      margin:
          embedded ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 4, 12, 4),
      decoration: BoxDecoration(
        color: channelCardColor(brightness).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: grouped
              ? channelCardBorder(brightness)
              : channelDanger.withValues(alpha: isDark ? 0.45 : 0.35),
          width: 0.75,
        ),
      ),
      child: grouped
          ? _FailureGroup(
              controller: controller,
              errors: errors,
              onLogin: sources
                      .any((source) => _needsLogin(source, errors[source.key]!))
                  ? onOpenPixivLogin
                  : null,
              details: details,
            )
          : details(false),
    );
  }

  bool _needsLogin(FeedSource source, FeedSourceException error) =>
      source.capabilities.supportsInAppLoginRecovery &&
      (error.kind == FeedFailureKind.authExpired ||
          error.kind == FeedFailureKind.accessDenied);

  Widget _failureRow(
    BuildContext context,
    FeedSource source,
    List<DiscoverSourceOption> options,
    FeedSourceException error, {
    required bool batchBusy,
  }) {
    final option = options
            .where((option) => option.key == source.key)
            .firstOrNull ??
        options.where((option) => option.matchesFeedSource(source)).firstOrNull;
    final label =
        (option != null && option.kind != DiscoverSourceKind.customFallback)
            ? option.selectionLabel
            : source.displayName;
    final retrying = !batchBusy && controller.isSourceLoading(source.key);
    final blocked = batchBusy || retrying || controller.hasStagedRefresh;
    final kind = error.kind;
    final needsLogin = _needsLogin(source, error);
    final status = retrying
        ? '正在重试…'
        : error is HanimeFeedFailure
            ? error.displayMessage
            : _failureStatus(kind);
    final openLogin = needsLogin ? onOpenPixivLogin : null;

    final statusLine = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          retrying ? Icons.sync_rounded : Icons.error_outline_rounded,
          size: HakoInteraction.statusIcon,
          color: retrying ? channelAccent : channelDanger,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              '$label $status',
              style: channelMono(
                context,
                size: 12,
                fontWeight: FontWeight.w600,
                color: retrying ? channelAccent : channelDanger,
              ),
            ),
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (openLogin != null)
        Tooltip(
          message: '在内置网页登录 Pixiv',
          child: _action(context, '去登录', blocked ? null : openLogin),
        ),
      Tooltip(
        message: '重试 $label',
        child: _action(
          context,
          '重试',
          blocked ? null : () => controller.retrySource(source.key),
        ),
      ),
    ];

    return Padding(
      key: ValueKey(source.key),
      padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          final stacked = constraints.maxWidth < 340 || textScale > 1.25;
          if (stacked) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  statusLine,
                  Wrap(spacing: 4, children: actions),
                ],
              ),
            );
          }
          return Row(
            children: [
              Expanded(child: statusLine),
              const SizedBox(width: 4),
              ...actions,
            ],
          );
        },
      ),
    );
  }

  Widget _action(BuildContext context, String label, VoidCallback? onPressed) {
    final disabled = onPressed == null;
    final button = TextButton(
      style: TextButton.styleFrom(
        foregroundColor: channelAccent,
        splashFactory:
            isCupertinoPlatform(context) ? NoSplash.splashFactory : null,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(
          HakoInteraction.minTapTarget,
          HakoInteraction.minTapTarget,
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onPressed: onPressed,
      child: Text(
        label,
        style: channelMono(
          context,
          size: 12,
          fontWeight: FontWeight.w700,
          color: channelAccent,
        ),
      ),
    );
    if (!disabled) return button;
    return Opacity(
      opacity: HakoInteraction.disabledOpacity,
      child: button,
    );
  }
}

/// 收起时只读脱敏分类，不用异常文本做分组或展示；展开时仍按来源独立恢复。
class _FailureGroup extends StatefulWidget {
  const _FailureGroup({
    required this.controller,
    required this.errors,
    required this.onLogin,
    required this.details,
  });

  final FeedController controller;
  final Map<String, FeedSourceException> errors;
  final VoidCallback? onLogin;
  final Widget Function(bool batchBusy) details;

  @override
  State<_FailureGroup> createState() => _FailureGroupState();
}

class _FailureGroupState extends State<_FailureGroup> {
  bool _expanded = false;
  bool _retrying = false;

  Future<void> _retry(List<String> keys) async {
    final controller = widget.controller;
    if (_retrying || controller.hasStagedRefresh) return;
    setState(() => _retrying = true);
    try {
      // 只重放失败请求，保留分页游标，不重拉健康频道。
      await Future.wait(keys.map(controller.retrySource));
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final errors = widget.errors;
    final kinds = errors.values.map((error) => error.kind).toSet();
    final retryKeys = [
      for (final e in errors.entries)
        if (e.value.isRetryable) e.key,
    ];
    final controller = widget.controller;
    final busy =
        _retrying || (controller.hasStagedRefresh && controller.isLoading);
    final blocked = busy ||
        controller.hasStagedRefresh ||
        errors.keys.any(controller.isSourceLoading);
    final reason = kinds.length > 1
        ? '各频道失败原因不同，请查看详情。'
        : switch (kinds.single) {
            FeedFailureKind.network => '无法连接到站点，请检查网络后再试。',
            FeedFailureKind.timeout => '请求超时，请稍后重试。',
            FeedFailureKind.rateLimited => '请求过于频繁，请稍后重试。',
            FeedFailureKind.unknown => '暂未取得结果，请稍后重试。',
            final kind => '${_failureStatus(kind)}。',
          };
    final label = _expanded ? '收起详情' : '查看详情';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    if (!busy) ...[
                      const Icon(Icons.error_outline_rounded,
                          size: 19, color: channelDanger),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        busy
                            ? '正在重试 ${_retrying ? retryKeys.length : errors.length} 个频道'
                            : '${errors.length} 个频道加载失败',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                busy ? '正在等待各频道响应。' : reason,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (retryKeys.isNotEmpty)
                    FilledButton(
                      key: const ValueKey('discover-retry-failures'),
                      style: FilledButton.styleFrom(
                        backgroundColor: channelAccent,
                        foregroundColor: channelBackground(Brightness.dark),
                        disabledBackgroundColor:
                            channelAccent.withValues(alpha: .14),
                        disabledForegroundColor: colors.onSurfaceVariant,
                        minimumSize:
                            const Size(136, HakoInteraction.minTapTarget),
                      ),
                      onPressed: blocked ? null : () => _retry(retryKeys),
                      child: busy
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!MediaQuery.disableAnimationsOf(
                                    context)) ...[
                                  SizedBox.square(
                                    dimension: 15,
                                    child: CircularProgressIndicator(
                                      color: colors.onSurface,
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                const Text('重试中'),
                              ],
                            )
                          : Text(retryKeys.length == errors.length
                              ? '全部重试'
                              : '重试 ${retryKeys.length} 个频道'),
                    ),
                  if (!_expanded && widget.onLogin != null)
                    TextButton(
                      onPressed: blocked ? null : widget.onLogin,
                      child: const Text('去登录'),
                    ),
                  Semantics(
                    expanded: _expanded,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _expanded = !_expanded),
                      icon: Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18),
                      label: Text(label),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (MediaQuery.disableAnimationsOf(context)) ...[
          if (_expanded) widget.details(busy),
        ] else
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded ? widget.details(busy) : const SizedBox.shrink(),
          ),
      ],
    );
  }
}

String _failureStatus(FeedFailureKind kind) => switch (kind) {
      FeedFailureKind.notConfigured => '尚未配置',
      FeedFailureKind.authExpired => '登录态已失效',
      FeedFailureKind.accessDenied => '访问受限或需验证',
      FeedFailureKind.rateLimited => '请求过于频繁',
      FeedFailureKind.timeout => '请求超时',
      FeedFailureKind.network => '网络连接失败',
      FeedFailureKind.parseError => '数据解析异常',
      FeedFailureKind.serverError => '服务暂不可用',
      FeedFailureKind.cursorExpired => '浏览位置已过期',
      FeedFailureKind.detailsUnavailable => '作品详情暂不可用',
      FeedFailureKind.unknown => '加载失败',
    };
