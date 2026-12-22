import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import 'data/feed_source.dart';
import 'data/hanime_feed_failure.dart';
import 'feed_controller.dart';
import 'hanime_verification_page.dart';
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
    this.onVerifyHanime,
    this.postVerificationFailedKeys = const {},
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

  /// Hanime1 遇到验证页时的 App 内手动验证入口；不传则按普通失败展示。
  final VoidCallback? onVerifyHanime;

  /// 已在本次会话完成验证后仍返回 403 / 验证页的来源键。
  final Set<String> postVerificationFailedKeys;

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
              postVerificationFailedKeys: postVerificationFailedKeys,
              onLogin: sources
                      .any((source) => _needsLogin(source, errors[source.key]!))
                  ? onOpenPixivLogin
                  : null,
              onVerifyHanime:
                  errors.values.any(_isVerificationError)
                      ? onVerifyHanime
                      : null,
              details: details,
            )
          : details(false),
    );
  }

  static bool _isVerificationError(FeedSourceException error) =>
      error is HanimeFeedFailure && error.needsVerification;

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
    final hanimeError = error is HanimeFeedFailure ? error : null;
    final showPostVerificationRefusal = hanimeError != null &&
        postVerificationFailedKeys.contains(source.key) &&
        (hanimeError.needsVerification || hanimeError.httpStatus == 403);
    final status = retrying
        ? '正在重试…'
        : showPostVerificationRefusal
            ? postVerificationRefusalMessage
            : hanimeError != null
                ? hanimeError.displayMessage
                : _failureStatus(kind);
    final openLogin = needsLogin ? onOpenPixivLogin : null;
    final verifyHanime =
        hanimeError != null && hanimeError.needsVerification ? onVerifyHanime : null;
    final hideRetry = error.notConfigured ||
        kind == FeedFailureKind.notConfigured ||
        error.retryable == false;

    final brightness = Theme.of(context).brightness;
    final statusColor = retrying
        ? HakoColors.accentText(brightness)
        : HakoColors.dangerText(brightness);
    final statusLine = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          retrying ? Icons.sync_rounded : Icons.error_outline_rounded,
          size: HakoInteraction.statusIcon,
          color: statusColor,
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
                color: statusColor,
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
      if (verifyHanime != null)
        Tooltip(
          message: '前往完成 $label 验证',
          child: _action(context, '前往验证', blocked ? null : verifyHanime),
        )
      else if (!hideRetry)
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
        foregroundColor: HakoColors.accentText(Theme.of(context).brightness),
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
          color: HakoColors.accentText(Theme.of(context).brightness),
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
    required this.postVerificationFailedKeys,
    required this.onLogin,
    required this.onVerifyHanime,
    required this.details,
  });

  final FeedController controller;
  final Map<String, FeedSourceException> errors;
  final Set<String> postVerificationFailedKeys;
  final VoidCallback? onLogin;
  final VoidCallback? onVerifyHanime;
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
    final verifyAction = widget.onVerifyHanime;
    final allNeedVerification = errors.values.every(
      (error) => error is HanimeFeedFailure && error.needsVerification,
    );
    final allPostVerificationRefusal = errors.entries.every(
      (entry) =>
          widget.postVerificationFailedKeys.contains(entry.key) &&
          entry.value is HanimeFeedFailure &&
          ((entry.value as HanimeFeedFailure).needsVerification ||
              entry.value.httpStatus == 403),
    );
    final retryKeys = [
      for (final e in errors.entries)
        if (e.value.isRetryable &&
            !(verifyAction != null &&
                e.value is HanimeFeedFailure &&
                (e.value as HanimeFeedFailure).needsVerification))
          e.key,
    ];
    final controller = widget.controller;
    final busy =
        _retrying || (controller.hasStagedRefresh && controller.isLoading);
    final blocked = busy ||
        controller.hasStagedRefresh ||
        errors.keys.any(controller.isSourceLoading);
    final reason = allPostVerificationRefusal
        ? '$postVerificationRefusalMessage。'
        : allNeedVerification
            ? '站点需要你手动完成验证。'
            : kinds.length > 1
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
                  if (verifyAction != null && (!_expanded || retryKeys.isEmpty))
                    if (retryKeys.isEmpty)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: channelAccent,
                          foregroundColor: channelBackground(Brightness.dark),
                          splashFactory: isCupertinoPlatform(context)
                              ? NoSplash.splashFactory
                              : null,
                          minimumSize:
                              const Size(120, HakoInteraction.minTapTarget),
                        ),
                        onPressed: blocked ? null : verifyAction,
                        child: const Text('前往验证'),
                      )
                    else
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(
                            HakoInteraction.minTapTarget,
                            HakoInteraction.minTapTarget,
                          ),
                          splashFactory: isCupertinoPlatform(context)
                              ? NoSplash.splashFactory
                              : null,
                        ),
                        onPressed: blocked ? null : verifyAction,
                        child: const Text('前往验证'),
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

/// 协调 Hanime1 站方手动验证、单次重试原请求以及验证后仍拒状态。
class HanimeVerificationTracker {
  bool _inFlight = false;
  FeedController? _trackedController;
  final Set<String> _postVerificationFailedKeys = {};

  Set<String> activeFailedKeys(FeedController controller) {
    if (!identical(_trackedController, controller) ||
        _postVerificationFailedKeys.isEmpty) {
      return const {};
    }
    return {
      for (final key in _postVerificationFailedKeys)
        if (_isPostVerificationRefusalError(controller.errors[key])) key,
    };
  }

  bool isPostVerificationFailed(FeedController controller, String sourceKey) =>
      activeFailedKeys(controller).contains(sourceKey);

  void prune(FeedController controller) {
    if (!identical(_trackedController, controller)) {
      _trackedController = null;
      _postVerificationFailedKeys.clear();
      return;
    }
    _postVerificationFailedKeys.removeWhere(
      (key) =>
          !controller.isSourceLoading(key) &&
          !_isPostVerificationRefusalError(controller.errors[key]),
    );
  }

  static bool _isPostVerificationRefusalError(FeedSourceException? error) =>
      error is HanimeFeedFailure &&
      (error.needsVerification ||
          (error.hanimeKind == HanimeFeedFailureKind.accessDenied &&
              error.httpStatus == 403));

  Future<void> verify({
    required BuildContext context,
    required FeedController controller,
    required FeedController Function() currentController,
    required bool Function() isMounted,
    required VoidCallback onStateChanged,
    HanimeVerificationRunner? runner,
    Set<String>? sourceKeys,
  }) async {
    if (_inFlight) return;
    final targetKeys = <String>[
      for (final source in controller.sources)
        if ((sourceKeys == null || sourceKeys.contains(source.key)) &&
            controller.errors[source.key] is HanimeFeedFailure &&
            (controller.errors[source.key]! as HanimeFeedFailure)
                .needsVerification)
          source.key,
    ];
    if (targetKeys.isEmpty) return;

    _inFlight = true;
    try {
      final confirmed = await (runner ?? openHanimeVerification)(context);
      if (!confirmed ||
          !isMounted() ||
          !identical(currentController(), controller)) {
        return;
      }
      await Future.wait(targetKeys.map(controller.retrySource));
      if (!isMounted() || !identical(currentController(), controller)) {
        return;
      }
      if (!identical(_trackedController, controller)) {
        _trackedController = controller;
        _postVerificationFailedKeys.clear();
      }
      for (final key in targetKeys) {
        if (_isPostVerificationRefusalError(controller.errors[key])) {
          _postVerificationFailedKeys.add(key);
        } else {
          _postVerificationFailedKeys.remove(key);
        }
      }
      onStateChanged();
    } finally {
      _inFlight = false;
    }
  }
}

/// 列表已有可见条目时在底部展示紧凑的翻页失败恢复提示与操作按钮。
class FeedPaginationFailureBar extends StatelessWidget {
  const FeedPaginationFailureBar({
    super.key,
    required this.controller,
    this.prefs,
    this.sourceKeys,
    this.onVerifyHanime,
    this.postVerificationFailedKeys = const {},
  });

  final FeedController controller;
  final SourcesPreferences? prefs;
  final Set<String>? sourceKeys;
  final VoidCallback? onVerifyHanime;
  final Set<String> postVerificationFailedKeys;

  @override
  Widget build(BuildContext context) {
    final scopedKeys = sourceKeys;
    final failedSources = [
      for (final source in controller.sources)
        if ((scopedKeys == null || scopedKeys.contains(source.key)) &&
            controller.errors.containsKey(source.key))
          source,
    ];
    if (failedSources.isEmpty) return const SizedBox.shrink();

    final options = collectDiscoverSourceOptions(
      prefs: prefs,
      activeSources: failedSources,
    );
    final retrying = !controller.hasStagedRefresh &&
        failedSources.any((s) => controller.isSourceLoading(s.key));
    final blocked = retrying || controller.hasStagedRefresh;
    final hasVerification = failedSources.any((s) {
      final err = controller.errors[s.key];
      return err is HanimeFeedFailure && err.needsVerification;
    });
    final retryableKeys = <String>[
      for (final source in failedSources)
        if (!((controller.errors[source.key] is HanimeFeedFailure &&
                    (controller.errors[source.key]! as HanimeFeedFailure)
                        .needsVerification) &&
                onVerifyHanime != null) &&
            !controller.errors[source.key]!.notConfigured &&
            controller.errors[source.key]!.kind !=
                FeedFailureKind.notConfigured &&
            controller.errors[source.key]!.retryable != false)
          source.key,
    ];

    String sourceLabel(FeedSource source) {
      final option = options
              .where((option) => option.key == source.key)
              .firstOrNull ??
          options
              .where((option) => option.matchesFeedSource(source))
              .firstOrNull;
      return (option != null &&
              option.kind != DiscoverSourceKind.customFallback)
          ? option.selectionLabel
          : source.displayName;
    }

    final String statusText;
    if (retrying) {
      statusText = '正在重新请求…';
    } else if (failedSources.length == 1) {
      final source = failedSources.single;
      final error = controller.errors[source.key]!;
      final label = sourceLabel(source);
      if (error is HanimeFeedFailure) {
        final showPostRefusal =
            postVerificationFailedKeys.contains(source.key) &&
                (error.needsVerification || error.httpStatus == 403);
        statusText = showPostRefusal
            ? '续页受阻 · $label：$postVerificationRefusalMessage'
            : '续页受阻 · $label：${error.displayMessage}';
      } else {
        statusText = '续页受阻 · $label：${_failureStatus(error.kind)}';
      }
    } else if (hasVerification) {
      statusText = '部分频道需要手动验证或续页失败';
    } else {
      statusText = '${failedSources.length} 个频道续页加载失败';
    }

    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;

    Widget actionButton(String label, VoidCallback? onPressed) {
      final button = TextButton(
        style: TextButton.styleFrom(
          foregroundColor: HakoColors.accentText(brightness),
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
            color: HakoColors.accentText(Theme.of(context).brightness),
          ),
        ),
      );
      if (onPressed != null) return button;
      return Opacity(opacity: HakoInteraction.disabledOpacity, child: button);
    }

    final groupStatusColor = retrying
        ? HakoColors.accentText(brightness)
        : HakoColors.dangerText(brightness);
    final statusWidget = Row(
      children: [
        Icon(
          retrying ? Icons.sync_rounded : Icons.error_outline_rounded,
          size: HakoInteraction.statusIcon,
          color: groupStatusColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            statusText,
            style: channelMono(
              context,
              size: 12,
              fontWeight: FontWeight.w600,
              color: groupStatusColor,
            ),
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (hasVerification && onVerifyHanime != null)
        actionButton('前往验证', blocked ? null : onVerifyHanime),
      if (retryableKeys.isNotEmpty)
        actionButton(
          '重试',
          blocked
              ? null
              : () => Future.wait(retryableKeys.map(controller.retrySource)),
        ),
    ];

    return Container(
      key: const ValueKey('feed-pagination-failure-bar'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
      decoration: BoxDecoration(
        color: channelCardColor(brightness).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: channelDanger.withValues(alpha: isDark ? 0.45 : 0.35),
          width: 0.75,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          final stacked = constraints.maxWidth < 340 || textScale > 1.25;
          if (stacked) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  statusWidget,
                  if (actions.isNotEmpty) Wrap(spacing: 4, children: actions),
                ],
              ),
            );
          }
          return Row(
            children: [
              Expanded(child: statusWidget),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: 4),
                ...actions,
              ],
            ],
          );
        },
      ),
    );
  }
}
